#import "LiveAudioEngine.h"
#import <AVFoundation/AVFoundation.h>
#import <AudioUnit/AudioUnit.h>
#import <AudioToolbox/AudioToolbox.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>
#include "LiveDSP.h"
#include "LMHarmony.h"
#import "LiveRecorder.h"

using namespace LiveDSP;

// El orden de los estilos del motor debe coincidir con el enum público.
static_assert((int)ReverbStyleRoom == StyleRoom && (int)ReverbStyleHall == StyleHall &&
              (int)ReverbStylePlate == StylePlate && (int)ReverbStyleVocal == StyleVocal &&
              (int)ReverbStyleGranHall == StyleGranHall && (int)ReverbStyleConcert == StyleConcert,
              "ReverbStyle no coincide con LiveDSP");

#define CH_OK(ch) ((ch) >= 0 && (ch) < kNumChannels)

static const int kMaxInputChannels = 4;   // L, R y, si el hardware las ofrece, 2 entradas más (RCA)

static inline float clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }

static AudioStreamBasicDescription MakeFloatFormat(Float64 fs, UInt32 channels) {
    AudioStreamBasicDescription fmt;
    memset(&fmt, 0, sizeof(fmt));
    fmt.mSampleRate = fs;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved;
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = channels;
    fmt.mBitsPerChannel = 32;
    fmt.mBytesPerFrame = 4;
    fmt.mBytesPerPacket = 4;
    return fmt;
}

@implementation LiveAudioEngine {
    AudioUnit _rioUnit;
    ChannelDSP _channels[kNumChannels];
    std::atomic<float> _masterFaderDB;
    std::atomic<float> _masterEQDB[3];
    std::atomic<bool> _masterEQDirty;
    std::atomic<float> _masterPeak;
    float _masterSmoothGain;
    Biquad _masterEQ[2][3];          // [salida 1 / salida 2][graves, medios, agudos]
    float _fs;
    BOOL _running;
    UInt32 _inChannels;              // canales reales de entrada que entrega el hardware (1 a 4)
    NSInteger _lastMaxIn;            // máximo de entradas que ofrecía la ruta al arrancar (para detectar cambios)

    // Buffers reservados una sola vez (nunca en el hilo de audio)
    AudioBufferList *_inList;        // lista con espacio real para kMaxInputChannels AudioBuffer
    float *_inBuf[kMaxInputChannels];// entradas físicas (L, R y las extra si existen)
    float *_auxBuf;                  // canal 3: auxiliar / RCA (propio, no comparte memoria)
    float *_chBuf;                   // salida temporal de cada canal
    LiveRecorder *_recorder;
    LMHarmony _harm;
    float *_harmBuf;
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
        _recorder = [[LiveRecorder alloc] init];
        _fs = 44100.0f;
        _inChannels = 2;
        _lastMaxIn = 0;
        _running = NO;
        _rioUnit = NULL;
        _masterFaderDB.store(0.0f);
        _masterSmoothGain = 1.0f;
        _masterEQDirty.store(true);
        _masterPeak.store(0.0f);
        for (int b = 0; b < 3; ++b) _masterEQDB[b].store(0.0f);
        for (int c = 0; c < kNumChannels; ++c) {
            for (int b = 0; b < kNumEQBands; ++b) _channels[c].eqDB[b].store(0.0f);
        }

        // --- Reserva de memoria correcta ---
        // AudioBufferList solo trae UN AudioBuffer dentro de la estructura. Para dos buffers hay
        // que reservar offsetof(mBuffers) + N * sizeof(AudioBuffer). Antes se reservaba uno solo
        // y se escribía un segundo: escritura fuera de memoria (corrupción y distorsión).
        size_t listSize = offsetof(AudioBufferList, mBuffers) + kMaxInputChannels * sizeof(AudioBuffer);
        _inList = (AudioBufferList *)calloc(1, listSize);
        for (int i = 0; i < kMaxInputChannels; ++i) _inBuf[i] = (float *)calloc(kMaxFrames, sizeof(float));
        _auxBuf   = (float *)calloc(kMaxFrames, sizeof(float));
        _chBuf    = (float *)calloc(kMaxFrames, sizeof(float));

        _harmBuf = (float *)calloc(kMaxFrames, sizeof(float));
        NSUserDefaults *hu = [NSUserDefaults standardUserDefaults];
        if ([hu objectForKey:@"harm_level"]) _harm.level = [hu floatForKey:@"harm_level"];
        _harm.safeMode = [hu boolForKey:@"harm_safe"];
        [self loadSavedState];

        NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
        [nc addObserver:self selector:@selector(handleInterruption:)
                   name:AVAudioSessionInterruptionNotification object:nil];
        [nc addObserver:self selector:@selector(handleRouteChange:)
                   name:AVAudioSessionRouteChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stopEngine];
    free(_inList);
    for (int i = 0; i < kMaxInputChannels; ++i) free(_inBuf[i]);
    free(_auxBuf);
    free(_chBuf);
    free(_harmBuf);
}

