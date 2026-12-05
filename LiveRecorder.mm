#import "LiveRecorder.h"
#import <dispatch/dispatch.h>
#include "lame.h"
#include <atomic>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

NSString * const LiveRecorderDidFinishNotification = @"LiveRecorderDidFinishNotification";

static const uint64_t kRingFrames = 524288;                 // potencia de 2: casi 12 s a 44.1 kHz
static const uint64_t kRingMask   = kRingFrames - 1;
static const unsigned long long kMinStartBytes = 150ULL * 1024ULL * 1024ULL;   // para empezar
static const unsigned long long kMinKeepBytes  =  40ULL * 1024ULL * 1024ULL;   // si baja de aquí, se detiene y guarda

static inline short ToS16(float v) {
    if (v > 1.0f) v = 1.0f;
    if (v < -1.0f) v = -1.0f;
    return (short)(v * 32767.0f + (v >= 0.0f ? 0.5f : -0.5f));
}

// Grabación de la mezcla máster a MP3 256 kbps. El MP3 se codifica MIENTRAS se graba, en un hilo
// aparte: al pulsar detener solo falta vaciar un par de segundos, y si la app se cierra de golpe
// el archivo ya existe y se puede reproducir (no queda un temporal gigante sin convertir).
@implementation LiveRecorder {
    float *_ring;                          // estéreo entrelazado
    std::atomic<uint64_t> _writeFrame;
    std::atomic<uint64_t> _readFrame;
    std::atomic<uint64_t> _dropped;
    std::atomic<bool> _active;
    std::atomic<bool> _workerStarted;
    std::atomic<bool> _lowSpace;
    std::atomic<bool> _failed;
    std::atomic<uint32_t> _activeAppenders;
    double _sampleRate;
    NSString *_mp3Path;
    FILE *_mp3File;
    lame_t _lame;
}

- (instancetype)init {
    if ((self = [super init])) {
        _ring = (float *)calloc((size_t)kRingFrames * 2, sizeof(float));
        _writeFrame.store(0);
        _readFrame.store(0);
        _dropped.store(0);
        _active.store(false);
        _workerStarted.store(false);
        _lowSpace.store(false);
        _failed.store(false);
        _activeAppenders.store(0);
        _mp3File = NULL;
        _lame = NULL;
    }
    return self;
}

- (void)dealloc {
    [self stop];
    free(_ring);
}

+ (unsigned long long)freeDiskBytes {
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory() error:nil];
    return [attrs[NSFileSystemFreeSize] unsignedLongLongValue];
}

- (BOOL)isRecording { return _active.load(std::memory_order_acquire); }
- (double)sampleRate { return _sampleRate; }
- (NSString *)currentPath { return _mp3Path; }
- (unsigned long long)droppedFrames { return _dropped.load(std::memory_order_relaxed); }
- (NSTimeInterval)elapsedSeconds {
    if (_sampleRate <= 0) return 0;
    return (NSTimeInterval)_writeFrame.load(std::memory_order_relaxed) / _sampleRate;
}

static NSError *RecError(NSInteger code, NSString *msg) {
    return [NSError errorWithDomain:@"LiveMixerRecorder" code:code userInfo:@{NSLocalizedDescriptionKey: msg}];
}

