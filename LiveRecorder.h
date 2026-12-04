#import <Foundation/Foundation.h>
#import <AudioToolbox/AudioToolbox.h>

FOUNDATION_EXPORT NSString * const LiveRecorderDidFinishNotification;

@interface LiveRecorder : NSObject
@property (nonatomic, readonly, getter=isRecording) BOOL recording;
- (BOOL)startAtSampleRate:(double)sampleRate error:(NSError **)error;
- (void)stop;
- (void)appendLeft:(const float *)left right:(const float *)right frames:(UInt32)frames;
@end
