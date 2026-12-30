#include "CRender.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

struct RenderState {
    double rate;
    float current;                 // audio thread only
    _Atomic float target, coeff, peak;
    _Atomic unsigned long long callbacks;
};

RenderState *render_create(double rate, float gain) {
    RenderState *s = calloc(1, sizeof *s);
    s->rate = rate;
    render_set_gain(s, gain, 10);
    s->current = atomic_load(&s->target);
    return s;
}
void render_destroy(RenderState *s) { free(s); }

void render_set_gain(RenderState *s, float gain, float ms) {
    if (!(gain >= 0)) gain = 0;    // also catches NaN
    if (gain > 1) gain = 1;
    if (!(ms >= 1)) ms = 1;
    // One-pole glide: 5 time constants gets within 1% of the target.
    atomic_store(&s->coeff, (float)(1.0 - exp(-5.0 / (s->rate * ms / 1000.0))));
    atomic_store(&s->target, gain);
}
unsigned long long render_callbacks(const RenderState *s) { return atomic_load(&s->callbacks); }
float render_input_peak_and_reset(RenderState *s) { return atomic_exchange(&s->peak, 0); }

static void clear(AudioBufferList *out) {
    if (!out) return;
    for (UInt32 i = 0; i < out->mNumberBuffers; i++)
        if (out->mBuffers[i].mData) memset(out->mBuffers[i].mData, 0, out->mBuffers[i].mDataByteSize);
}

void render_process(RenderState *s, const AudioBufferList *in, AudioBufferList *out) {
    clear(out);
    atomic_fetch_add_explicit(&s->callbacks, 1, memory_order_relaxed);
    if (!in || !in->mNumberBuffers || !out || !out->mNumberBuffers) return;
    // The device's own inputs (e.g. a headset mic) come first; the tap is last.
    const AudioBuffer *src = &in->mBuffers[in->mNumberBuffers - 1];
    if (!src->mData || !src->mNumberChannels) return;
    const float *x = src->mData;
    UInt32 sc = src->mNumberChannels, frames = src->mDataByteSize / (sizeof(float) * sc);

    // Find where left and right go: one interleaved stream, or one stream per channel.
    float *dst[2] = {0}; UInt32 stride[2] = {1, 1}, room = frames; int found = 0;
    for (UInt32 i = 0; i < out->mNumberBuffers && found < 2; i++) {
        AudioBuffer *b = &out->mBuffers[i];
        if (!b->mData || !b->mNumberChannels) continue;
        UInt32 f = b->mDataByteSize / (sizeof(float) * b->mNumberChannels);
        if (f < room) room = f;
        for (UInt32 c = 0; c < b->mNumberChannels && found < 2; c++, found++) {
            dst[found] = (float *)b->mData + c;
            stride[found] = b->mNumberChannels;
        }
    }
    if (!found) return;

    float g = s->current, peak = atomic_load_explicit(&s->peak, memory_order_relaxed);
    const float t = atomic_load_explicit(&s->target, memory_order_relaxed);
    const float k = atomic_load_explicit(&s->coeff, memory_order_relaxed);
    for (UInt32 n = 0; n < room; n++) {
        g += (t - g) * k;
        float l = x[n * sc], r = sc > 1 ? x[n * sc + 1] : l;
        float a = fmaxf(fabsf(l), fabsf(r));
        if (a > peak) peak = a;
        if (found == 1) {
            dst[0][n * stride[0]] = 0.5f * (l + r) * g;
        } else {
            dst[0][n * stride[0]] = l * g;
            dst[1][n * stride[1]] = r * g;
        }
    }
    s->current = fabsf(t - g) < 1e-6f ? t : g;
    atomic_store_explicit(&s->peak, peak, memory_order_relaxed);
}

OSStatus render_ioproc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                       AudioBufferList *out, const AudioTimeStamp *ot, void *state) {
    render_process(state, in, out);
    return noErr;
}