- (BOOL)isHardwareConnected {
    AVAudioSessionRouteDescription *route = [[AVAudioSession sharedInstance] currentRoute];
    return (route.inputs.count > 0 && route.outputs.count > 0);
}

- (double)sampleRate { return _fs; }
- (NSInteger)inputChannelCount { return (NSInteger)_inChannels; }
- (BOOL)auxIsIndependent { return _inChannels >= 3; }

- (NSString *)routeDescription {
    AVAudioSessionRouteDescription *route = [[AVAudioSession sharedInstance] currentRoute];
    AVAudioSessionPortDescription *inPort  = route.inputs.firstObject;
    AVAudioSessionPortDescription *outPort = route.outputs.firstObject;
    NSString *inName  = inPort.portName  ?: @"sin entrada";
    NSString *outName = outPort.portName ?: @"sin salida";
    return [NSString stringWithFormat:@"%@ → %@ • %.1f kHz • %ld entradas",
            inName, outName, _fs / 1000.0, (long)_inChannels];
}

#pragma mark - Sesión de audio y arranque

- (void)handleInterruption:(NSNotification *)note {
    NSInteger type = [note.userInfo[AVAudioSessionInterruptionTypeKey] integerValue];
    if (type != AVAudioSessionInterruptionTypeEnded) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_running) return;
        [[AVAudioSession sharedInstance] setActive:YES error:nil];
        [self stopEngine];
        [self startEngine];
    });
}

- (void)handleRouteChange:(NSNotification *)note {
    // Un cambio de ruta suele llegar en varias notificaciones seguidas: se agrupan en una sola.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_running) return;
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(restartIfRouteChanged) object:nil];
        [self performSelector:@selector(restartIfRouteChanged) withObject:nil afterDelay:0.4];
    });
}

// Si se conecta el Behringer con la app ya abierta, el iPad pasa de 1 entrada (micrófono interno)
// a las del iS202. Antes solo se reiniciaba si cambiaba la frecuencia, y las entradas nuevas
// (incluida la RCA) no se activaban hasta cerrar y abrir la app.
- (void)restartIfRouteChanged {
    if (!_running) return;
    AVAudioSession *session = [AVAudioSession sharedInstance];
    float newFs = (float)session.sampleRate;
    NSInteger maxIn = session.maximumInputNumberOfChannels;
    if (fabsf(newFs - _fs) > 1.0f || maxIn != _lastMaxIn) {
        [self stopEngine];
        [self startEngine];
    }
}

