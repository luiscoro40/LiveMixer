#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, OutputRoute) {
    OutputRoute1 = 0,
    OutputRoute2 = 1,
    OutputRouteBoth = 2
};

typedef NS_ENUM(NSInteger, RCAInputSelection) {
    RCAInputLeft = 0,
    RCAInputRight = 1,
    RCAInputBothMono = 2
};

typedef NS_ENUM(NSInteger, ReverbStyle) {
    ReverbStyleRoom = 0,
    ReverbStyleHall = 1,
    ReverbStylePlate = 2,
    ReverbStyleVocal = 3,
    ReverbStyleLargeHall = 4,
    ReverbStyleConcert = 5
};

@interface LiveAudioEngine : NSObject

@property (nonatomic, readonly) BOOL isHardwareConnected;
@property (nonatomic, readonly) double sampleRate;
@property (nonatomic, readonly) NSInteger inputChannelCount;
@property (nonatomic, readonly) NSInteger maximumInputChannelCount;
@property (nonatomic, readonly) NSInteger sessionInputChannelCount;
- (float)rawInputPeakLevel:(NSInteger)channel;

- (BOOL)startEngine;
- (void)stopEngine;

// Controles por Canal (0 = Mic/Línea 1, 1 = Mic/Línea 2, 2 = Auxiliar Mono)
- (void)setChannel:(NSInteger)ch enabled:(BOOL)enabled;
- (BOOL)isChannelEnabled:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch faderDB:(float)db;
- (float)channelFaderDB:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch route:(OutputRoute)route;
- (OutputRoute)channelRoute:(NSInteger)ch;

// Selección de la fuente RCA del canal 3: L, R o L+R sumados a mono.
- (void)setRCAInputSelection:(RCAInputSelection)selection;
- (RCAInputSelection)rcaInputSelection;

- (void)setChannel:(NSInteger)ch eqBand:(NSInteger)band gainDB:(float)db;
- (float)channel:(NSInteger)ch eqBandGainDB:(NSInteger)band;
- (void)setChannel:(NSInteger)ch eqEnabled:(BOOL)enabled;
- (BOOL)channelEQEnabled:(NSInteger)ch;
- (void)setChannel:(NSInteger)ch reverbEnabled:(BOOL)enabled;
- (BOOL)channelReverbEnabled:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch reverbStyle:(ReverbStyle)style;
- (ReverbStyle)channelReverbStyle:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch reverbMix:(float)mix;
- (float)channelReverbMix:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch reverbPresenceDB:(float)db;
- (float)channelReverbPresenceDB:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch reverbDecaySec:(float)sec;
- (float)channelReverbDecaySec:(NSInteger)ch;

- (float)channelPeakLevel:(NSInteger)ch;

// Controles Máster (Sin Reverb, Salida 1 + 2 simultánea)
- (void)setMasterFaderDB:(float)db;
- (float)masterFaderDB;

- (void)setMasterEQBand:(NSInteger)band gainDB:(float)db;
- (float)masterEQBandGainDB:(NSInteger)band;

- (float)masterPeakLevel;

// Persistencia de estado
- (void)saveCurrentState;
- (void)loadSavedState;

@end