#define RING 65536u     // frames, power of two; over a second, to hold sound while a slow output starts
#define TOO_LATE 24000u // half a second behind: give up catching up and jump
#define CATCH_UP 1.015  // slightly fast, to get back in sync without dropping sound (about a quarter semitone)
struct Pipe {
    RenderState *render;
    unsigned int cushion;
    _Atomic bool primed;                      // written by the play thread
    double frac, debt;                        // play thread only: position between frames; frames still to catch up
    _Atomic unsigned long long wrote, read, loudIn, loudOut, blocks;
    _Atomic unsigned int underruns, skips;
    float ring[RING * 2], scratch[8192 * 2];
};
static inline const float *frame(const Pipe *p, unsigned long long i) { return p->ring + (i & (RING - 1)) * 2; }
static inline bool loud(const float *x) { return fabsf(x[0]) > 1e-7f || fabsf(x[1]) > 1e-7f; }
static inline float cubic(float a, float b, float c, float d, float t) {
    return b + 0.5f * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)));
}
Pipe *pipe_create(RenderState *render, unsigned int cushion) {
    Pipe *p = calloc(1, sizeof *p);
    p->render = render; p->cushion = cushion;
    return p;
}
void pipe_destroy(Pipe *p) { free(p); }
unsigned int pipe_underruns(const Pipe *p) { return atomic_load(&p->underruns); }
unsigned int pipe_skips(const Pipe *p) { return atomic_load(&p->skips); }
unsigned int pipe_fill(const Pipe *p) { return (unsigned int)(atomic_load(&p->wrote) - atomic_load(&p->read)); }

unsigned long long pipe_captured(const Pipe *p) { return atomic_load(&p->blocks); }
unsigned long long pipe_loud_captured(const Pipe *p) { return atomic_load(&p->loudIn); }
unsigned long long pipe_loud_played(const Pipe *p) { return atomic_load(&p->loudOut); }
void pipe_reset(Pipe *p) {
    p->primed = false; p->frac = p->debt = 0;
    atomic_store(&p->read, atomic_load(&p->wrote));
}

OSStatus pipe_capture_ioproc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                             AudioBufferList *out, const AudioTimeStamp *ot, void *state) {
    Pipe *p = state;
    clear(out);
    if (!in || !in->mNumberBuffers) return noErr;
    const AudioBuffer *b = &in->mBuffers[in->mNumberBuffers - 1];
    if (!b->mData || !b->mNumberChannels) return noErr;
    const float *x = b->mData; UInt32 c = b->mNumberChannels, n = b->mDataByteSize / (sizeof(float) * c);
    unsigned long long w = atomic_load_explicit(&p->wrote, memory_order_relaxed);
    if (w + n - atomic_load_explicit(&p->read, memory_order_acquire) > RING - 8) return noErr;  // player stopped; drop
    atomic_fetch_add_explicit(&p->blocks, 1, memory_order_relaxed);
    if (!atomic_load(&p->primed) && atomic_load(&p->read) == w) {
        // Nothing is playing yet: don't queue silence, or it would push the first real sound late.
        bool quiet = true;
        for (UInt32 i = 0; i < n * c && quiet; i++) quiet = fabsf(x[i]) <= 1e-7f;
        if (quiet) return noErr;
    }
    unsigned long long heard = 0;
    for (UInt32 i = 0; i < n; i++) {
        float *o = p->ring + ((w + i) & (RING - 1)) * 2;
        o[0] = x[i * c]; o[1] = c > 1 ? x[i * c + 1] : x[i * c];
        heard += loud(o);
    }
    atomic_fetch_add_explicit(&p->loudIn, heard, memory_order_relaxed);
    atomic_store_explicit(&p->wrote, w + n, memory_order_release);
    return noErr;
}
OSStatus pipe_play_ioproc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                          AudioBufferList *out, const AudioTimeStamp *ot, void *state) {
    Pipe *p = state;
    if (!out || !out->mNumberBuffers || !out->mBuffers[0].mNumberChannels) return noErr;
    UInt32 n = out->mBuffers[0].mDataByteSize / (sizeof(float) * out->mBuffers[0].mNumberChannels);
    if (n > 8192) n = 8192;
    unsigned long long r = atomic_load_explicit(&p->read, memory_order_relaxed);
    unsigned long long have = atomic_load_explicit(&p->wrote, memory_order_acquire) - r;
    const unsigned long long level = p->cushion + n;   // how much we like to have queued
    // Start from the oldest sound, even if we are late: that is the beginning of what the app played.
    if (!p->primed && have >= level) p->primed = true;
    if (p->primed && have > level + TOO_LATE) {
        r += have - level; have = level; p->frac = p->debt = 0;
        atomic_fetch_add(&p->skips, 1);
    }
    if (p->primed && p->debt <= 0 && p->frac == 0 && have > level + 480) p->debt = (double)(have - level);
    if (p->primed && p->debt >= 32) {
        // Silence is the best place to catch up.
        unsigned long long k = 0, most = (unsigned long long)p->debt;
        if (most > n) most = n;
        while (k < most && !loud(frame(p, r + k))) k++;
        if (k >= 32) {    // a wave crossing zero is not silence
            r += k; have -= k; p->debt -= (double)k; p->frac = 0;
        }
    }
    const bool gliding = p->debt > 0 || p->frac > 0;
    if (p->primed && have < (gliding ? (unsigned long long)(n * CATCH_UP) + 4 : n)) {
        // Ran dry: hold a bit more back from now on, up to about 20 ms.
        p->primed = false; p->frac = p->debt = 0;
        if (p->cushion < 1024) p->cushion *= 2;
        atomic_fetch_add(&p->underruns, 1);
    }
    if (p->primed) {
        unsigned long long heard = 0;
        for (UInt32 i = 0; i < n; i++) {
            const float *x = frame(p, r);
            float *o = p->scratch + i * 2;
            if (p->debt <= 0 && p->frac == 0) {
                o[0] = x[0]; o[1] = x[1];
                heard += loud(x); r++;
                continue;
            }
            const float *a = frame(p, r - 1), *c = frame(p, r + 1), *e = frame(p, r + 2);
            for (int ch = 0; ch < 2; ch++) o[ch] = cubic(a[ch], x[ch], c[ch], e[ch], (float)p->frac);
            p->frac += CATCH_UP; p->debt -= CATCH_UP - 1;
            const bool wrapped = p->frac >= 2;          // an extra frame went by, so we are close to a whole frame
            while (p->frac >= 1) { heard += loud(frame(p, r)); r++; p->frac -= 1; }
            if (p->debt <= 0 && wrapped) p->frac = p->debt = 0;   // back to exact copies
        }
        atomic_fetch_add_explicit(&p->loudOut, heard, memory_order_relaxed);
    } else {
        memset(p->scratch, 0, n * 2 * sizeof(float));
    }
    atomic_store_explicit(&p->read, r, memory_order_release);
    AudioBufferList src = {1, {{2, (UInt32)(n * 2 * sizeof(float)), p->scratch}}};
    render_process(p->render, &src, out);
    return noErr;
}