- (BOOL)startEngine {
    if (_rioUnit != NULL) return YES;   // ya estaba iniciado
    if (!_inList || !_auxBuf || !_chBuf) return NO;
    for (int i = 0; i < kMaxInputChannels; ++i) if (!_inBuf[i]) return NO;

    AVAudioSession *session = [AVAudioSession sharedInstance];
    NSError *err = nil;
    [session setCategory:AVAudioSessionCategoryPlayAndRecord
             withOptions:AVAudioSessionCategoryOptionMixWithOthers
                   error:&err];
    // Modo "measurement": desactiva el procesado automático del sistema en la entrada.
    [session setMode:AVAudioSessionModeMeasurement error:&err];
    [session setPreferredSampleRate:44100.0 error:&err];
    [session setPreferredIOBufferDuration:256.0 / 44100.0 error:&err];
    [session setActive:YES error:&err];

    // Si el hardware ofrece más de 2 entradas, se piden (hasta 4) para que la RCA sea un canal propio.
    NSInteger maxIn = session.maximumInputNumberOfChannels;
    _lastMaxIn = maxIn;
    if (maxIn > 2) {
        [session setPreferredInputNumberOfChannels:MIN(maxIn, (NSInteger)kMaxInputChannels) error:&err];
    }
    NSInteger hwIn = session.inputNumberOfChannels;
    UInt32 wantedIn = (hwIn >= 3) ? (UInt32)MIN(hwIn, (NSInteger)kMaxInputChannels) : 2;
    _fs = (float)session.sampleRate;
    if (_fs < 8000.0f) _fs = 44100.0f;

    // Si cambió la frecuencia de muestreo en plena grabación, el MP3 saldría con el tono cambiado:
    // se cierra y se guarda lo grabado hasta ahora.
    if (_recorder.isRecording && fabs(_recorder.sampleRate - (double)_fs) > 1.0) [_recorder stop];

    AudioComponentDescription desc = {
        kAudioUnitType_Output, kAudioUnitSubType_RemoteIO, kAudioUnitManufacturer_Apple, 0, 0
    };
    AudioComponent comp = AudioComponentFindNext(NULL, &desc);
    if (comp == NULL) return NO;
    if (AudioComponentInstanceNew(comp, &_rioUnit) != noErr || _rioUnit == NULL) {
        _rioUnit = NULL;
        return NO;
    }

    UInt32 one = 1;
    AudioUnitSetProperty(_rioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, &one, sizeof(one));
    AudioUnitSetProperty(_rioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, &one, sizeof(one));

    // iOS puede pedir bloques de hasta 4096 frames (p. ej. con la pantalla bloqueada).
    UInt32 maxFrames = (UInt32)kMaxFrames;
    AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_MaximumFramesPerSlice,
                         kAudioUnitScope_Global, 0, &maxFrames, sizeof(maxFrames));

    // Entrada: se intenta con los canales que reporta el hardware; si no se acepta, 2 y luego 1.
    _inChannels = wantedIn;
    AudioStreamBasicDescription inFmt = MakeFloatFormat(_fs, _inChannels);
    OSStatus st = AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_StreamFormat,
                                       kAudioUnitScope_Output, 1, &inFmt, sizeof(inFmt));
    if (st != noErr && _inChannels > 2) {
        _inChannels = 2;
        inFmt = MakeFloatFormat(_fs, 2);
        st = AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_StreamFormat,
                                  kAudioUnitScope_Output, 1, &inFmt, sizeof(inFmt));
    }
    if (st != noErr) {
        _inChannels = 1;
        inFmt = MakeFloatFormat(_fs, 1);
        st = AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_StreamFormat,
                                  kAudioUnitScope_Output, 1, &inFmt, sizeof(inFmt));
    }

    // Salida: dos canales (salida 1 y salida 2)
    AudioStreamBasicDescription outFmt = MakeFloatFormat(_fs, 2);
    OSStatus st2 = AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_StreamFormat,
                                        kAudioUnitScope_Input, 0, &outFmt, sizeof(outFmt));

    AURenderCallbackStruct cb = { RenderCallback, (__bridge void *)self };
    OSStatus st3 = AudioUnitSetProperty(_rioUnit, kAudioUnitProperty_SetRenderCallback,
                                        kAudioUnitScope_Input, 0, &cb, sizeof(cb));

    if (st != noErr || st2 != noErr || st3 != noErr || AudioUnitInitialize(_rioUnit) != noErr) {
        AudioComponentInstanceDispose(_rioUnit);
        _rioUnit = NULL;
        return NO;
    }

    // Los coeficientes dependen de la frecuencia de muestreo: se recalculan y se limpia el estado.
    for (int c = 0; c < kNumChannels; ++c) {
        _channels[c].resetState();
        _channels[c].eqSmooth = _channels[c].eqOn.load() ? 1.0f : 0.0f;   // arranca en el estado guardado
        _channels[c].markAllDirty();
    }
    for (int s = 0; s < 2; ++s) for (int b = 0; b < 3; ++b) _masterEQ[s][b].reset();
    _masterEQDirty.store(true);
    _masterSmoothGain = 0.0f;
    _harm.configure(_fs);

    if (AudioOutputUnitStart(_rioUnit) != noErr) {
        AudioUnitUninitialize(_rioUnit);
        AudioComponentInstanceDispose(_rioUnit);
        _rioUnit = NULL;
        return NO;
    }
    _running = YES;
    return YES;
}

- (void)stopEngine {
    _running = NO;
    if (_rioUnit) {
        AudioOutputUnitStop(_rioUnit);
        AudioUnitUninitialize(_rioUnit);
        AudioComponentInstanceDispose(_rioUnit);
        _rioUnit = NULL;
    }
}

#pragma mark - Procesado de audio (hilo de audio)

