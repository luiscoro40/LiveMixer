#import <Foundation/Foundation.h>
FOUNDATION_EXPORT NSString * const LiveRecorderDidFinishNotification;

typedef NS_ENUM(NSInteger, OutputRoute) {
    OutputRoute1 = 0,
    OutputRoute2 = 1,
    OutputRouteBoth = 2
};

typedef NS_ENUM(NSInteger, ReverbStyle) {
    ReverbStyleRoom = 0,
    ReverbStyleHall = 1,
    ReverbStylePlate = 2,
    ReverbStyleVocal = 3,
    ReverbStyleGranHall = 4,
    ReverbStyleConcert = 5
};

@interface LiveAudioEngine : NSObject

@property (nonatomic, readonly) BOOL isHardwareConnected;
@property (nonatomic, readonly) double sampleRate;
// Entradas físicas que entrega el hardware al iPad (1, 2, 3 o 4).
@property (nonatomic, readonly) NSInteger inputChannelCount;
// YES si el canal 3 (RCA) llega como entrada propia; NO si es la suma L+R de las entradas 1 y 2.
@property (nonatomic, readonly) BOOL auxIsIndependent;

- (BOOL)startEngine;
- (void)stopEngine;

// Texto del estado real de la ruta de audio (entrada, salida y frecuencia).
- (NSString *)routeDescription;

// Controles por Canal (0 = Mic/Línea 1, 1 = Mic/Línea 2, 2 = Auxiliar Mono / RCA)
- (void)setChannel:(NSInteger)ch enabled:(BOOL)enabled;
- (BOOL)isChannelEnabled:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch faderDB:(float)db;
- (float)channelFaderDB:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch route:(OutputRoute)route;
- (OutputRoute)channelRoute:(NSInteger)ch;

// Interruptores independientes por canal
- (void)setChannel:(NSInteger)ch eqEnabled:(BOOL)on;
- (BOOL)isChannelEQEnabled:(NSInteger)ch;
- (void)setChannel:(NSInteger)ch reverbEnabled:(BOOL)on;
- (BOOL)isChannelReverbEnabled:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch eqBand:(NSInteger)band gainDB:(float)db;
- (float)channel:(NSInteger)ch eqBandGainDB:(NSInteger)band;

// Presets de ecualización: Plano, Voz masculina, Voz femenina, Cálido, Música
+ (NSArray<NSString *> *)eqPresetNames;
+ (NSArray<NSNumber *> *)eqPresetGainsAtIndex:(NSInteger)index;
- (void)setChannel:(NSInteger)ch applyEQPreset:(NSInteger)index;
// Devuelve el índice del preset que coincide con el EQ actual, o -1 si es personalizado.
- (NSInteger)matchingEQPresetForChannel:(NSInteger)ch;

// Reverb
+ (NSArray<NSString *> *)reverbStyleNames;
// YES para Gran Hall y Concert: al seleccionarlos se aplican sus valores definidos.
+ (BOOL)reverbStyleHasDefinedValues:(ReverbStyle)style;
- (void)setChannel:(NSInteger)ch reverbStyle:(ReverbStyle)style;
- (ReverbStyle)channelReverbStyle:(NSInteger)ch;
// Selecciona el estilo y, si es Gran Hall o Concert, aplica su duración, mezcla y presencia.
- (void)setChannel:(NSInteger)ch selectReverbStyleApplyingValues:(ReverbStyle)style;

- (void)setChannel:(NSInteger)ch reverbMix:(float)mix;
- (float)channelReverbMix:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch reverbPresenceDB:(float)db;
- (float)channelReverbPresenceDB:(NSInteger)ch;

- (void)setChannel:(NSInteger)ch reverbDecaySec:(float)sec;
- (float)channelReverbDecaySec:(NSInteger)ch;


// Efectos adicionales por canal (botón "+"): Compresor, Limitador, Delay, Puerta de ruido, Pasa-altos, De-esser
+ (NSArray<NSString *> *)effectNames;
+ (NSArray<NSString *> *)effectShortNames;
+ (NSArray<NSString *> *)effectDescriptions;
// Cada parámetro: @{@"name", @"min", @"max", @"def", @"unit"}
+ (NSArray<NSDictionary *> *)effectParameterInfo:(NSInteger)effect;
- (void)setChannel:(NSInteger)ch effect:(NSInteger)fx added:(BOOL)added;
- (BOOL)isChannel:(NSInteger)ch effectAdded:(NSInteger)fx;
- (void)setChannel:(NSInteger)ch effect:(NSInteger)fx enabled:(BOOL)on;
- (BOOL)isChannel:(NSInteger)ch effectEnabled:(NSInteger)fx;
- (void)setChannel:(NSInteger)ch effect:(NSInteger)fx parameter:(NSInteger)p value:(float)v;
- (float)channel:(NSInteger)ch effect:(NSInteger)fx parameter:(NSInteger)p;

// Armonizador (voz del canal 1; acordes de la pista del canal 2)
@property (nonatomic) BOOL harmonyOn, harmonyThird, harmonySafe;
@property (nonatomic) float harmonyLevel;
- (NSString *)harmonyChordName;

- (float)channelPeakLevel:(NSInteger)ch;

// Controles Máster (Sin Reverb, Salida 1 + 2 simultánea)
- (void)setMasterFaderDB:(float)db;
- (float)masterFaderDB;

- (void)setMasterEQBand:(NSInteger)band gainDB:(float)db;
- (float)masterEQBandGainDB:(NSInteger)band;

- (float)masterPeakLevel;

// Grabación estéreo de la mezcla máster final a MP3 256 kbps.
- (BOOL)startRecording:(NSError **)error;
- (void)stopRecording;
- (BOOL)isRecording;
- (NSTimeInterval)recordingElapsedSeconds;

// Persistencia de estado
- (void)saveCurrentState;
- (void)loadSavedState;

@end
