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
        _fs = 44100.0f;
        _masterFaderDB.store(0.0f);
        _masterSmoothGain = 1.0f;
        _masterEQDirty.store(true);
        for (int b = 0; b < 3; ++b) _masterEQDB[b].store(0.0f);
        for (int c = 0; c < kNumChannels; ++c) {
            for (int b = 0; b < kNumEQBands; ++b) _channels[c].eqDB[b].store(0.0f);
        }
        [self loadSavedState];
    }
    return self;
}

- (BOOL)isHardwareConnected {
    AVAudioSessionRouteDescription *route = [[AVAudioSession sharedInstance] currentRoute];
    return (route.inputs.count > 0 && route.outputs.count > 0);
}

- (double)sampleRate { return _fs; }

- (BOOL)startEngine {
    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *err = nil;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:&err];
    [session setPreferredSampleRate:44100.0 error:&err];
    [session setPreferredIOBufferDuration:256.0 / 44100.0 error:&err];
    [session setActive:YES error:&err];
    _fs = (float)session.sampleRate;

    AudioComponentDescription desc = {
        kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple, 0, 0
    };
    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    AudioComponentInstanceNew(comp, &_rioUnit);

    UInt32 one = 1;
    AudioUnitSetProperty(_rioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, sizeof(one));
    AudioUnitSetProperty(_rioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &one, sizeof(one));

    AudioStreamBasicDescription fmt = {0};
    fmt.mSampleRate = _fs;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = 2;
    fmt.mBitsPerChannel = 32;
    fmt.mBytesPerFrame = 4;
    fmt.mBytesPerPacket = 4;

    AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &fmt, sizeof(fmt));
    AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, sizeof(fmt));

    AURenderCallbackStruct cb = { RenderCallback, (__bridge void *)self };
    AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof(cb));

    AudioUnitInitialize(_rioUnit);
    return (AudioOutputUnitStart(_rioUnit) == noErr);
}

- (void)stopEngine {
    if (_rioUnit) {
        AudioOutputUnitStop(_rioUnit);
        AudioUnitUninitialize(_rioUnit);
        AudioComponentInstanceDispose(_rioUnit);
        _rioUnit = NULL;
    }
}