- (OSStatus)renderFrames:(UInt32)frames
             actionFlags:(AudioUnitRenderActionFlags *)flags
               timeStamp:(const AudioTimeStamp *)ts
                  output:(AudioBufferList *)ioData {
    if (ioData == NULL || ioData->mNumberBuffers == 0) return noErr;

    float *out1 = (float *)ioData->mBuffers[0].mData;
    float *out2 = (ioData->mNumberBuffers > 1) ? (float *)ioData->mBuffers[1].mData : NULL;

    // Bloque más grande de lo previsto: silencio seguro (antes se truncaba y quedaba basura).
    if (frames > (UInt32)kMaxFrames || out1 == NULL || _rioUnit == NULL) {
        for (UInt32 i = 0; i < ioData->mNumberBuffers; ++i) {
            if (ioData->mBuffers[i].mData) memset(ioData->mBuffers[i].mData, 0, ioData->mBuffers[i].mDataByteSize);
        }
        return noErr;
    }

    const size_t bytes = (size_t)frames * sizeof(float);

    // --- Entrada: lista con espacio real para los buffers que se declaran ---
    const UInt32 nIn = (_inChannels < (UInt32)kMaxInputChannels) ? _inChannels : (UInt32)kMaxInputChannels;
    _inList->mNumberBuffers = nIn;
    for (UInt32 i = 0; i < nIn; ++i) {
        _inList->mBuffers[i].mNumberChannels = 1;
        _inList->mBuffers[i].mDataByteSize = (UInt32)bytes;
        _inList->mBuffers[i].mData = _inBuf[i];
    }
    OSStatus status = AudioUnitRender(_rioUnit, flags, ts, 1, frames, _inList);

    const float *in[kMaxInputChannels];
    for (int i = 0; i < kMaxInputChannels; ++i) in[i] = _inBuf[i];
    if (status != noErr) {
        for (UInt32 i = 0; i < nIn; ++i) memset(_inBuf[i], 0, bytes);
    } else {
        for (UInt32 i = 0; i < nIn; ++i) {
            if (_inList->mBuffers[i].mData) in[i] = (const float *)_inList->mBuffers[i].mData;
        }
    }
    const float *inL = in[0];
    const float *inR = (nIn > 1) ? in[1] : in[0];     // hardware mono: ambos canales reciben lo mismo

    // Canal 3 (auxiliar / RCA), siempre en su propio buffer:
    //  - 4 entradas físicas: promedio de las dos entradas RCA (L y R)
    //  - 3 entradas físicas: la tercera entrada
    //  - 2 o menos: no hay RCA separada, queda la suma L+R de las entradas 1 y 2
    const float *auxSrc = _auxBuf;
    if (nIn >= 4) {
        for (UInt32 n = 0; n < frames; ++n) _auxBuf[n] = 0.5f * (in[2][n] + in[3][n]);
    } else if (nIn == 3) {
        auxSrc = in[2];                 // se usa directamente, sin copiar
    } else {
        for (UInt32 n = 0; n < frames; ++n) _auxBuf[n] = 0.5f * (inL[n] + inR[n]);
    }

    memset(out1, 0, bytes);
    if (out2) memset(out2, 0, bytes);

    const float smoothCoeff = 1.0f - std::exp(-1.0f / (0.005f * _fs));
    _harm.process(inL, (nIn > 1) ? inR : NULL, _harmBuf, (int)frames, _fs);
    const float *sources[kNumChannels] = { _harmBuf, inR, auxSrc };

    for (int c = 0; c < kNumChannels; ++c) {
        ChannelDSP &ch = _channels[c];
        ch.processBlock(sources[c], _chBuf, (int)frames, _fs, smoothCoeff);

        int route = ch.route.load();
        if (route == OutputRoute1 || route == OutputRouteBoth) {
            for (UInt32 n = 0; n < frames; ++n) out1[n] += _chBuf[n];
        }
        if (out2 && (route == OutputRoute2 || route == OutputRouteBoth)) {
            for (UInt32 n = 0; n < frames; ++n) out2[n] += _chBuf[n];
        }
    }

    // --- Máster: el EQ ahora se aplica a las DOS salidas (antes solo a la salida 1) ---
    if (_masterEQDirty.exchange(false)) {
        for (int s = 0; s < 2; ++s) {
            _masterEQ[s][0].setPeaking(_fs, 80.0f,    0.9f, _masterEQDB[0].load());
            _masterEQ[s][1].setPeaking(_fs, 1000.0f,  1.0f, _masterEQDB[1].load());
            _masterEQ[s][2].setPeaking(_fs, 10000.0f, 0.9f, _masterEQDB[2].load());
        }
    }

    const float masterTarget = dbToLinear(_masterFaderDB.load());
    float mPeak = 0.0f;
    for (UInt32 n = 0; n < frames; ++n) {
        _masterSmoothGain += smoothCoeff * (masterTarget - _masterSmoothGain);
        float y1 = out1[n];
        for (int b = 0; b < 3; ++b) y1 = _masterEQ[0][b].process(y1);
        y1 = softClip(y1 * _masterSmoothGain);
        out1[n] = y1;
        mPeak = std::max(mPeak, std::fabs(y1));

        if (out2) {
            float y2 = out2[n];
            for (int b = 0; b < 3; ++b) y2 = _masterEQ[1][b].process(y2);
            y2 = softClip(y2 * _masterSmoothGain);
            out2[n] = y2;
            mPeak = std::max(mPeak, std::fabs(y2));
        }
    }
    _masterPeak.store(mPeak);
    // Captura la mezcla estéreo FINAL: después del EQ, fader máster y soft clip.
    if (_recorder.isRecording) [_recorder appendLeft:out1 right:(out2 ? out2 : out1) frames:frames];
    return noErr;
}

