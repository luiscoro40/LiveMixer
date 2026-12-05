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

static const uint64_t kRingFrames = 262144; // casi 6 segundos a 44.1 kHz

@implementation LiveRecorder {
    float *_ring;
    std::atomic<uint64_t> _writeFrame;
    std::atomic<uint64_t> _readFrame;
    std::atomic<bool> _active;
    std::atomic<bool> _workerStarted;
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
        _active.store(false);
        _workerStarted.store(false);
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

- (BOOL)isRecording { return _active.load(std::memory_order_acquire); }

- (BOOL)startAtSampleRate:(double)sampleRate error:(NSError **)error {
    if (!_ring || self.isRecording || _workerStarted.load()) {
        if (error) *error = [NSError errorWithDomain:@"LiveMixerRecorder" code:1
            userInfo:@{NSLocalizedDescriptionKey:@"La grabación ya está activa o el grabador no está disponible."}];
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
        if (error) *error = [NSError errorWithDomain:@"LiveMixerRecorder" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"No se pudo iniciar el codificador MP3."}];
        return NO;
    }
    _sampleRate = sampleRate;
    lame_set_in_samplerate(_lame, (int)sampleRate);
    lame_set_out_samplerate(_lame, (int)sampleRate);
    lame_set_num_channels(_lame, 2);
    lame_set_mode(_lame, JOINT_STEREO);
    lame_set_brate(_lame, 256);
    lame_set_quality(_lame, 2);
    if (lame_init_params(_lame) < 0) {
        lame_close(_lame);
        _lame = NULL;
        if (error) *error = [NSError errorWithDomain:@"LiveMixerRecorder" code:3
            userInfo:@{NSLocalizedDescriptionKey:@"No se pudieron configurar los parámetros de MP3."}];
        return NO;
    }

    _mp3File = fopen(_mp3Path.fileSystemRepresentation, "wb");
    if (!_mp3File) {
        lame_close(_lame);
        _lame = NULL;
        if (error) *error = [NSError errorWithDomain:@"LiveMixerRecorder" code:4
            userInfo:@{NSLocalizedDescriptionKey:@"No se pudo crear el archivo MP3 en Grabaciones LiveMixer."}];
        return NO;
    }

    _writeFrame.store(0, std::memory_order_relaxed);
    _readFrame.store(0, std::memory_order_relaxed);
    _activeAppenders.store(0, std::memory_order_relaxed);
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
    for (UInt32 i = 0; i < frames; ++i) {
        if (w - r >= kRingFrames) break; // nunca bloquea el hilo de audio
        uint64_t slot = (w % kRingFrames) * 2;
        _ring[slot] = left[i];
        _ring[slot + 1] = right[i];
        ++w;
    }
    _writeFrame.store(w, std::memory_order_release);
    _activeAppenders.fetch_sub(1, std::memory_order_release);
}

- (void)writerThread {
    @autoreleasepool {
        short block[4096 * 2];
        unsigned char mp3buf[16384];
        BOOL success = YES;

        for (;;) {
            uint64_t r = _readFrame.load(std::memory_order_relaxed);
            uint64_t w = _writeFrame.load(std::memory_order_acquire);
            uint64_t available = w - r;

            if (available) {
                UInt32 count = (UInt32)MIN((uint64_t)4096, available);
                for (UInt32 i = 0; i < count; ++i) {
                    uint64_t slot = ((r + i) % kRingFrames) * 2;
                    float left = _ring[slot];
                    float right = _ring[slot + 1];
                    if (left > 1.0f) left = 1.0f;
                    if (left < -1.0f) left = -1.0f;
                    if (right > 1.0f) right = 1.0f;
                    if (right < -1.0f) right = -1.0f;
                    block[i * 2] = (short)(left * 32767.0f);
                    block[i * 2 + 1] = (short)(right * 32767.0f);
                }

                int bytes = lame_encode_buffer_interleaved(_lame, block, (int)count, mp3buf, (int)sizeof(mp3buf));
                if (bytes < 0 || (bytes > 0 && fwrite(mp3buf, 1, (size_t)bytes, _mp3File) != (size_t)bytes)) {
                    success = NO;
                    _active.store(false, std::memory_order_release);
                }
                _readFrame.store(r + count, std::memory_order_release);
                if (!success) break;
            } else if (!_active.load(std::memory_order_acquire) &&
                       _activeAppenders.load(std::memory_order_acquire) == 0) {
                break;
            } else {
                usleep(5000);
            }
        }

        if (success && _lame && _mp3File) {
            int bytes = lame_encode_flush(_lame, mp3buf, (int)sizeof(mp3buf));
            if (bytes < 0 || (bytes > 0 && fwrite(mp3buf, 1, (size_t)bytes, _mp3File) != (size_t)bytes)) {
                success = NO;
            }
        }

        if (_mp3File) {
            if (fflush(_mp3File) != 0) success = NO;
            fclose(_mp3File);
            _mp3File = NULL;
        }
        if (_lame) {
            lame_close(_lame);
            _lame = NULL;
        }

        if (success) {
            NSDictionary *info = @{@"path":_mp3Path};
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:LiveRecorderDidFinishNotification object:self userInfo:info];
            });
        } else {
            [[NSFileManager defaultManager] removeItemAtPath:_mp3Path error:nil];
            NSDictionary *info = @{@"error":@"Falló la escritura o finalización del archivo MP3."};
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:LiveRecorderDidFinishNotification object:self userInfo:info];
            });
        }
        _workerStarted.store(false, std::memory_order_release);
    }
}

@end
