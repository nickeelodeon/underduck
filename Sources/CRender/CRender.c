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
float render_peak_and_reset(RenderState *s) { return atomic_exchange(&s->peak, 0); }

// One audio writer, one reader that only exchanges the peak for zero.
// A reset during processing must not carry a previous block into the next interval.
static void publish_peak(RenderState *s, float peak) {
    float old = atomic_load_explicit(&s->peak, memory_order_relaxed);
    if (peak > old) atomic_store_explicit(&s->peak, peak, memory_order_relaxed);
    else if (peak > 0) {
        // If the reader just reset the larger peak, publish this block instead.
        float zero = 0;
        atomic_compare_exchange_strong_explicit(&s->peak, &zero, peak, memory_order_relaxed, memory_order_relaxed);
    }
}

OSStatus meter_ioproc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in,
                      const AudioTimeStamp *it, AudioBufferList *out, const AudioTimeStamp *ot, void *state) {
    float peak = 0;
    for (UInt32 i = 0; i < in->mNumberBuffers; i++) {
        const AudioBuffer *b = &in->mBuffers[i];
        const float *samples = b->mData;
        if (!samples) continue;
        for (UInt32 j = 0; j < b->mDataByteSize / sizeof(float); j++) {
            float a = fabsf(samples[j]);
            if (a > peak) peak = a;
        }
    }
    publish_peak(state, peak);
    return noErr;
}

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

    float g = s->current, peak = 0;
    const float t = atomic_load_explicit(&s->target, memory_order_relaxed);
    const float k = atomic_load_explicit(&s->coeff, memory_order_relaxed);
    for (UInt32 n = 0; n < room; n++) {
        g += (t - g) * k;
        float l = x[n * sc], r = sc > 1 ? x[n * sc + 1] : l;
        float left = found == 1 ? 0.5f * (l + r) * g : l * g;
        float right = found == 1 ? left : r * g;
        dst[0][n * stride[0]] = left;
        if (found == 2) dst[1][n * stride[1]] = right;
        float a = fmaxf(fabsf(left), fabsf(right));
        if (a > peak) peak = a;
    }
    s->current = fabsf(t - g) < 1e-6f ? t : g;
    publish_peak(s, peak);
}

OSStatus render_ioproc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                       AudioBufferList *out, const AudioTimeStamp *ot, void *state) {
    render_process(state, in, out);
    return noErr;
}