#pragma mark - Controles por canal

- (void)setChannel:(NSInteger)ch enabled:(BOOL)enabled { if (CH_OK(ch)) _channels[ch].enabled.store(enabled); }
- (BOOL)isChannelEnabled:(NSInteger)ch { return CH_OK(ch) ? _channels[ch].enabled.load() : NO; }
- (void)setChannel:(NSInteger)ch faderDB:(float)db { if (CH_OK(ch)) _channels[ch].faderDB.store(clampf(db, -60.0f, 6.0f)); }
- (float)channelFaderDB:(NSInteger)ch { return CH_OK(ch) ? _channels[ch].faderDB.load() : 0.0f; }
- (void)setChannel:(NSInteger)ch route:(OutputRoute)route {
    if (CH_OK(ch) && route >= OutputRoute1 && route <= OutputRouteBoth) _channels[ch].route.store((int)route);
}
- (OutputRoute)channelRoute:(NSInteger)ch { return CH_OK(ch) ? (OutputRoute)_channels[ch].route.load() : OutputRouteBoth; }

#pragma mark - Interruptores independientes de EQ y reverb

- (void)setChannel:(NSInteger)ch eqEnabled:(BOOL)on { if (CH_OK(ch)) _channels[ch].eqOn.store(on); }
- (BOOL)isChannelEQEnabled:(NSInteger)ch { return CH_OK(ch) ? _channels[ch].eqOn.load() : NO; }
- (void)setChannel:(NSInteger)ch reverbEnabled:(BOOL)on { if (CH_OK(ch)) _channels[ch].revOn.store(on); }
- (BOOL)isChannelReverbEnabled:(NSInteger)ch { return CH_OK(ch) ? _channels[ch].revOn.load() : NO; }

#pragma mark - EQ y presets de EQ

- (void)setChannel:(NSInteger)ch eqBand:(NSInteger)band gainDB:(float)db {
    if (!CH_OK(ch) || band < 0 || band >= kNumEQBands) return;
    _channels[ch].eqDB[band].store(clampf(db, -12.0f, 12.0f));
    _channels[ch].eqDirty.store(true);
}
- (float)channel:(NSInteger)ch eqBandGainDB:(NSInteger)band {
    if (!CH_OK(ch) || band < 0 || band >= kNumEQBands) return 0.0f;
    return _channels[ch].eqDB[band].load();
}

+ (NSArray<NSString *> *)eqPresetNames {
    return @[@"Plano", @"Voz masculina", @"Voz femenina", @"Cálido", @"Música"];
}

+ (NSArray<NSNumber *> *)eqPresetGainsAtIndex:(NSInteger)index {
    if (index < 0 || index >= kNumEQPresets) return nil;
    NSMutableArray<NSNumber *> *arr = [NSMutableArray arrayWithCapacity:kNumEQBands];
    for (int b = 0; b < kNumEQBands; ++b) [arr addObject:@(kEQPresetGains[index][b])];
    return arr;
}

- (void)setChannel:(NSInteger)ch applyEQPreset:(NSInteger)index {
    if (!CH_OK(ch) || index < 0 || index >= kNumEQPresets) return;
    for (int b = 0; b < kNumEQBands; ++b) _channels[ch].eqDB[b].store(kEQPresetGains[index][b]);
    _channels[ch].eqDirty.store(true);
}

- (NSInteger)matchingEQPresetForChannel:(NSInteger)ch {
    if (!CH_OK(ch)) return -1;
    for (int p = 0; p < kNumEQPresets; ++p) {
        BOOL same = YES;
        for (int b = 0; b < kNumEQBands; ++b) {
            if (std::fabs(_channels[ch].eqDB[b].load() - kEQPresetGains[p][b]) > 0.05f) { same = NO; break; }
        }
        if (same) return p;
    }
    return -1;
}

#pragma mark - Reverb

+ (NSArray<NSString *> *)reverbStyleNames {
    return @[@"Room", @"Hall", @"Plate", @"Vocal", @"Gran Hall", @"Concert"];
}