- (BOOL)startAtSampleRate:(double)sampleRate error:(NSError **)error {
    if (!_ring) {
        if (error) *error = RecError(1, @"El grabador no está disponible.");
        return NO;
    }
    if (self.isRecording) {
        if (error) *error = RecError(1, @"La grabación ya está activa.");
        return NO;
    }
    if (_workerStarted.load()) {
        if (error) *error = RecError(4, @"Se está terminando de guardar la grabación anterior. Espera un momento.");
        return NO;
    }
    unsigned long long freeBytes = [LiveRecorder freeDiskBytes];
    if (freeBytes < kMinStartBytes) {
        if (error) *error = RecError(5, [NSString stringWithFormat:
            @"Queda poco espacio en el iPad (%llu MB libres). Libera espacio para grabar.", freeBytes / (1024ULL * 1024ULL)]);
        return NO;
    }

    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    NSString *folder = [docs stringByAppendingPathComponent:@"Grabaciones LiveMixer"];
    NSError *dirError = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:&dirError];
    if (dirError) { if (error) *error = dirError; return NO; }

    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    fmt.dateFormat = @"yyyy-MM-dd_HHmmss";
    NSString *base = [@"LiveMixer_" stringByAppendingString:[fmt stringFromDate:[NSDate date]]];
    _mp3Path = [folder stringByAppendingPathComponent:[base stringByAppendingString:@".mp3"]];

    _lame = lame_init();
    if (!_lame) {
        if (error) *error = RecError(6, @"No se pudo iniciar el codificador MP3.");
        return NO;
    }
    lame_set_in_samplerate(_lame, (int)sampleRate);
    lame_set_out_samplerate(_lame, (int)sampleRate);
    lame_set_num_channels(_lame, 2);
    lame_set_mode(_lame, JOINT_STEREO);
    lame_set_brate(_lame, 256);
    lame_set_quality(_lame, 5);          // 5 es rápido y a 256 kbps no se nota la diferencia: cuida el CPU del iPad 2
    if (lame_init_params(_lame) < 0) {
        lame_close(_lame); _lame = NULL;
        if (error) *error = RecError(6, @"No se pudo configurar el codificador MP3.");
        return NO;
    }

    _mp3File = fopen(_mp3Path.fileSystemRepresentation, "wb");
    if (!_mp3File) {
        lame_close(_lame); _lame = NULL;
        if (error) *error = RecError(2, @"No se pudo crear el archivo en Grabaciones LiveMixer.");
        return NO;
    }

    _sampleRate = sampleRate;
    _writeFrame.store(0, std::memory_order_relaxed);
    _readFrame.store(0, std::memory_order_relaxed);
    _dropped.store(0, std::memory_order_relaxed);
    _lowSpace.store(false);
    _failed.store(false);
    _workerStarted.store(true, std::memory_order_release);
    _active.store(true, std::memory_order_release);
    [NSThread detachNewThreadSelector:@selector(writerThread) toTarget:self withObject:nil];
    return YES;
}

- (void)stop {
    _active.store(false, std::memory_order_release);
}

- (void)appendLeft:(const float *)left right:(const float *)right frames:(UInt32)frames {
    if (!left || !right || !_active.load(std::memory_order_acquire)) return;
    _activeAppenders.fetch_add(1, std::memory_order_acq_rel);
    if (!_active.load(std::memory_order_acquire)) {
        _activeAppenders.fetch_sub(1, std::memory_order_release);
        return;
    }
    uint64_t w = _writeFrame.load(std::memory_order_relaxed);
    uint64_t r = _readFrame.load(std::memory_order_acquire);
    UInt32 i = 0;
    for (; i < frames; ++i) {
        if (w - r >= kRingFrames) break;          // nunca bloquea el hilo de audio
        uint64_t slot = (w & kRingMask) * 2;
        _ring[slot] = left[i];
        _ring[slot + 1] = right[i];
        ++w;
    }
    if (i < frames) _dropped.fetch_add(frames - i, std::memory_order_relaxed);
    _writeFrame.store(w, std::memory_order_release);
    _activeAppenders.fetch_sub(1, std::memory_order_release);
}

