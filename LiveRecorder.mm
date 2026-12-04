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
    NSString *_pcmPath;
    NSString *_mp3Path;
    FILE *_pcmFile;
}

- (instancetype)init {
    if ((self = [super init])) {
        _ring = (float *)calloc((size_t)kRingFrames * 2, sizeof(float));
        _writeFrame.store(0);
        _readFrame.store(0);
        _active.store(false);
        _workerStarted.store(false);
        _activeAppenders.store(0);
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
    _pcmPath = [folder stringByAppendingPathComponent:[base stringByAppendingString:@".pcm"]];
    _mp3Path = [folder stringByAppendingPathComponent:[base stringByAppendingString:@".mp3"]];
    _pcmFile = fopen(_pcmPath.fileSystemRepresentation, "wb");
    if (!_pcmFile) {
        if (error) *error = [NSError errorWithDomain:@"LiveMixerRecorder" code:2
            userInfo:@{NSLocalizedDescriptionKey:@"No se pudo crear el archivo temporal en Grabaciones LiveMixer."}];
        return NO;
    }
    _sampleRate = sampleRate;
    _writeFrame.store(0, std::memory_order_relaxed);
    _readFrame.store(0, std::memory_order_relaxed);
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
                if (_pcmFile) fwrite(block, sizeof(short) * 2, count, _pcmFile);
                _readFrame.store(r + count, std::memory_order_release);
            } else if (!_active.load(std::memory_order_acquire) && _activeAppenders.load(std::memory_order_acquire) == 0) {
                break;
            } else {
                usleep(5000);
            }
        }
        if (_pcmFile) { fflush(_pcmFile); fclose(_pcmFile); _pcmFile = NULL; }
        [self encodePCMToMP3];
        _workerStarted.store(false, std::memory_order_release);
    }
}

- (void)encodePCMToMP3 {
    BOOL success = NO;
    FILE *in = fopen(_pcmPath.fileSystemRepresentation, "rb");
    FILE *out = fopen(_mp3Path.fileSystemRepresentation, "wb");
    lame_t lame = lame_init();
    if (in && out && lame) {
        lame_set_in_samplerate(lame, (int)_sampleRate);
        lame_set_out_samplerate(lame, (int)_sampleRate);
        lame_set_num_channels(lame, 2);
        lame_set_mode(lame, JOINT_STEREO);
        lame_set_brate(lame, 256);
        lame_set_quality(lame, 2);
        if (lame_init_params(lame) >= 0) {
            short sbuf[4096 * 2];
            unsigned char mp3buf[16384];
            size_t got;
            success = YES;
            while ((got = fread(sbuf, sizeof(short) * 2, 4096, in)) > 0) {
                int bytes = lame_encode_buffer_interleaved(lame, sbuf, (int)got, mp3buf, (int)sizeof(mp3buf));
                if (bytes < 0 || (bytes && fwrite(mp3buf, 1, (size_t)bytes, out) != (size_t)bytes)) { success = NO; break; }
            }
            if (success) {
                int bytes = lame_encode_flush(lame, mp3buf, (int)sizeof(mp3buf));
                if (bytes < 0 || (bytes && fwrite(mp3buf, 1, (size_t)bytes, out) != (size_t)bytes)) success = NO;
            }
        }
    }
    if (lame) lame_close(lame);
    if (in) fclose(in);
    if (out) { fflush(out); fclose(out); }
    if (success) {
        [[NSFileManager defaultManager] removeItemAtPath:_pcmPath error:nil];
    } else {
        [[NSFileManager defaultManager] removeItemAtPath:_mp3Path error:nil];
    }
    NSDictionary *info = success ? @{@"path":_mp3Path} : @{@"error":@"No se pudo convertir la grabación a MP3."};
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:LiveRecorderDidFinishNotification object:self userInfo:info];
    });
}

@end