+ (BOOL)reverbStyleHasDefinedValues:(ReverbStyle)style {
    return style >= ReverbStyleRoom && style <= ReverbStyleConcert;   // los 6 estilos traen sus valores
}

- (void)setChannel:(NSInteger)ch reverbStyle:(ReverbStyle)style {
    if (!CH_OK(ch) || style < ReverbStyleRoom || style > ReverbStyleConcert) return;
    _channels[ch].revStyle.store((int)style);
    _channels[ch].revDirty.store(true);
}
- (ReverbStyle)channelReverbStyle:(NSInteger)ch { return CH_OK(ch) ? (ReverbStyle)_channels[ch].revStyle.load() : ReverbStyleVocal; }

- (void)setChannel:(NSInteger)ch selectReverbStyleApplyingValues:(ReverbStyle)style {
    if (!CH_OK(ch) || style < ReverbStyleRoom || style > ReverbStyleConcert) return;
    ChannelDSP &c = _channels[ch];
    const ReverbDefaults &d = kReverbDefaults[style];
    c.revDecaySec.store(d.decaySec);
    c.revMix.store(d.mix);
    c.revPresenceDB.store(d.presenceDB);
    c.revStyle.store((int)style);
    c.revDirty.store(true);
}

- (void)setChannel:(NSInteger)ch reverbMix:(float)mix { if (CH_OK(ch)) _channels[ch].revMix.store(clampf(mix, 0.0f, 1.0f)); }
- (float)channelReverbMix:(NSInteger)ch { return CH_OK(ch) ? _channels[ch].revMix.load() : 0.0f; }
- (void)setChannel:(NSInteger)ch reverbPresenceDB:(float)db {
    if (!CH_OK(ch)) return;
    _channels[ch].revPresenceDB.store(clampf(db, -6.0f, 12.0f));
    _channels[ch].revDirty.store(true);
}
- (float)channelReverbPresenceDB:(NSInteger)ch { return CH_OK(ch) ? _channels[ch].revPresenceDB.load() : 0.0f; }
- (void)setChannel:(NSInteger)ch reverbDecaySec:(float)sec {
    if (!CH_OK(ch)) return;
    _channels[ch].revDecaySec.store(clampf(sec, 0.3f, 5.0f));
    _channels[ch].revDirty.store(true);   // la ganancia de realimentación se recalcula solo al cambiar
}
- (float)channelReverbDecaySec:(NSInteger)ch { return CH_OK(ch) ? _channels[ch].revDecaySec.load() : 1.4f; }
#pragma mark - Efectos adicionales (botón "+")

+ (NSArray<NSString *> *)effectNames {
    return @[@"Compresor", @"Limitador", @"Delay", @"Puerta de ruido", @"Pasa-altos", @"De-esser"];
}

+ (NSArray<NSString *> *)effectShortNames {
    return @[@"COMP", @"LIMIT", @"DELAY", @"PUERTA", @"LOW CUT", @"DE-ESS"];
}

+ (NSArray<NSString *> *)effectDescriptions {
    return @[@"nivela el volumen de la voz",
             @"evita que la señal sature",
             @"eco con repeticiones",
             @"silencia el ruido de fondo",
             @"corta graves y golpes",
             @"suaviza las \"s\" fuertes"];
}

+ (NSArray<NSDictionary *> *)effectParameterInfo:(NSInteger)effect {
    if (effect < 0 || effect >= kNumFX) return @[];
    const FXInfo &info = kFXInfo[effect];
    NSMutableArray<NSDictionary *> *arr = [NSMutableArray arrayWithCapacity:info.numParams];
    for (int k = 0; k < info.numParams; ++k) {
        const FXParamInfo &q = info.params[k];
        [arr addObject:@{@"name": [NSString stringWithUTF8String:q.name],
                         @"min":  @(q.minV),
                         @"max":  @(q.maxV),
                         @"def":  @(q.defV),
                         @"unit": [NSString stringWithUTF8String:q.unit]}];
    }
    return arr;
}

#define FX_OK(ch, fx) (CH_OK(ch) && (fx) >= 0 && (fx) < kNumFX)

- (void)setChannel:(NSInteger)ch effect:(NSInteger)fx added:(BOOL)added {
    if (!FX_OK(ch, fx)) return;
    _channels[ch].fxAdded[fx].store(added);
    if (!added) _channels[ch].fxOn[fx].store(false);     // un efecto quitado no suena
}
- (BOOL)isChannel:(NSInteger)ch effectAdded:(NSInteger)fx { return FX_OK(ch, fx) ? _channels[ch].fxAdded[fx].load() : NO; }

