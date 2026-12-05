#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>

// Aviso al terminar de guardar. userInfo:
//   éxito:  path, duration (segundos), bytes, warning (opcional)
//   error:  error (texto)
FOUNDATION_EXPORT NSString * const LiveRecorderDidFinishNotification;

@interface LiveRecorder : NSObject
@property (nonatomic, readonly, getter=isRecording) BOOL recording;
@property (nonatomic, readonly) double sampleRate;
@property (nonatomic, readonly) NSTimeInterval elapsedSeconds;      // tiempo grabado hasta ahora
@property (nonatomic, readonly) unsigned long long droppedFrames;   // audio perdido (si el iPad no pudo seguir el ritmo)
@property (nonatomic, readonly, copy) NSString *currentPath;

+ (unsigned long long)freeDiskBytes;

- (BOOL)startAtSampleRate:(double)sampleRate error:(NSError **)error;
- (void)stop;
// Se llama desde el hilo de audio: no bloquea ni reserva memoria.
- (void)appendLeft:(const float *)left right:(const float *)right frames:(UInt32)frames;
@end
