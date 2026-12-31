#pragma once
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>

#define APP_IOPROC_ARGS AudioObjectID, const AudioTimeStamp *_Nonnull, const AudioBufferList *_Nonnull in, \
    const AudioTimeStamp *_Nonnull, AudioBufferList *_Nonnull out, const AudioTimeStamp *_Nonnull, void *_Nullable state

// Everything here that runs in an IOProc is real-time safe: no locks, allocation or ObjC/Swift.

typedef struct RenderState RenderState;

RenderState *render_create(double sampleRate, float initialGain);
void render_destroy(RenderState *s);
/// Glide towards `gain` (0...1). `ms` is roughly the time to get there.
void render_set_gain(RenderState *s, float gain, float ms);
unsigned long long render_callbacks(const RenderState *s);
/// Largest absolute sample since the previous read, after gain for rendered apps.
float render_peak_and_reset(RenderState *s);
/// Read-only tap for apps whose audio goes straight to macOS.
OSStatus meter_ioproc(APP_IOPROC_ARGS);

/// Plays the tap (the last input stream of the aggregate device) at the current gain.
OSStatus render_ioproc(APP_IOPROC_ARGS);
/// The processing step alone, for tests.
void render_process(RenderState *s, const AudioBufferList *in, AudioBufferList *out);

/// Split mode: one IOProc captures the tap into a small ring, another plays it on the real device.
typedef struct Pipe Pipe;
/// `cushion`: frames to hold back before playing, to absorb timing differences.
Pipe *pipe_create(RenderState *render, unsigned int cushion);
void pipe_destroy(Pipe *p);
unsigned int pipe_underruns(const Pipe *p);
unsigned int pipe_skips(const Pipe *p);
unsigned int pipe_fill(const Pipe *p);
/// Capture callbacks so far. Stops counting while macOS has capture asleep.
unsigned long long pipe_captured(const Pipe *p);
/// Frames with sound in them that were captured and played, to check nothing goes missing.
unsigned long long pipe_loud_captured(const Pipe *p);
unsigned long long pipe_loud_played(const Pipe *p);
/// Empties the pipe. Only while both sides are stopped.
void pipe_reset(Pipe *p);
OSStatus pipe_capture_ioproc(APP_IOPROC_ARGS);
OSStatus pipe_play_ioproc(APP_IOPROC_ARGS);

typedef struct Recorder Recorder;
/// Records every input channel of the last `taps` stereo streams into interleaved memory.
Recorder *recorder_create(int taps, unsigned int maxFrames);
void recorder_destroy(Recorder *r);
unsigned int recorder_frames(const Recorder *r);
const float *recorder_data(const Recorder *r);
OSStatus recorder_ioproc(APP_IOPROC_ARGS);

typedef struct { double rate, freq, amp, phase; unsigned long long n; bool bursts; } Tone;
OSStatus tone_ioproc(APP_IOPROC_ARGS);