- (void)setChannel:(NSInteger)ch effect:(NSInteger)fx enabled:(BOOL)on {
    if (!FX_OK(ch, fx)) return;
    _channels[ch].fxOn[fx].store(on && _channels[ch].fxAdded[fx].load());
}
- (BOOL)isChannel:(NSInteger)ch effectEnabled:(NSInteger)fx { return FX_OK(ch, fx) ? _channels[ch].fxOn[fx].load() : NO; }

- (void)setChannel:(NSInteger)ch effect:(NSInteger)fx parameter:(NSInteger)p value:(float)v {
    if (!FX_OK(ch, fx) || p < 0 || p >= kFXInfo[fx].numParams) return;
    const FXParamInfo &q = kFXInfo[fx].params[p];
    _channels[ch].fxParam[fx][p].store(clampf(v, q.minV, q.maxV));
    _channels[ch].fxDirty.store(true);
}
- (float)channel:(NSInteger)ch effect:(NSInteger)fx parameter:(NSInteger)p {
    if (!FX_OK(ch, fx) || p < 0 || p >= kFXInfo[fx].numParams) return 0.0f;
    return _channels[ch].fxParam[fx][p].load();
}

- (BOOL)harmonyOn { return _harm.on.load(); }
- (void)setHarmonyOn:(BOOL)v { _harm.on = v; }
- (BOOL)harmonyThird { return _harm.third.load(); }
- (void)setHarmonyThird:(BOOL)v { _harm.third = v; }
- (BOOL)harmonySafe { return _harm.safeMode.load(); }
- (void)setHarmonySafe:(BOOL)v { _harm.safeMode = v; [[NSUserDefaults standardUserDefaults] setBool:v forKey:@"harm_safe"]; }
- (float)harmonyLevel { return _harm.level.load(); }
- (void)setHarmonyLevel:(float)v { _harm.level = v; [[NSUserDefaults standardUserDefaults] setFloat:v forKey:@"harm_level"]; }
- (NSString *)harmonyChordName {
    int c = _harm.chord.load();
    if (c < 0) return @"—";
    NSArray *n = @[@"Do",@"Do#",@"Re",@"Mib",@"Mi",@"Fa",@"Fa#",@"Sol",@"Lab",@"La",@"Sib",@"Si"];
    return [n[c % 12] stringByAppendingString:(c < 12 ? @"" : @"m")];
}

- (float)channelPeakLevel:(NSInteger)ch { return CH_OK(ch) ? _channels[ch].peak.load() : 0.0f; }

#pragma mark - Máster

- (void)setMasterFaderDB:(float)db { _masterFaderDB.store(clampf(db, -60.0f, 6.0f)); }
- (float)masterFaderDB { return _masterFaderDB.load(); }
- (void)setMasterEQBand:(NSInteger)band gainDB:(float)db {
    if (band < 0 || band >= 3) return;
    _masterEQDB[band].store(clampf(db, -12.0f, 12.0f));
    _masterEQDirty.store(true);
}
- (float)masterEQBandGainDB:(NSInteger)band { return (band >= 0 && band < 3) ? _masterEQDB[band].load() : 0.0f; }
- (float)masterPeakLevel { return _masterPeak.load(); }

- (BOOL)startRecording:(NSError **)error {
    if (_rioUnit == NULL) {
        if (error) *error = [NSError errorWithDomain:@"LiveMixerRecorder" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"El motor de audio no está iniciado. Revisa el Behringer y vuelve a intentar."}];
        return NO;
    }
    if (!_recorder) _recorder = [[LiveRecorder alloc] init];
    return [_recorder startAtSampleRate:_fs error:error];
}
- (void)stopRecording { [_recorder stop]; }
- (BOOL)isRecording { return _recorder.isRecording; }
- (NSTimeInterval)recordingElapsedSeconds { return _recorder.elapsedSeconds; }