- (OSStatus)renderFrames:(UInt32)frames
             actionFlags:(AudioUnitRenderActionFlags *)flags
               timeStamp:(const AudioTimeStamp *)ts
                  output:(AudioBufferList *)ioData {
    float inL[1024], inR[1024];
    if (frames > 1024) frames = 1024;

    AudioBufferList inList;
    inList.mNumberBuffers = 2;
    inList.mBuffers[0] = {1, static_cast<UInt32>(frames * sizeof(float)), inL};
    inList.mBuffers[1] = {1, static_cast<UInt32>(frames * sizeof(float)), inR};


    OSStatus status = AudioUnitRender(_rioUnit, flags, ts, 1, frames, &inList);
    if (status != noErr) {
        memset(inL, 0, frames * sizeof(float));
        memset(inR, 0, frames * sizeof(float));
    }

    float *out1 = (float *)ioData->mBuffers[0].mData;
    float *out2 = (float *)ioData->mBuffers[1].mData;
    memset(out1, 0, frames * sizeof(float));
    memset(out2, 0, frames * sizeof(float));

    const float smoothCoeff = 1.0f - std::exp(-1.0f / (0.005f * _fs));

    for (int c = 0; c < kNumChannels; ++c) {
        ChannelDSP &ch = _channels[c];
        if (ch.eqDirty.exchange(false)) {
            for (int b = 0; b < kNumEQBands; ++b) {
                ch.eq[b].setPeaking(_fs, kEQFreqs[b], 1.414f, ch.eqDB[b].load());
            }
        }
        if (ch.revDirty.exchange(false)) {
            ch.reverb.setStyle(ch.revStyle.load());
            ch.reverb.presenceFilter.setHighShelf(_fs, 4000.0f, ch.revPresenceDB.load());
        }

        float targetGain = ch.enabled.load() ? dbToLinear(ch.faderDB.load()) : 0.0f;
        int route = ch.route.load();
        float mix = ch.revMix.load();
        float decay = ch.revDecaySec.load();
        float chPeak = 0.0f;

        for (UInt32 n = 0; n < frames; ++n) {
            float x = (c == 0) ? inL[n] : (c == 1) ? inR[n] : 0.5f * (inL[n] + inR[n]);

            for (int b = 0; b < kNumEQBands; ++b) {
                x = ch.eq[b].process(x);
            }
            x = ch.reverb.process(x, _fs, mix, decay);

            ch.smoothGain += smoothCoeff * (targetGain - ch.smoothGain);
            x *= ch.smoothGain;

            chPeak = std::max(chPeak, std::fabs(x));

            if (route == OutputRoute1 || route == OutputRouteBoth) out1[n] += x;
            if (route == OutputRoute2 || route == OutputRouteBoth) out2[n] += x;
        }
        ch.peak.store(chPeak);
    }

    if (_masterEQDirty.exchange(false)) {
        _masterEQ[0].setPeaking(_fs, 80.0f, 0.9f, _masterEQDB[0].load());
        _masterEQ[1].setPeaking(_fs, 1000.0f, 1.0f, _masterEQDB[1].load());
        _masterEQ[2].setPeaking(_fs, 10000.0f, 0.9f, _masterEQDB[2].load());
    }

    float masterTarget = dbToLinear(_masterFaderDB.load());
    float mPeak = 0.0f;
    for (UInt32 n = 0; n < frames; ++n) {
        _masterSmoothGain += smoothCoeff * (masterTarget - _masterSmoothGain);
        float y1 = out1[n];
        float y2 = out2[n];
        for (int b = 0; b < 3; ++b) {
            y1 = _masterEQ[b].process(y1);
        }
        y1 *= _masterSmoothGain;
        y2 *= _masterSmoothGain;
        out1[n] = std::tanh(y1);
        out2[n] = std::tanh(y2);
        mPeak = std::max(mPeak, std::max(std::fabs(out1[n]), std::fabs(out2[n])));
    }
    _masterPeak.store(mPeak);
    return noErr;
}

- (void)setChannel:(NSInteger)ch enabled:(BOOL)enabled { _channels[ch].enabled.store(enabled); }
- (BOOL)isChannelEnabled:(NSInteger)ch { return _channels[ch].enabled.load(); }
- (void)setChannel:(NSInteger)ch faderDB:(float)db { _channels[ch].faderDB.store(db); }
- (float)channelFaderDB:(NSInteger)ch { return _channels[ch].faderDB.load(); }
- (void)setChannel:(NSInteger)ch route:(OutputRoute)route { _channels[ch].route.store(route); }
- (OutputRoute)channelRoute:(NSInteger)ch { return (OutputRoute)_channels[ch].route.load(); }
- (void)setChannel:(NSInteger)ch eqBand:(NSInteger)band gainDB:(float)db {
    _channels[ch].eqDB[band].store(db);
    _channels[ch].eqDirty.store(true);
}
- (float)channel:(NSInteger)ch eqBandGainDB:(NSInteger)band { return _channels[ch].eqDB[band].load(); }
- (void)setChannel:(NSInteger)ch reverbStyle:(ReverbStyle)style {
    _channels[ch].revStyle.store(style);
    _channels[ch].revDirty.store(true);
}
- (ReverbStyle)channelReverbStyle:(NSInteger)ch { return (ReverbStyle)_channels[ch].revStyle.load(); }
- (void)setChannel:(NSInteger)ch reverbMix:(float)mix { _channels[ch].revMix.store(mix); }
- (float)channelReverbMix:(NSInteger)ch { return _channels[ch].revMix.load(); }
- (void)setChannel:(NSInteger)ch reverbPresenceDB:(float)db {
    _channels[ch].revPresenceDB.store(db);
    _channels[ch].revDirty.store(true);
}
- (float)channelReverbPresenceDB:(NSInteger)ch { return _channels[ch].revPresenceDB.load(); }
- (void)setChannel:(NSInteger)ch reverbDecaySec:(float)sec { _channels[ch].revDecaySec.store(sec); }
- (float)channelReverbDecaySec:(NSInteger)ch { return _channels[ch].revDecaySec.load(); }
- (float)channelPeakLevel:(NSInteger)ch { return _channels[ch].peak.load(); }