#define RING 65536u     // frames, power of two; over a second, to hold sound while a slow output starts
#define TOO_LATE 24000u // half a second behind: give up catching up and jump
#define CATCH_UP 1.015  // slightly fast, to get back in sync without dropping sound (about a quarter semitone)
// Most of a backlog is cleared by leaving out short slices where the sound repeats itself, blending across each cut.
// The pitch stays the same. CATCH_UP runs in between. Hiss and rain never match well, but hide a cut anyway, so after
// PATIENCE tries without a good match the best one will do.
#define PATIENCE 40u
#define SLICE_MIN 240u  // 5 ms
#define SLICE_MAX 1200u // 25 ms, one cycle of a 40 Hz bass note
#define BLEND 256u
#define SLICE_GAP 1920u // let 40 ms through between cuts
struct Pipe {
    RenderState *render;
    unsigned int cushion;
    _Atomic bool primed;                      // written by the play thread
    double frac, debt;                        // play thread only: position between frames; frames still to catch up
    unsigned int slice, blended, rest, misses;      // play thread only: frames being cut, progress through the blend, wait before the next cut
    _Atomic unsigned long long wrote, read, loudIn, loudOut, blocks;
    _Atomic unsigned int underruns, skips;
    float ring[RING * 2], scratch[8192 * 2];
};
static inline const float *frame(const Pipe *p, unsigned long long i) { return p->ring + (i & (RING - 1)) * 2; }
static inline bool loud(const float *x) { return fabsf(x[0]) > 1e-7f || fabsf(x[1]) > 1e-7f; }
static inline float cubic(float a, float b, float c, float d, float t) {
    return b + 0.5f * t * (c - a + t * (2 * a - 5 * b + 4 * c - d + t * (3 * (b - c) + d - a)));
}
/// How far ahead the sound best matches itself, or 0 if nowhere is close enough. Fixed cost: about 30,000 multiplications.
static unsigned int best_slice(const Pipe *p, unsigned long long r, unsigned int most, bool strict) {
    enum { N = BLEND / 4 };
    float a[N], b[(SLICE_MAX + BLEND) / 4 + 1];
    if (most > SLICE_MAX) most = SLICE_MAX;
    if (most < SLICE_MIN) return 0;
    float ea = 0, eb = 0;
    for (unsigned int i = 0; i < N; i++) { const float *x = frame(p, r + i * 4); a[i] = x[0] + x[1]; ea += a[i] * a[i]; }
    for (unsigned int i = 0; i < (most + BLEND) / 4; i++) { const float *x = frame(p, r + i * 4); b[i] = x[0] + x[1]; }
    // Coarse search at a quarter of the rate, then to the exact frame.
    float best = 0; unsigned int at = 0;
    for (unsigned int i = 0; i < N; i++) eb += b[SLICE_MIN / 4 + i] * b[SLICE_MIN / 4 + i];
    for (unsigned int l = SLICE_MIN / 4; l <= most / 4; l++) {
        float dot = 0;
        for (unsigned int i = 0; i < N; i++) dot += a[i] * b[l + i];
        const float score = dot > 0 ? dot * dot / (ea * eb + 1e-12f) : 0;
        if (score > best) { best = score; at = l * 4; }
        if (l < most / 4) eb += b[l + N] * b[l + N] - b[l] * b[l];
    }
    if (best <= (strict ? 0.64f : 0)) return 0;     // a correlation of 0.8
    float least = INFINITY; unsigned int exact = 0;
    for (unsigned int l = at > SLICE_MIN + 3 ? at - 3 : SLICE_MIN; l <= at + 3 && l <= most; l++) {
        float d = 0;
        for (unsigned int i = 0; i < BLEND; i += 2) { const float *x = frame(p, r + i), *y = frame(p, r + l + i); const float e = x[0] + x[1] - y[0] - y[1]; d += e * e; }
        if (d < least) { least = d; exact = l; }
    }
    return exact;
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
    p->primed = false; p->frac = p->debt = 0; p->slice = p->rest = 0;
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
        r += have - level; have = level; p->frac = p->debt = 0; p->slice = 0;
        atomic_fetch_add(&p->skips, 1);
    }
    if (p->primed && p->debt <= 0 && p->frac == 0 && have > level + 480) { p->debt = (double)(have - level); p->rest = SLICE_GAP; p->misses = 0; }
    if (p->primed && p->debt >= 32 && !p->slice) {
        // Silence is the best place to catch up.
        unsigned long long k = 0, most = (unsigned long long)p->debt;
        if (most > n) most = n;
        while (k < most && !loud(frame(p, r + k))) k++;
        if (k >= 32) {    // a wave crossing zero is not silence
            r += k; have -= k; p->debt -= (double)k; p->frac = 0;
        }
    }
    if (p->primed && p->debt > 0 && !p->slice) {
        if (p->rest > n) p->rest -= n;
        else if (have > SLICE_MIN + BLEND + n + 8) {
            const unsigned int queued = (unsigned int)have - BLEND - n - 8, owed = (unsigned int)p->debt;
            p->slice = best_slice(p, r, owed < queued ? owed : queued, p->misses < PATIENCE); p->blended = 0;
            p->misses += !p->slice;
            p->rest = p->slice ? SLICE_GAP : SLICE_GAP / 4;
        }
    }
    const bool gliding = p->debt > 0 || p->frac > 0;
    if (p->primed && have < (gliding ? (unsigned long long)(n * CATCH_UP) + 4 + p->slice : n)) {
        // Ran dry: hold a bit more back from now on, up to about 20 ms.
        p->primed = false; p->frac = p->debt = 0; p->slice = 0;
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
            if (p->slice) {
                const unsigned long long q = r + p->slice;
                const float *a2 = frame(p, q - 1), *x2 = frame(p, q), *c2 = frame(p, q + 1), *e2 = frame(p, q + 2);
                const float w = (float)++p->blended / BLEND;
                for (int ch = 0; ch < 2; ch++) o[ch] += w * (cubic(a2[ch], x2[ch], c2[ch], e2[ch], (float)p->frac) - o[ch]);
                if (p->blended == BLEND) {      // fully on the later sound: leave out the slice
                    for (unsigned int j = 0; j < p->slice; j++) heard += loud(frame(p, r + j));
                    r += p->slice; p->debt -= p->slice; p->slice = 0;
                }
            }
            p->frac += CATCH_UP; p->debt -= CATCH_UP - 1;
            const bool wrapped = p->frac >= 2;          // an extra frame went by, so we are close to a whole frame
            while (p->frac >= 1) { heard += loud(frame(p, r)); r++; p->frac -= 1; }
            if (p->debt <= 0 && wrapped && !p->slice) p->frac = p->debt = 0;   // back to exact copies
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