#pragma mark - Persistencia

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
        [ud setBool:_channels[c].eqOn.load() forKey:[NSString stringWithFormat:@"ch%d_eq_on", c]];
        [ud setBool:_channels[c].revOn.load() forKey:[NSString stringWithFormat:@"ch%d_rev_on", c]];
        [ud setInteger:_channels[c].revStyle.load() forKey:[NSString stringWithFormat:@"ch%d_rev_style", c]];
        [ud setFloat:_channels[c].revMix.load() forKey:[NSString stringWithFormat:@"ch%d_rev_mix", c]];
        [ud setFloat:_channels[c].revPresenceDB.load() forKey:[NSString stringWithFormat:@"ch%d_rev_pres", c]];
        [ud setFloat:_channels[c].revDecaySec.load() forKey:[NSString stringWithFormat:@"ch%d_rev_dec", c]];
        for (int b = 0; b < kNumEQBands; ++b) {
            [ud setFloat:_channels[c].eqDB[b].load() forKey:[NSString stringWithFormat:@"ch%d_eq_%d", c, b]];
        }
        for (int f = 0; f < kNumFX; ++f) {
            [ud setBool:_channels[c].fxAdded[f].load() forKey:[NSString stringWithFormat:@"ch%d_fx%d_added", c, f]];
            [ud setBool:_channels[c].fxOn[f].load() forKey:[NSString stringWithFormat:@"ch%d_fx%d_on", c, f]];
            for (int k = 0; k < kFXInfo[f].numParams; ++k) {
                [ud setFloat:_channels[c].fxParam[f][k].load() forKey:[NSString stringWithFormat:@"ch%d_fx%d_p%d", c, f, k]];
            }
        }
    }
    [ud synchronize];
}

- (void)loadSavedState {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (![ud objectForKey:@"master_fader"]) return;
    _masterFaderDB.store(clampf([ud floatForKey:@"master_fader"], -60.0f, 6.0f));
    for (int b = 0; b < 3; ++b) {
        _masterEQDB[b].store(clampf([ud floatForKey:[NSString stringWithFormat:@"master_eq_%d", b]], -12.0f, 12.0f));
    }
    _masterEQDirty.store(true);
    for (int c = 0; c < kNumChannels; ++c) {
        ChannelDSP &ch = _channels[c];
        ch.enabled.store([ud boolForKey:[NSString stringWithFormat:@"ch%d_on", c]]);
        ch.faderDB.store(clampf([ud floatForKey:[NSString stringWithFormat:@"ch%d_fader", c]], -60.0f, 6.0f));
        int route = (int)[ud integerForKey:[NSString stringWithFormat:@"ch%d_route", c]];
        ch.route.store((route >= 0 && route <= 2) ? route : (int)OutputRouteBoth);

        // Claves nuevas: si no existen (estado guardado por la versión anterior), EQ y reverb quedan encendidos.
        NSString *eqOnKey  = [NSString stringWithFormat:@"ch%d_eq_on", c];
        NSString *revOnKey = [NSString stringWithFormat:@"ch%d_rev_on", c];
        ch.eqOn.store([ud objectForKey:eqOnKey]  ? [ud boolForKey:eqOnKey]  : YES);
        ch.revOn.store([ud objectForKey:revOnKey] ? [ud boolForKey:revOnKey] : YES);

        int style = (int)[ud integerForKey:[NSString stringWithFormat:@"ch%d_rev_style", c]];
        ch.revStyle.store((style >= 0 && style < kNumReverbStyles) ? style : (int)StyleVocal);
        ch.revMix.store(clampf([ud floatForKey:[NSString stringWithFormat:@"ch%d_rev_mix", c]], 0.0f, 1.0f));
        ch.revPresenceDB.store(clampf([ud floatForKey:[NSString stringWithFormat:@"ch%d_rev_pres", c]], -6.0f, 12.0f));
        ch.revDecaySec.store(clampf([ud floatForKey:[NSString stringWithFormat:@"ch%d_rev_dec", c]], 0.3f, 5.0f));
        for (int b = 0; b < kNumEQBands; ++b) {
            ch.eqDB[b].store(clampf([ud floatForKey:[NSString stringWithFormat:@"ch%d_eq_%d", c, b]], -12.0f, 12.0f));
        }
        // Efectos adicionales: si no existen en el estado guardado (versiones anteriores), quedan sin agregar.
        for (int f = 0; f < kNumFX; ++f) {
            NSString *addedKey = [NSString stringWithFormat:@"ch%d_fx%d_added", c, f];
            BOOL added = [ud objectForKey:addedKey] ? [ud boolForKey:addedKey] : NO;
            ch.fxAdded[f].store(added);
            ch.fxOn[f].store(added && [ud boolForKey:[NSString stringWithFormat:@"ch%d_fx%d_on", c, f]]);
            for (int k = 0; k < kFXInfo[f].numParams; ++k) {
                NSString *pKey = [NSString stringWithFormat:@"ch%d_fx%d_p%d", c, f, k];
                if ([ud objectForKey:pKey]) {
                    const FXParamInfo &q = kFXInfo[f].params[k];
                    ch.fxParam[f][k].store(clampf([ud floatForKey:pKey], q.minV, q.maxV));
                }
            }
        }
        ch.markAllDirty();
    }
}

@end