- (void)writerThread {
    @autoreleasepool {
        [NSThread setThreadPriority:0.4];          // el audio en vivo siempre tiene prioridad
        short block[2048 * 2];
        unsigned char mp3buf[16384];
        BOOL ok = YES;
        uint64_t lastSpaceCheck = 0;

        for (;;) {
            uint64_t r = _readFrame.load(std::memory_order_relaxed);
            uint64_t w = _writeFrame.load(std::memory_order_acquire);
            uint64_t available = w - r;
            if (available) {
                UInt32 count = (UInt32)MIN((uint64_t)2048, available);
                for (UInt32 i = 0; i < count; ++i) {
                    uint64_t slot = ((r + i) & kRingMask) * 2;
                    block[i * 2]     = ToS16(_ring[slot]);
                    block[i * 2 + 1] = ToS16(_ring[slot + 1]);
                }
                int bytes = lame_encode_buffer_interleaved(_lame, block, (int)count, mp3buf, (int)sizeof(mp3buf));
                if (bytes < 0) {
                    ok = NO;
                } else if (bytes > 0) {
                    if (fwrite(mp3buf, 1, (size_t)bytes, _mp3File) != (size_t)bytes) ok = NO;
                    fflush(_mp3File);              // así, aunque la app se cierre de golpe, casi todo queda en el archivo
                }
                _readFrame.store(r + count, std::memory_order_release);

                if (!ok) {                         // error de disco o de codificación: se detiene y se guarda lo que haya
                    _failed.store(true);
                    _active.store(false, std::memory_order_release);
                } else if (r + count - lastSpaceCheck >= (uint64_t)(_sampleRate * 5.0)) {
                    lastSpaceCheck = r + count;    // cada ~5 s se comprueba el espacio libre
                    if ([LiveRecorder freeDiskBytes] < kMinKeepBytes) {
                        _lowSpace.store(true);
                        _active.store(false, std::memory_order_release);
                    }
                }
                if (!ok) break;
            } else if (!_active.load(std::memory_order_acquire) && _activeAppenders.load(std::memory_order_acquire) == 0) {
                break;
            } else {
                usleep(5000);
            }
        }

        // Cierre del archivo: vaciar el codificador y escribir la cabecera con la duración exacta.
        if (ok && _lame && _mp3File) {
            int bytes = lame_encode_flush(_lame, mp3buf, (int)sizeof(mp3buf));
            if (bytes < 0 || (bytes > 0 && fwrite(mp3buf, 1, (size_t)bytes, _mp3File) != (size_t)bytes)) ok = NO;
            if (ok) lame_mp3_tags_fid(_lame, _mp3File);
        }
        if (_lame) { lame_close(_lame); _lame = NULL; }
        if (_mp3File) { fflush(_mp3File); fclose(_mp3File); _mp3File = NULL; }

        NSTimeInterval duration = (_sampleRate > 0) ? (NSTimeInterval)_readFrame.load() / _sampleRate : 0;
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:_mp3Path error:nil];
        unsigned long long fileBytes = [attrs[NSFileSize] unsignedLongLongValue];

        NSDictionary *info;
        if (fileBytes == 0 || duration < 0.2) {
            [[NSFileManager defaultManager] removeItemAtPath:_mp3Path error:nil];
            info = @{@"error": (_failed.load() ? @"No se pudo guardar la grabación." : @"La grabación fue demasiado corta y no se guardó.")};
        } else {
            NSMutableArray<NSString *> *warnings = [NSMutableArray array];
            if (_lowSpace.load()) [warnings addObject:@"Se detuvo porque el iPad se estaba quedando sin espacio."];
            if (_failed.load()) [warnings addObject:@"Hubo un error de escritura: la grabación puede estar incompleta."];
            double lostSeconds = (_sampleRate > 0) ? (double)_dropped.load() / _sampleRate : 0;
            if (lostSeconds >= 0.05) [warnings addObject:[NSString stringWithFormat:@"Se perdieron %.1f s de audio (el iPad no alcanzó a codificar).", lostSeconds]];
            NSMutableDictionary *d = [@{@"path": _mp3Path, @"duration": @(duration), @"bytes": @(fileBytes)} mutableCopy];
            if (warnings.count) d[@"warning"] = [warnings componentsJoinedByString:@"\n"];
            info = d;
        }
        _workerStarted.store(false, std::memory_order_release);
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:LiveRecorderDidFinishNotification object:self userInfo:info];
        });
    }
}

@end