- (void)setMasterFaderDB:(float)db { _masterFaderDB.store(db); }
- (float)masterFaderDB { return _masterFaderDB.load(); }
- (void)setMasterEQBand:(NSInteger)band gainDB:(float)db {
    _masterEQDB[band].store(db);
    _masterEQDirty.store(true);
}
- (float)masterEQBandGainDB:(NSInteger)band { return _masterEQDB[band].load(); }
- (float)masterPeakLevel { return _masterPeak.load(); }

- (void)saveCurrentState {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setFloat:_masterFaderDB.load() forKey:@"master_fader"];
    for (int b = 0; b < 3; ++b) {
        [ud setFloat:_masterEQDB[b].load() forKey:[NSString stringWithFormat:@"master_eq_%d", b]];
    }
    for (int c = 0; c < kNumChannels; ++c) {
        [ud setBool:_channels[c].enabled.load() forKey:[NSString stringWithFormat:@"ch%d_on", c]];
        [ud setFloat:_channels[c].faderDB.load() forKey:[NSString stringWithFormat:@"ch%d_fader", c]];
        [ud setInteger:_channels[c].route.load() forKey:[NSString stringWithFormat:@"ch%d_route", c]];
        [ud setInteger:_channels[c].revStyle.load() forKey:[NSString stringWithFormat:@"ch%d_rev_style", c]];
        [ud setFloat:_channels[c].revMix.load() forKey:[NSString stringWithFormat:@"ch%d_rev_mix", c]];
        [ud setFloat:_channels[c].revPresenceDB.load() forKey:[NSString stringWithFormat:@"ch%d_rev_pres", c]];
        [ud setFloat:_channels[c].revDecaySec.load() forKey:[NSString stringWithFormat:@"ch%d_rev_dec", c]];
        for (int b = 0; b < kNumEQBands; ++b) {
            [ud setFloat:_channels[c].eqDB[b].load() forKey:[NSString stringWithFormat:@"ch%d_eq_%d", c, b]];
        }
    }
    [ud synchronize];
}

- (void)loadSavedState {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (![ud objectForKey:@"master_fader"]) return;
    _masterFaderDB.store([ud floatForKey:@"master_fader"]);
    for (int b = 0; b < 3; ++b) {
        _masterEQDB[b].store([ud floatForKey:[NSString stringWithFormat:@"master_eq_%d", b]]);
    }
    _masterEQDirty.store(true);
    for (int c = 0; c < kNumChannels; ++c) {
        _channels[c].enabled.store([ud boolForKey:[NSString stringWithFormat:@"ch%d_on", c]]);
        _channels[c].faderDB.store([ud floatForKey:[NSString stringWithFormat:@"ch%d_fader", c]]);
        _channels[c].route.store((int)[ud integerForKey:[NSString stringWithFormat:@"ch%d_route", c]]);
        _channels[c].revStyle.store((int)[ud integerForKey:[NSString stringWithFormat:@"ch%d_rev_style", c]]);
        _channels[c].revMix.store([ud floatForKey:[NSString stringWithFormat:@"ch%d_rev_mix", c]]);
        _channels[c].revPresenceDB.store([ud floatForKey:[NSString stringWithFormat:@"ch%d_rev_pres", c]]);
        _channels[c].revDecaySec.store([ud floatForKey:[NSString stringWithFormat:@"ch%d_rev_dec", c]]);
        for (int b = 0; b < kNumEQBands; ++b) {
            _channels[c].eqDB[b].store([ud floatForKey:[NSString stringWithFormat:@"ch%d_eq_%d", c, b]]);
        }
        _channels[c].eqDirty.store(true);
        _channels[c].revDirty.store(true);
    }
}
@end