struct Recorder { int taps; unsigned int max; _Atomic unsigned int frames; float *data; };

Recorder *recorder_create(int taps, unsigned int max) {
    Recorder *r = calloc(1, sizeof *r);
    r->taps = taps; r->max = max;
    r->data = calloc((size_t)max * taps * 2, sizeof(float));
    return r;
}
void recorder_destroy(Recorder *r) { free(r->data); free(r); }
unsigned int recorder_frames(const Recorder *r) { return atomic_load(&r->frames); }
const float *recorder_data(const Recorder *r) { return r->data; }

OSStatus recorder_ioproc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                         AudioBufferList *out, const AudioTimeStamp *ot, void *p) {
    Recorder *r = p;
    clear(out);
    if (!in || in->mNumberBuffers < (UInt32)r->taps) return noErr;
    const AudioBuffer *b = &in->mBuffers[in->mNumberBuffers - r->taps];
    unsigned int at = atomic_load(&r->frames), n = b[0].mDataByteSize / (sizeof(float) * b[0].mNumberChannels);
    if (n > r->max - at) n = r->max - at;
    for (int t = 0; t < r->taps; t++) {
        if (!b[t].mData) continue;
        const float *x = b[t].mData; UInt32 c = b[t].mNumberChannels;
        for (unsigned int i = 0; i < n; i++) {
            float *o = r->data + ((size_t)(at + i) * r->taps + t) * 2;
            o[0] = x[i * c]; o[1] = c > 1 ? x[i * c + 1] : x[i * c];
        }
    }
    atomic_store(&r->frames, at + n);
    return noErr;
}

OSStatus tone_ioproc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                     AudioBufferList *out, const AudioTimeStamp *ot, void *p) {
    Tone *t = p;
    UInt32 frames = 0;
    for (UInt32 i = 0; i < out->mNumberBuffers; i++) {
        AudioBuffer *b = &out->mBuffers[i];
        float *x = b->mData; UInt32 c = b->mNumberChannels;
        frames = b->mDataByteSize / (sizeof(float) * c);
        for (UInt32 n = 0; n < frames; n++) {
            unsigned long long k = t->n + n;
            // Bursts: 20 ms of tone every 500 ms, so onsets can be timed.
            bool on = !t->bursts || (k % (unsigned long long)(t->rate / 2)) < (unsigned long long)(t->rate / 50);
            float v = on ? (float)(t->amp * sin(2 * M_PI * t->freq * (double)k / t->rate)) : 0;
            for (UInt32 j = 0; j < c; j++) x[n * c + j] = v;
        }
    }
    t->n += frames;
    return noErr;
}
