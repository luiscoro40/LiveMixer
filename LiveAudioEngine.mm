#import "LiveAudioEngine.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioUnit/AudioUnit.h>
#include <atomic>
#include <cmath>
#include <array>

static constexpr int kNumChannels = 3;
static constexpr int kNumEQBands = 10;
static constexpr std::array<float, kNumEQBands> kEQFreqs = {
    31.5f, 63.0f, 125.0f, 250.0f, 500.0f, 1000.0f, 2000.0f, 4000.0f, 8000.0f, 16000.0f
};

struct Biquad {
    float b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    float z1 = 0, z2 = 0;

    void setPeaking(float fs, float f0, float q, float gainDB) noexcept {
        float A = std::pow(10.0f, gainDB / 40.0f);
        float w0 = 2.0f * 3.14159265f * f0 / fs;
        float alpha = std::sin(w0) / (2.0f * q);
        float cosw0 = std::cos(w0);
        float a0 = 1.0f + alpha / A;
        b0 = (1.0f + alpha * A) / a0;
        b1 = (-2.0f * cosw0) / a0;
        b2 = (1.0f - alpha * A) / a0;
        a1 = (-2.0f * cosw0) / a0;
        a2 = (1.0f - alpha / A) / a0;
    }

    void setHighShelf(float fs, float f0, float gainDB) noexcept {
        float A = std::pow(10.0f, gainDB / 40.0f);
        float w0 = 2.0f * 3.14159265f * f0 / fs;
        float alpha = std::sin(w0) / 2.0f * std::sqrt(2.0f);
        float cosw0 = std::cos(w0);
        float sqA = std::sqrt(A);
        float a0 = (A + 1.0f) - (A - 1.0f) * cosw0 + 2.0f * sqA * alpha;
        b0 = (A * ((A + 1.0f) + (A - 1.0f) * cosw0 + 2.0f * sqA * alpha)) / a0;
        b1 = (-2.0f * A * ((A - 1.0f) + (A + 1.0f) * cosw0)) / a0;
        b2 = (A * ((A + 1.0f) + (A - 1.0f) * cosw0 - 2.0f * sqA * alpha)) / a0;
        a1 = (2.0f * ((A - 1.0f) - (A + 1.0f) * cosw0)) / a0;
        a2 = ((A + 1.0f) - (A - 1.0f) * cosw0 - 2.0f * sqA * alpha) / a0;
    }

    inline float process(float x) noexcept {
        float y = b0 * x + z1;
        z1 = b1 * x - a1 * y + z2;
        z2 = b2 * x - a2 * y;
        return y;
    }
};

struct MonoReverb {
    static constexpr int kNumCombs = 4;
    static constexpr int kMaxDelay = 4096;
    float combBuffers[kNumCombs][kMaxDelay]{};
    int combLengths[kNumCombs] = {1116, 1356, 1557, 1791};
    int combPos[kNumCombs]{};
    float combFilterStore[kNumCombs]{};
    Biquad presenceFilter;

    void setStyle(int style) noexcept {
        switch (style) {
            case 0: combLengths[0]=743;  combLengths[1]=887;  combLengths[2]=1013; combLengths[3]=1151; break;
            case 1: combLengths[0]=1557; combLengths[1]=1879; combLengths[2]=2143; combLengths[3]=2473; break;
            case 2: combLengths[0]=1116; combLengths[1]=1356; combLengths[2]=1617; combLengths[3]=1913; break;
            default:combLengths[0]=937;  combLengths[1]=1181; combLengths[2]=1429; combLengths[3]=1699; break;
        }
    }

    inline float process(float input, float fs, float mix, float decaySec, float damp = 0.25f) noexcept {
        if (mix <= 0.001f) return input;
        float wet = 0.0f;
        for (int i = 0; i < kNumCombs; ++i) {
            int len = combLengths[i];
            int pos = combPos[i];
            float out = combBuffers[i][pos];
            combFilterStore[i] = out * (1.0f - damp) + combFilterStore[i] * damp;
            float fb = std::pow(10.0f, (-3.0f * len) / (std::max(0.2f, decaySec) * fs));
            fb = std::min(0.95f, fb);
            combBuffers[i][pos] = input + combFilterStore[i] * fb;
            combPos[i] = (pos + 1) % len;
            wet += out;
        }
        wet = presenceFilter.process(wet * 0.25f);
        return input * (1.0f - mix) + wet * mix;
    }
};

struct ChannelDSP {
    std::atomic<bool> enabled{true};
    std::atomic<float> faderDB{0.0f};
    std::atomic<int> route{OutputRouteBoth};
    std::atomic<float> eqDB[kNumEQBands];
    std::atomic<bool> eqDirty{true};

    std::atomic<int> revStyle{ReverbStyleVocal};
    std::atomic<float> revMix{0.0f};
    std::atomic<float> revPresenceDB{0.0f};
    std::atomic<float> revDecaySec{1.4f};
    std::atomic<bool> revDirty{true};

    std::atomic<float> peak{0.0f};

    float smoothGain = 1.0f;
    Biquad eq[kNumEQBands];
    MonoReverb reverb;
};

@implementation LiveAudioEngine {
    AudioUnit _rioUnit;
    ChannelDSP _channels[kNumChannels];
    std::atomic<float> _masterFaderDB;
    std::atomic<float> _masterEQDB[3];
    std::atomic<bool> _masterEQDirty;
    std::atomic<float> _masterPeak;
    float _masterSmoothGain;
    Biquad _masterEQ[3];
    float _fs;
}

static inline float dbToLinear(float db) noexcept {
    if (db <= -60.0f) return 0.0f;
    return std::pow(10.0f, db / 20.0f);
}

static OSStatus RenderCallback(void *inRefCon,
                               AudioUnitRenderActionFlags *ioActionFlags,
                               const AudioTimeStamp *inTimeStamp,
                               UInt32 inBusNumber,
                               UInt32 inNumberFrames,
                               AudioBufferList *ioData) {
    LiveAudioEngine *engine = (__bridge LiveAudioEngine *)inRefCon;
    return [engine renderFrames:inNumberFrames actionFlags:ioActionFlags timeStamp:inTimeStamp output:ioData];
}

- (instancetype)init {
    if (self = [super init]) {
        _fs = 44100
