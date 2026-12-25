#import "MixerViewController.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - Tema visual (colores, perillas y medidores)

static UIColor *LMColor(CGFloat r, CGFloat g, CGFloat b) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1.0];
}

// Paleta de los canales: la misma del icono de la app.
static UIColor *LMAccent(NSInteger i) {
    switch (i) {
        case 0: return LMColor(51, 224, 255);
        case 1: return LMColor(255, 84, 168);
        case 2: return LMColor(255, 200, 61);
        default: return LMColor(168, 140, 255);
    }
}

// Pista redondeada (se estira, por eso tiene "capas" a los lados).
static UIImage *LMTrackImage(UIColor *color, CGFloat h) {
    CGFloat w = h * 2.0 + 2.0;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w, h), NO, 0.0);
    [color setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, w, h) cornerRadius:h / 2.0] fill];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [img resizableImageWithCapInsets:UIEdgeInsetsMake(0, h, 0, h) resizingMode:UIImageResizingModeStretch];
}

// Perilla circular blanca con sombra, para los sliders horizontales y los de EQ.
static UIImage *LMKnobCircle(void) {
    CGFloat d = 26.0, pad = 6.0;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(d + pad * 2, d + pad * 2), NO, 0.0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextSetShadowWithColor(c, CGSizeMake(0, 2), 4.0, [UIColor colorWithWhite:0.0 alpha:0.5].CGColor);
    [[UIColor whiteColor] setFill];
    CGContextFillEllipseInRect(c, CGRectMake(pad, pad, d, d));
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

// Tapa de fader como la del icono: blanca con degradado y una línea del color del canal.
// (El slider está girado 90°: el ancho de esta imagen es el alto en pantalla.)
static UIImage *LMFaderThumb(UIColor *accent) {
    CGFloat w = 30.0, h = 56.0, pad = 8.0;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(w + pad * 2, h + pad * 2), NO, 0.0);
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGRect r = CGRectMake(pad, pad, w, h);
    CGContextSaveGState(c);
    CGContextSetShadowWithColor(c, CGSizeMake(0, 3), 6.0, [UIColor colorWithWhite:0.0 alpha:0.55].CGColor);
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:9.0] fill];
    CGContextRestoreGState(c);

    CGContextSaveGState(c);
    [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:9.0] addClip];
    CGFloat comps[8] = {0.78, 0.81, 0.89, 1.0, 1.0, 1.0, 1.0, 1.0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGGradientRef grad = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
    CGContextDrawLinearGradient(c, grad, CGPointMake(r.origin.x, r.origin.y),
                                CGPointMake(r.origin.x + r.size.width, r.origin.y), 0);
    CGGradientRelease(grad);
    CGColorSpaceRelease(cs);
    CGContextRestoreGState(c);

    [accent setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(pad + w / 2.0 - 2.0, pad + 8.0, 4.0, h - 16.0) cornerRadius:2.0] fill];
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

static void LMStyleFader(UISlider *s, UIColor *accent) {
    UIImage *thumb = LMFaderThumb(accent);
    [s setThumbImage:thumb forState:UIControlStateNormal];
    [s setThumbImage:thumb forState:UIControlStateHighlighted];
    [s setMinimumTrackImage:LMTrackImage(accent, 8.0) forState:UIControlStateNormal];
    [s setMaximumTrackImage:LMTrackImage([UIColor colorWithWhite:1.0 alpha:0.14], 8.0) forState:UIControlStateNormal];
}

static void LMStyleSlider(UISlider *s, UIColor *accent) {
    UIImage *thumb = LMKnobCircle();
    [s setThumbImage:thumb forState:UIControlStateNormal];
    [s setThumbImage:thumb forState:UIControlStateHighlighted];
    [s setMinimumTrackImage:LMTrackImage(accent, 6.0) forState:UIControlStateNormal];
    [s setMaximumTrackImage:LMTrackImage([UIColor colorWithWhite:1.0 alpha:0.16], 6.0) forState:UIControlStateNormal];
}

static void LMShadow(CALayer *layer, CGFloat radius, CGFloat opacity, CGFloat offsetY) {
    layer.shadowColor = [UIColor blackColor].CGColor;
    layer.shadowOpacity = (float)opacity;
    layer.shadowRadius = radius;
    layer.shadowOffset = CGSizeMake(0, offsetY);
}

// Medidor de nivel de segmentos (verde, amarillo y rojo) con marca de pico que cae despacio.
@interface LMLevelMeter : UIView
@property (nonatomic, assign) float progress;
@end

@implementation LMLevelMeter {
    int _lit;
    int _peak;
    CFTimeInterval _peakTime;
}

static const int kMeterSegments = 30;

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)setProgress:(float)p {
    if (p < 0.0f) p = 0.0f;
    if (p > 1.0f) p = 1.0f;
    _progress = p;
    int lit = (int)lroundf(p * kMeterSegments);
    CFTimeInterval now = CACurrentMediaTime();
    int oldPeak = _peak;
    if (lit >= _peak) {
        _peak = lit;
        _peakTime = now;
    } else if (now - _peakTime > 0.9) {
        _peak = MAX(lit, _peak - 1);          // la marca de pico cae de a poco
        _peakTime = now - 0.78;
    }
    if (lit != _lit || _peak != oldPeak) {
        _lit = lit;
        [self setNeedsDisplay];
    }
}

- (void)drawRect:(CGRect)rect {
    CGFloat gap = 2.0;
    CGFloat segH = (self.bounds.size.height - gap * (kMeterSegments - 1)) / kMeterSegments;
    UIColor *green = LMColor(46, 224, 110), *yellow = LMColor(255, 210, 64), *red = LMColor(255, 82, 82);
    UIColor *off = [UIColor colorWithWhite:1.0 alpha:0.07];
    for (int i = 0; i < kMeterSegments; i++) {
        CGFloat y = self.bounds.size.height - (i + 1) * segH - i * gap;
        CGRect r = CGRectMake(0, y, self.bounds.size.width, segH);
        UIColor *c = (i < kMeterSegments * 0.70) ? green : ((i < kMeterSegments * 0.88) ? yellow : red);
        BOOL on = (i < _lit) || (_peak > 0 && i == _peak - 1);
        [(on ? c : off) setFill];
        [[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:MIN(3.0, segH / 2.0)] fill];
    }
}

@end


@interface MixerViewController ()
@property (nonatomic, strong) LiveAudioEngine *engine;
@property (nonatomic, strong) NSTimer *meterTimer;
@property (nonatomic, strong) NSMutableArray<LMLevelMeter *> *meters;
@property (nonatomic, strong) NSMutableArray<UILabel *> *dbLabels;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIView *statusPill;
@property (nonatomic, assign) NSInteger activeEffectChannel;
@property (nonatomic, strong) UIView *modalOverlay;
@property (nonatomic, assign) NSInteger statusTick;
@property (nonatomic, strong) UILabel *auxTitleLabel;
@property (nonatomic, strong) UILabel *auxSubtitleLabel;
@property (nonatomic, strong) UIButton *recordButton;
@property (nonatomic, strong) UILabel *recordStatusLabel;
@property (nonatomic, assign) NSInteger lastRecordSecond;

// Panel de efectos
@property (nonatomic, strong) UIButton *eqToggleButton;
@property (nonatomic, strong) UIButton *revToggleButton;
@property (nonatomic, strong) NSMutableArray<UISlider *> *eqSliders;
@property (nonatomic, strong) NSMutableArray<UIButton *> *eqPresetButtons;
@property (nonatomic, strong) UILabel *lblEQPreset;
@property (nonatomic, strong) UISegmentedControl *revSegment;
@property (nonatomic, strong) UILabel *lblRevValues;
@property (nonatomic, strong) UILabel *lblMix;
@property (nonatomic, strong) UILabel *lblPres;
@property (nonatomic, strong) UILabel *lblDec;
@property (nonatomic, strong) UISlider *sliderMix;
@property (nonatomic, strong) UISlider *sliderPres;
@property (nonatomic, strong) UISlider *sliderDec;

// Efectos adicionales (botón "+")
@property (nonatomic, assign) NSInteger fxSelected;
@property (nonatomic, assign) NSInteger fxSlotActive;
@property (nonatomic, strong) UIButton *fxPlusButton;
@property (nonatomic, strong) UIView *fxListView;
@property (nonatomic, strong) NSMutableArray<UIButton *> *fxListButtons;
@property (nonatomic, strong) NSMutableArray<UIView *> *fxSlotViews;
@property (nonatomic, strong) NSMutableArray<UIButton *> *fxSlotTitleButtons;
@property (nonatomic, strong) NSMutableArray<UIButton *> *fxSlotOnButtons;
@property (nonatomic, strong) NSMutableArray<UIButton *> *fxSlotRemoveButtons;
@property (nonatomic, strong) NSMutableArray<NSMutableArray<UISlider *> *> *fxSlotSliders;
@property (nonatomic, strong) NSMutableArray<NSMutableArray<UILabel *> *> *fxSlotParamLabels;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *fxSlotEffectIDs;
@end

@implementation MixerViewController

static UIColor *ColorOn(void)  { return [UIColor colorWithRed:0.12 green:0.70 blue:0.42 alpha:1.0]; }
static UIColor *ColorOff(void) { return [UIColor colorWithRed:0.78 green:0.22 blue:0.28 alpha:1.0]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.10 alpha:1.0];
    // Fondo con degradado (más grande que la pantalla: sirve en cualquier orientación).
    CAGradientLayer *bg = [CAGradientLayer layer];
    bg.frame = CGRectMake(0, 0, 2048, 2048);
    bg.colors = @[(id)LMColor(30, 26, 70).CGColor, (id)LMColor(9, 12, 28).CGColor, (id)LMColor(6, 8, 18).CGColor];
    bg.locations = @[@0.0, @0.55, @1.0];
    bg.startPoint = CGPointMake(0.0, 0.0);
    bg.endPoint = CGPointMake(0.8, 1.0);
    [self.view.layer insertSublayer:bg atIndex:0];
    self.engine = [[LiveAudioEngine alloc] init];
    [self.engine startEngine];

    // En directo la pantalla no debe bloquearse sola.
    [UIApplication sharedApplication].idleTimerDisabled = YES;

    self.meters = [NSMutableArray array];
    self.dbLabels = [NSMutableArray array];
    self.eqSliders = [NSMutableArray array];
    self.eqPresetButtons = [NSMutableArray array];

    [self buildTopBar];
    [self buildMixerColumns];
    [self refreshStatus];

    self.meterTimer = [NSTimer scheduledTimerWithTimeInterval:0.05
                                                       target:self
                                                     selector:@selector(updateMeters)
                                                     userInfo:nil
                                                      repeats:YES];

    // Guarda el estado al salir de la app (el guardado normal se hace con retraso).
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(flushSave) name:UIApplicationWillResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(flushSave) name:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc addObserver:self selector:@selector(recordingDidFinish:) name:LiveRecorderDidFinishNotification object:nil];
}

- (void)dealloc {
    [self.meterTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// Guardado con retraso: antes se escribía en disco en cada movimiento del dedo sobre un fader.
- (void)scheduleSave {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushSave) object:nil];
    [self performSelector:@selector(flushSave) withObject:nil afterDelay:0.5];
}

- (void)flushSave {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushSave) object:nil];
    [self.engine saveCurrentState];
}

- (void)buildTopBar {
    UIView *topBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1024, 46)];
    topBar.backgroundColor = [UIColor colorWithRed:0.03 green:0.04 blue:0.08 alpha:0.88];
    [self.view addSubview:topBar];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 45, 1024, 1)];
    line.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    [topBar addSubview:line];

    // Estado de la conexión dentro de una "píldora" que cambia de color según el estado.
    self.statusPill = [[UIView alloc] initWithFrame:CGRectMake(10, 8, 392, 30)];
    self.statusPill.layer.cornerRadius = 15.0;
    self.statusPill.layer.borderWidth = 1.0;
    [topBar addSubview:self.statusPill];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, 364, 30)];
    self.statusLabel.font = [UIFont boldSystemFontOfSize:13];
    self.statusLabel.adjustsFontSizeToFitWidth = YES;
    self.statusLabel.minimumScaleFactor = 0.7;
    [self.statusPill addSubview:self.statusLabel];
    [self setStatusText:@"Iniciando audio…" color:LMColor(120, 190, 255)];

    UIColor *off = LMColor(60, 66, 92);
    NSArray *names = @[@"ARMONÍA", @"2ª VOZ", @"3ª VOZ", @"AUTO"];
    CGFloat xs[4] = {412, 538, 620, 702}, ws[4] = {120, 76, 76, 90};
    for (int i = 0; i < 4; i++) {
        UIButton *hb = [self makeButton:names[i] frame:CGRectMake(xs[i], 4, ws[i], 38) color:off size:14 action:@selector(harmonyTapped:)];
        hb.tag = 700 + i;
        [topBar addSubview:hb];
    }
    UISlider *lv = [[UISlider alloc] initWithFrame:CGRectMake(800, 8, 150, 30)];
    lv.value = self.engine.harmonyLevel;
    [lv addTarget:self action:@selector(harmonyLevelChanged:) forControlEvents:UIControlEventValueChanged];
    [topBar addSubview:lv];
    UILabel *ch = [self makeLabelAt:CGRectMake(958, 8, 60, 30) text:@"—" size:16];
    ch.tag = 710;
    [topBar addSubview:ch];
    [self paintHarmony];
}

- (void)setStatusText:(NSString *)text color:(UIColor *)color {
    self.statusLabel.text = text;
    self.statusLabel.textColor = color;
    self.statusPill.backgroundColor = [color colorWithAlphaComponent:0.14];
    self.statusPill.layer.borderColor = [color colorWithAlphaComponent:0.45].CGColor;
}

// Muestra la ruta real de audio y reintenta arrancar el motor si no pudo iniciar.
- (void)refreshStatus {
    BOOL ok = [self.engine startEngine];     // devuelve YES enseguida si ya estaba iniciado
    if (!ok) {
        [self setStatusText:@"AUDIO NO INICIADO • revisa la conexión del iS202" color:LMColor(255, 100, 90)];
        return;
    }
    [self updateAuxLabels];
    [self setStatusText:[self.engine routeDescription]
                  color:(self.engine.isHardwareConnected ? LMColor(60, 230, 130) : LMColor(255, 196, 70))];
}

// El canal 3 se rotula según lo que el hardware entrega de verdad. Siempre es MONO y se puede
// mandar a la salida 1, a la 2 o a las dos con el selector de ruta.
- (void)updateAuxLabels {
    NSInteger n = self.engine.inputChannelCount;
    if (n >= 4) {
        self.auxTitleLabel.text = @"RCA / AUX (MONO)";
        self.auxSubtitleLabel.text = @"ENTRADAS 3 + 4 → MONO";
    } else if (n == 3) {
        self.auxTitleLabel.text = @"RCA / AUX (MONO)";
        self.auxSubtitleLabel.text = @"ENTRADA 3";
    } else {
        self.auxTitleLabel.text = @"SUMA 1 + 2 (MONO)";
        self.auxSubtitleLabel.text = @"L+R DE LAS ENTRADAS 1 Y 2";
    }
}

- (void)paintHarmony {
    BOOL on = self.engine.harmonyOn, safe = self.engine.harmonySafe;
    [self.view viewWithTag:700].backgroundColor = on ? LMColor(30, 160, 90) : LMColor(60, 66, 92);
    [self.view viewWithTag:701].backgroundColor = on ? LMColor(45, 110, 200) : LMColor(60, 66, 92);
    [self.view viewWithTag:702].backgroundColor = self.engine.harmonyThird ? LMColor(130, 80, 200) : LMColor(60, 66, 92);
    UIButton *mode = (UIButton *)[self.view viewWithTag:703];
    [mode setTitle:(safe ? @"SEGURO" : @"AUTO") forState:UIControlStateNormal];
}

- (void)harmonyTapped:(UIButton *)b {
    if (b.tag == 700) self.engine.harmonyOn = !self.engine.harmonyOn;
    if (b.tag == 702) self.engine.harmonyThird = !self.engine.harmonyThird;
    if (b.tag == 703) self.engine.harmonySafe = !self.engine.harmonySafe;
    [self paintHarmony];
}

- (void)harmonyLevelChanged:(UISlider *)s { self.engine.harmonyLevel = s.value; }

- (void)buildMixerColumns {
    NSArray *titles = @[@"MIC / LÍNEA 1", @"MIC / LÍNEA 2", @"SUMA 1 + 2 (MONO)", @"MÁSTER"];
    NSArray *subtitles = @[@"MONO IN 1", @"MONO IN 2", @"L+R DE LAS ENTRADAS 1 Y 2", @"SALIDA 1 + 2 (SIN REVERB)"];
    CGFloat colW = 244.0;
    CGFloat spacing = 10.0;

    for (int i = 0; i < 4; i++) {
        BOOL isMaster = (i == 3);
        CGFloat x = 10.0 + i * (colW + spacing);
        UIView *col = [[UIView alloc] initWithFrame:CGRectMake(x, 56, colW, 702)];
        col.backgroundColor = isMaster
            ? [UIColor colorWithRed:0.14 green:0.12 blue:0.20 alpha:0.96]
            : [UIColor colorWithRed:0.10 green:0.12 blue:0.18 alpha:0.96];
        col.layer.cornerRadius = 18.0;
        col.layer.borderWidth = 1.0;
        col.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.08].CGColor;
        LMShadow(col.layer, 14.0, 0.45, 6.0);
        [self.view addSubview:col];

        // Franja de color del canal en la parte de arriba (mismos colores que el icono).
        UIView *accentBar = [[UIView alloc] initWithFrame:CGRectMake(colW / 2.0 - 30.0, 0, 60, 5)];
        accentBar.backgroundColor = LMAccent(i);
        accentBar.layer.cornerRadius = 2.5;
        [col addSubview:accentBar];

        UILabel *lblTitle = [[UILabel alloc] initWithFrame:CGRectMake(8, 12, colW - 16, 24)];
        lblTitle.text = titles[i];
        lblTitle.font = [UIFont boldSystemFontOfSize:16];
        lblTitle.textColor = [UIColor whiteColor];
        lblTitle.textAlignment = NSTextAlignmentCenter;
        [col addSubview:lblTitle];
        if (i == 2) self.auxTitleLabel = lblTitle;

        UILabel *lblSub = [[UILabel alloc] initWithFrame:CGRectMake(8, 36, colW - 16, 18)];
        lblSub.text = subtitles[i];
        lblSub.adjustsFontSizeToFitWidth = YES;
        lblSub.minimumScaleFactor = 0.7;
        if (i == 2) self.auxSubtitleLabel = lblSub;
        lblSub.font = [UIFont systemFontOfSize:12];
        lblSub.textColor = [UIColor lightGrayColor];
        lblSub.textAlignment = NSTextAlignmentCenter;
        [col addSubview:lblSub];

        if (!isMaster) {
            UIButton *btnOn = [UIButton buttonWithType:UIButtonTypeCustom];
            btnOn.frame = CGRectMake(16, 66, colW - 32, 46);
            btnOn.tag = 100 + i;
            [self styleButton:btnOn];
            BOOL isOn = [self.engine isChannelEnabled:i];
            btnOn.backgroundColor = isOn ? ColorOn() : ColorOff();
            [btnOn setTitle:(isOn ? @"ENCENDIDO" : @"APAGADO") forState:UIControlStateNormal];
            btnOn.titleLabel.font = [UIFont boldSystemFontOfSize:15];
            [btnOn addTarget:self action:@selector(toggleChannel:) forControlEvents:UIControlEventTouchUpInside];
            [col addSubview:btnOn];

            UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"SAL 1", @"SAL 2", @"1+2"]];
            seg.frame = CGRectMake(16, 124, colW - 32, 38);
            seg.tag = 200 + i;
            seg.selectedSegmentIndex = [self.engine channelRoute:i];
            seg.tintColor = LMAccent(i);
            [seg addTarget:self action:@selector(changeRoute:) forControlEvents:UIControlEventValueChanged];
            [col addSubview:seg];
        } else {
            UIButton *btnMasterEQ = [UIButton buttonWithType:UIButtonTypeCustom];
            btnMasterEQ.frame = CGRectMake(16, 66, colW - 32, 46);
            [self styleButton:btnMasterEQ];
            btnMasterEQ.backgroundColor = [UIColor colorWithRed:0.86 green:0.48 blue:0.14 alpha:1.0];
            [btnMasterEQ setTitle:@"EQ MÁSTER" forState:UIControlStateNormal];
            btnMasterEQ.titleLabel.font = [UIFont boldSystemFontOfSize:15];
            [btnMasterEQ addTarget:self action:@selector(openMasterEQ) forControlEvents:UIControlEventTouchUpInside];
            [col addSubview:btnMasterEQ];

            UILabel *lblDual = [[UILabel alloc] initWithFrame:CGRectMake(16, 124, colW - 32, 38)];
            lblDual.text = @"SALIDA 1 + 2 SIMULTÁNEA";
            lblDual.font = [UIFont boldSystemFontOfSize:12];
            lblDual.textColor = [UIColor colorWithRed:0.95 green:0.75 blue:0.30 alpha:1.0];
            lblDual.textAlignment = NSTextAlignmentCenter;
            lblDual.layer.borderWidth = 1.0;
            lblDual.layer.borderColor = [UIColor colorWithRed:0.95 green:0.75 blue:0.30 alpha:0.5].CGColor;
            lblDual.layer.cornerRadius = 10.0;
            [col addSubview:lblDual];

            // La grabación se controla desde el botón único del pie del máster.
            self.recordStatusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
        }

        UISlider *fader = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 380, 60)];
        fader.minimumValue = -60.0f;
        fader.maximumValue = 6.0f;
        fader.value = isMaster ? [self.engine masterFaderDB] : [self.engine channelFaderDB:i];
        fader.tag = 300 + i;
        fader.transform = CGAffineTransformMakeRotation(-M_PI_2);
        fader.center = CGPointMake(colW * 0.42, 375);
        LMStyleFader(fader, LMAccent(i));
        [fader addTarget:self action:@selector(faderChanged:) forControlEvents:UIControlEventValueChanged];
        [col addSubview:fader];

        LMLevelMeter *meter = [[LMLevelMeter alloc] initWithFrame:CGRectMake(colW * 0.72 - 8.0, 375.0 - 180.0, 16.0, 360.0)];
        [col addSubview:meter];
        [self.meters addObject:meter];

        UILabel *lblDB = [[UILabel alloc] initWithFrame:CGRectMake(16, 580, colW - 32, 24)];
        float initDB = isMaster ? [self.engine masterFaderDB] : [self.engine channelFaderDB:i];
        lblDB.text = [NSString stringWithFormat:@"%.1f dB", initDB];
        lblDB.font = [UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightBold];
        lblDB.textColor = [UIColor whiteColor];
        lblDB.textAlignment = NSTextAlignmentCenter;
        [col addSubview:lblDB];
        [self.dbLabels addObject:lblDB];

        if (!isMaster) {
            UIButton *btnFX = [UIButton buttonWithType:UIButtonTypeCustom];
            btnFX.frame = CGRectMake(16, 616, colW - 32, 64);
            btnFX.tag = 400 + i;
            [self styleButton:btnFX];
            btnFX.backgroundColor = [UIColor colorWithRed:0.20 green:0.30 blue:0.50 alpha:1.0];
            [btnFX setTitle:@"EFECTOS\n(EQ 10B • REVERB)" forState:UIControlStateNormal];
            btnFX.titleLabel.numberOfLines = 2;
            btnFX.titleLabel.textAlignment = NSTextAlignmentCenter;
            btnFX.titleLabel.font = [UIFont boldSystemFontOfSize:13];
            [btnFX addTarget:self action:@selector(openChannelEffects:) forControlEvents:UIControlEventTouchUpInside];
            [col addSubview:btnFX];
        } else {
            self.recordButton = [UIButton buttonWithType:UIButtonTypeCustom];
            self.recordButton.frame = CGRectMake(16, 616, colW - 32, 64);
            [self styleButton:self.recordButton];
            self.recordButton.backgroundColor = [UIColor colorWithRed:0.20 green:0.30 blue:0.50 alpha:1.0];
            [self.recordButton setTitle:@"GRABACIÓN" forState:UIControlStateNormal];
            self.recordButton.titleLabel.font = [UIFont boldSystemFontOfSize:14];
            self.recordButton.titleLabel.numberOfLines = 2;
            self.recordButton.titleLabel.textAlignment = NSTextAlignmentCenter;
            [self.recordButton addTarget:self action:@selector(openRecordingMenu) forControlEvents:UIControlEventTouchUpInside];
            [col addSubview:self.recordButton];
        }
    }
}

- (void)toggleChannel:(UIButton *)sender {
    NSInteger ch = sender.tag - 100;
    BOOL next = ![self.engine isChannelEnabled:ch];
    [self.engine setChannel:ch enabled:next];
    sender.backgroundColor = next ? ColorOn() : ColorOff();
    [sender setTitle:(next ? @"ENCENDIDO" : @"APAGADO") forState:UIControlStateNormal];
    [self scheduleSave];
}

- (void)changeRoute:(UISegmentedControl *)sender {
    NSInteger ch = sender.tag - 200;
    [self.engine setChannel:ch route:(OutputRoute)sender.selectedSegmentIndex];
    [self scheduleSave];
}

- (void)faderChanged:(UISlider *)sender {
    NSInteger idx = sender.tag - 300;
    if (idx == 3) {
        [self.engine setMasterFaderDB:sender.value];
    } else {
        [self.engine setChannel:idx faderDB:sender.value];
    }
    self.dbLabels[idx].text = (sender.value <= -59.5f)
        ? @"-inf dB"
        : [NSString stringWithFormat:@"%.1f dB", sender.value];
    [self scheduleSave];
}

- (void)updateMeters {
    for (int i = 0; i < 3; i++) {
        self.meters[i].progress = MIN(1.0f, [self.engine channelPeakLevel:i] * 1.4f);
    }
    self.meters[3].progress = MIN(1.0f, [self.engine masterPeakLevel] * 1.4f);
    [self updateRecordButton];
    ((UILabel *)[self.view viewWithTag:710]).text = self.engine.harmonySafe ? @"" : [self.engine harmonyChordName];

    // Cada ~1 s se actualiza el estado de la conexión de audio.
    if (++self.statusTick >= 20) {
        self.statusTick = 0;
        [self refreshStatus];
    }
}



- (void)showRecordingAlertWithTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"ACEPTAR"
                                              style:UIAlertActionStyleDefault
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Grabación MP3 máster

- (void)openRecordingMenu {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"GRABACIÓN" message:@"Elige una opción." preferredStyle:UIAlertControllerStyleActionSheet];
    NSString *recordTitle = [self.engine isRecording] ? @"DETENER GRABACIÓN" : @"INICIAR GRABACIÓN";
    [menu addAction:[UIAlertAction actionWithTitle:recordTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self toggleRecording];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"MIS GRABACIONES" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        Class recordingsClass = NSClassFromString(@"LMRecordingsViewController");
        UIViewController *list = recordingsClass ? [[recordingsClass alloc] init] : nil;
        if (!list) {
            [self showRecordingAlertWithTitle:@"No disponible" message:@"No se pudo abrir la biblioteca de grabaciones."];
            return;
        }
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:list];
        nav.modalPresentationStyle = UIModalPresentationFullScreen;
        [self presentViewController:nav animated:YES completion:nil];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"CANCELAR" style:UIAlertActionStyleCancel handler:nil]];
    menu.popoverPresentationController.sourceView = self.recordButton;
    menu.popoverPresentationController.sourceRect = self.recordButton.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}

- (NSString *)formatDuration:(NSInteger)secs {
    if (secs < 0) secs = 0;
    if (secs >= 3600) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(secs / 3600), (long)((secs % 3600) / 60), (long)(secs % 60)];
    }
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(secs / 60), (long)(secs % 60)];
}

// Muestra el tiempo grabado en el propio botón (se actualiza una vez por segundo).
- (void)updateRecordButton {
    if (!self.engine.isRecording) return;
    NSInteger secs = (NSInteger)[self.engine recordingElapsedSeconds];
    if (secs == self.lastRecordSecond) return;
    self.lastRecordSecond = secs;
    [self.recordButton setTitle:[NSString stringWithFormat:@"● GRABANDO\n%@", [self formatDuration:secs]]
                       forState:UIControlStateNormal];
}

- (void)toggleRecording {
    if (self.engine.isRecording) {
        // El MP3 se codifica mientras se graba: al detener solo se vacían los últimos segundos.
        [self.engine stopRecording];
        self.recordButton.enabled = NO;
        self.recordButton.backgroundColor = [UIColor darkGrayColor];
        [self.recordButton setTitle:@"GUARDANDO…" forState:UIControlStateNormal];
        return;
    }
    NSError *error = nil;
    if (![self.engine startRecording:&error]) {
        [self showRecordingAlertWithTitle:@"No se pudo grabar"
                                  message:(error.localizedDescription ?: @"Comprueba el espacio disponible.")];
        return;
    }
    self.lastRecordSecond = -1;
    self.recordButton.backgroundColor = [UIColor colorWithRed:0.92 green:0.08 blue:0.10 alpha:1.0];
    [self updateRecordButton];
}

- (void)recordingDidFinish:(NSNotification *)note {
    self.recordButton.enabled = YES;
    self.recordButton.backgroundColor = [UIColor colorWithRed:0.22 green:0.32 blue:0.48 alpha:1.0];
    [self.recordButton setTitle:@"GRABACIÓN" forState:UIControlStateNormal];
    NSString *path = note.userInfo[@"path"];
    if (path.length) {
        NSInteger secs = (NSInteger)lround([note.userInfo[@"duration"] doubleValue]);
        double mb = [note.userInfo[@"bytes"] doubleValue] / (1024.0 * 1024.0);
        NSString *warning = note.userInfo[@"warning"];
        NSString *message = [NSString stringWithFormat:@"%@\nDuración %@  •  %.1f MB\nCarpeta: Grabaciones LiveMixer",
                             path.lastPathComponent, [self formatDuration:secs], mb];
        if (warning.length) message = [message stringByAppendingFormat:@"\n\n⚠︎ %@", warning];
        [self showRecordingAlertWithTitle:(warning.length ? @"Grabación guardada (con aviso)" : @"Grabación lista")
                                  message:message];
    } else {
        [self showRecordingAlertWithTitle:@"Grabación"
                                  message:(note.userInfo[@"error"] ?: @"No se pudo crear el MP3.")];
    }
}

#pragma mark - Panel de efectos por canal

// Botones redondeados con sombra y un pequeño efecto de "hundirse" al tocarlos.
- (void)styleButton:(UIButton *)b {
    b.layer.cornerRadius = 12.0;
    LMShadow(b.layer, 5.0, 0.35, 3.0);
    [b addTarget:self action:@selector(lmPressDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [b addTarget:self action:@selector(lmPressUp:)
forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
}

- (void)lmPressDown:(UIButton *)b {
    [UIView animateWithDuration:0.08 animations:^{ b.transform = CGAffineTransformMakeScale(0.96, 0.96); }];
}

- (void)lmPressUp:(UIButton *)b {
    [UIView animateWithDuration:0.12 animations:^{ b.transform = CGAffineTransformIdentity; }];
}

- (UIButton *)makeButton:(NSString *)title frame:(CGRect)frame color:(UIColor *)color size:(CGFloat)size action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.backgroundColor = color;
    [self styleButton:b];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:size];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.7;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UILabel *)makeLabelAt:(CGRect)frame text:(NSString *)text size:(CGFloat)size {
    UILabel *l = [[UILabel alloc] initWithFrame:frame];
    l.text = text;
    l.font = [UIFont boldSystemFontOfSize:size];
    l.textColor = [UIColor whiteColor];
    return l;
}

- (void)openChannelEffects:(UIButton *)sender {
    self.activeEffectChannel = sender.tag - 400;
    NSInteger ch = self.activeEffectChannel;
    [self closeModal];

    self.modalOverlay = [[UIView alloc] initWithFrame:self.view.bounds];
    self.modalOverlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.78];
    [self.view addSubview:self.modalOverlay];

    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(32, 34, 960, 700)];
    panel.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.15 alpha:1.0];
    panel.layer.cornerRadius = 20.0;
    panel.layer.borderWidth = 1.5;
    panel.layer.borderColor = [LMAccent(ch) colorWithAlphaComponent:0.65].CGColor;    // el borde lleva el color del canal
    LMShadow(panel.layer, 24.0, 0.6, 10.0);
    [self.modalOverlay addSubview:panel];

    UILabel *hdr = [self makeLabelAt:CGRectMake(20, 12, 500, 34)
                                text:[NSString stringWithFormat:@"CANAL %ld — EQ 10 BANDAS Y REVERB", (long)(ch + 1)]
                                size:17];
    [panel addSubview:hdr];
    [panel addSubview:[self makeButton:@"GUARDAR PRESET" frame:CGRectMake(530, 12, 125, 34)
                                 color:[UIColor colorWithRed:0.16 green:0.58 blue:0.32 alpha:1.0]
                                  size:10 action:@selector(saveAndNamePreset)]];
    [panel addSubview:[self makeButton:@"CARGAR PRESET" frame:CGRectMake(660, 12, 125, 34)
                                 color:[UIColor colorWithRed:0.25 green:0.45 blue:0.75 alpha:1.0]
                                  size:10 action:@selector(loadNamedPreset)]];
    [panel addSubview:[self makeButton:@"VOLVER" frame:CGRectMake(790, 12, 140, 34)
                                 color:[UIColor colorWithRed:0.75 green:0.22 blue:0.22 alpha:1.0]
                                  size:12 action:@selector(closeModal)]];

    // ---------- EQ ----------
    self.eqToggleButton = [self makeButton:@"EQ" frame:CGRectMake(24, 52, 220, 34)
                                     color:ColorOn() size:14 action:@selector(toggleEQ)];
    [panel addSubview:self.eqToggleButton];

    [self.eqSliders removeAllObjects];
    NSArray *freqs = @[@"31.5", @"63", @"125", @"250", @"500", @"1k", @"2k", @"4k", @"8k", @"16k"];
    for (int b = 0; b < 10; b++) {
        CGFloat bx = 24 + b * 48;
        UISlider *s = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 200, 32)];
        LMStyleSlider(s, LMAccent(ch));
        s.minimumValue = -12.0f;
        s.maximumValue = 12.0f;
        s.value = [self.engine channel:ch eqBandGainDB:b];
        s.tag = 500 + b;
        s.transform = CGAffineTransformMakeRotation(-M_PI_2);
        s.center = CGPointMake(bx + 18, 190);
        [s addTarget:self action:@selector(eqBandChanged:) forControlEvents:UIControlEventValueChanged];
        [panel addSubview:s];
        [self.eqSliders addObject:s];

        UILabel *fl = [[UILabel alloc] initWithFrame:CGRectMake(bx - 4, 292, 44, 20)];
        fl.text = freqs[b];
        fl.font = [UIFont boldSystemFontOfSize:11];
        fl.textColor = [UIColor lightGrayColor];
        fl.textAlignment = NSTextAlignmentCenter;
        [panel addSubview:fl];
    }

    // Presets de ecualización
    [self.eqPresetButtons removeAllObjects];
    NSArray *presetNames = [LiveAudioEngine eqPresetNames];
    for (NSUInteger i = 0; i < presetNames.count; i++) {
        UIButton *pb = [self makeButton:presetNames[i]
                                  frame:CGRectMake(24 + i * 97, 318, 93, 36)
                                  color:[UIColor colorWithRed:0.22 green:0.26 blue:0.34 alpha:1.0]
                                   size:12
                                 action:@selector(eqPresetTapped:)];
        pb.tag = 800 + (NSInteger)i;
        [panel addSubview:pb];
        [self.eqPresetButtons addObject:pb];
    }
    self.lblEQPreset = [self makeLabelAt:CGRectMake(24, 358, 480, 22) text:@"" size:13];
    self.lblEQPreset.textColor = [UIColor colorWithRed:0.95 green:0.75 blue:0.30 alpha:1.0];
    [panel addSubview:self.lblEQPreset];

    // ---------- Reverb ----------
    self.revToggleButton = [self makeButton:@"REVERB" frame:CGRectMake(530, 52, 400, 34)
                                      color:ColorOn() size:14 action:@selector(toggleReverb)];
    [panel addSubview:self.revToggleButton];

    self.revSegment = [[UISegmentedControl alloc] initWithItems:[LiveAudioEngine reverbStyleNames]];
    self.revSegment.frame = CGRectMake(530, 96, 400, 40);
    [self.revSegment setTitleTextAttributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:11]}
                                   forState:UIControlStateNormal];
    [self.revSegment addTarget:self action:@selector(reverbTypeChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:self.revSegment];

    self.lblRevValues = [self makeLabelAt:CGRectMake(530, 142, 400, 22) text:@"" size:12];
    self.lblRevValues.adjustsFontSizeToFitWidth = YES;
    self.lblRevValues.minimumScaleFactor = 0.7;
    [panel addSubview:self.lblRevValues];

    self.lblMix = [self makeLabelAt:CGRectMake(530, 174, 400, 22) text:@"" size:14];
    [panel addSubview:self.lblMix];
    self.sliderMix = [[UISlider alloc] initWithFrame:CGRectMake(530, 198, 400, 34)];
    LMStyleSlider(self.sliderMix, LMAccent(ch));
    self.sliderMix.minimumValue = 0.0f; self.sliderMix.maximumValue = 1.0f;
    [self.sliderMix addTarget:self action:@selector(reverbMixChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:self.sliderMix];

    self.lblPres = [self makeLabelAt:CGRectMake(530, 244, 400, 22) text:@"" size:14];
    [panel addSubview:self.lblPres];
    self.sliderPres = [[UISlider alloc] initWithFrame:CGRectMake(530, 268, 400, 34)];
    LMStyleSlider(self.sliderPres, LMAccent(ch));
    self.sliderPres.minimumValue = -6.0f; self.sliderPres.maximumValue = 12.0f;
    [self.sliderPres addTarget:self action:@selector(reverbPresenceChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:self.sliderPres];

    self.lblDec = [self makeLabelAt:CGRectMake(530, 314, 400, 22) text:@"" size:14];
    [panel addSubview:self.lblDec];
    self.sliderDec = [[UISlider alloc] initWithFrame:CGRectMake(530, 338, 400, 34)];
    LMStyleSlider(self.sliderDec, LMAccent(ch));
    self.sliderDec.minimumValue = 0.3f; self.sliderDec.maximumValue = 5.0f;
    [self.sliderDec addTarget:self action:@selector(reverbDecayChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:self.sliderDec];

    [self buildFXSectionInPanel:panel];
    [self syncEffectsUI];
}

// Lleva TODA la interfaz del panel al estado actual del motor (incluye los sliders).
- (void)syncEffectsUI {
    NSInteger ch = self.activeEffectChannel;
    for (NSUInteger b = 0; b < self.eqSliders.count; b++) {
        self.eqSliders[b].value = [self.engine channel:ch eqBandGainDB:(NSInteger)b];
    }
    self.revSegment.selectedSegmentIndex = [self.engine channelReverbStyle:ch];
    self.sliderMix.value  = [self.engine channelReverbMix:ch];
    self.sliderPres.value = [self.engine channelReverbPresenceDB:ch];
    self.sliderDec.value  = [self.engine channelReverbDecaySec:ch];
    [self updateToggleButtons];
    [self updateEQPresetHighlight];
    [self updateReverbLabels];
    [self refreshFXUI];
}

- (void)updateToggleButtons {
    NSInteger ch = self.activeEffectChannel;
    BOOL eqOn  = [self.engine isChannelEQEnabled:ch];
    BOOL revOn = [self.engine isChannelReverbEnabled:ch];
    self.eqToggleButton.backgroundColor = eqOn ? ColorOn() : ColorOff();
    [self.eqToggleButton setTitle:(eqOn ? @"EQ: ENCENDIDO" : @"EQ: APAGADO") forState:UIControlStateNormal];
    self.revToggleButton.backgroundColor = revOn ? ColorOn() : ColorOff();
    [self.revToggleButton setTitle:(revOn ? @"REVERB: ENCENDIDO" : @"REVERB: APAGADO") forState:UIControlStateNormal];
    for (UISlider *s in self.eqSliders) s.alpha = eqOn ? 1.0 : 0.45;
    self.revSegment.alpha = revOn ? 1.0 : 0.55;
    self.sliderMix.alpha = self.sliderPres.alpha = self.sliderDec.alpha = revOn ? 1.0 : 0.45;
}

- (void)updateEQPresetHighlight {
    NSInteger ch = self.activeEffectChannel;
    NSInteger match = [self.engine matchingEQPresetForChannel:ch];
    for (UIButton *pb in self.eqPresetButtons) {
        BOOL sel = ((pb.tag - 800) == match);
        pb.backgroundColor = sel ? [UIColor colorWithRed:0.80 green:0.45 blue:0.12 alpha:1.0]
                                 : [UIColor colorWithRed:0.22 green:0.26 blue:0.34 alpha:1.0];
    }
    NSArray *names = [LiveAudioEngine eqPresetNames];
    self.lblEQPreset.text = (match >= 0)
        ? [NSString stringWithFormat:@"Preset de EQ: %@", names[match]]
        : @"Preset de EQ: Personalizado";
}

// Muestra los valores del reverb actual (para Gran Hall y Concert son los valores definidos).
- (void)updateReverbLabels {
    NSInteger ch = self.activeEffectChannel;
    ReverbStyle style = [self.engine channelReverbStyle:ch];
    float mix  = [self.engine channelReverbMix:ch];
    float pres = [self.engine channelReverbPresenceDB:ch];
    float dec  = [self.engine channelReverbDecaySec:ch];

    self.lblMix.text  = [NSString stringWithFormat:@"Mezcla Reverb (Intensidad): %d%%", (int)lroundf(mix * 100.0f)];
    self.lblPres.text = [NSString stringWithFormat:@"Presencia del Efecto: %+.1f dB", pres];
    self.lblDec.text  = [NSString stringWithFormat:@"Duración / Cola: %.1f s", dec];

    NSString *name = [[LiveAudioEngine reverbStyleNames][style] uppercaseString];
    self.lblRevValues.text = [NSString stringWithFormat:@"%@  •  Cola %.1f s  •  Mezcla %d%%  •  Presencia %+.1f dB",
                              name, dec, (int)lroundf(mix * 100.0f), pres];
    self.lblRevValues.textColor = [LiveAudioEngine reverbStyleHasDefinedValues:style]
        ? [UIColor colorWithRed:0.95 green:0.75 blue:0.30 alpha:1.0]
        : [UIColor lightGrayColor];
}

- (void)toggleEQ {
    NSInteger ch = self.activeEffectChannel;
    [self.engine setChannel:ch eqEnabled:![self.engine isChannelEQEnabled:ch]];
    [self updateToggleButtons];
    [self scheduleSave];
}

- (void)toggleReverb {
    NSInteger ch = self.activeEffectChannel;
    [self.engine setChannel:ch reverbEnabled:![self.engine isChannelReverbEnabled:ch]];
    [self updateToggleButtons];
    [self scheduleSave];
}

- (void)eqPresetTapped:(UIButton *)sender {
    [self.engine setChannel:self.activeEffectChannel applyEQPreset:(sender.tag - 800)];
    [self syncEffectsUI];
    [self scheduleSave];
}

- (void)eqBandChanged:(UISlider *)s {
    [self.engine setChannel:self.activeEffectChannel eqBand:(s.tag - 500) gainDB:s.value];
    [self updateEQPresetHighlight];
    [self scheduleSave];
}

- (void)reverbTypeChanged:(UISegmentedControl *)s {
    ReverbStyle style = (ReverbStyle)s.selectedSegmentIndex;
    if ([LiveAudioEngine reverbStyleHasDefinedValues:style]) {
        // Cada estilo (Room, Hall, Plate, Vocal, Gran Hall, Concert) trae sus valores: se aplican y se muestran.
        [self.engine setChannel:self.activeEffectChannel selectReverbStyleApplyingValues:style];
    } else {
        [self.engine setChannel:self.activeEffectChannel reverbStyle:style];
    }
    [self syncEffectsUI];
    [self scheduleSave];
}

- (void)reverbMixChanged:(UISlider *)s {
    [self.engine setChannel:self.activeEffectChannel reverbMix:s.value];
    [self updateReverbLabels];
    [self scheduleSave];
}

- (void)reverbPresenceChanged:(UISlider *)s {
    [self.engine setChannel:self.activeEffectChannel reverbPresenceDB:s.value];
    [self updateReverbLabels];
    [self scheduleSave];
}

- (void)reverbDecayChanged:(UISlider *)s {
    [self.engine setChannel:self.activeEffectChannel reverbDecaySec:s.value];
    [self updateReverbLabels];
    [self scheduleSave];
}

#pragma mark - Efectos adicionales (botón +)

- (NSString *)fxValueText:(float)value info:(NSDictionary *)pi {
    float range = [pi[@"max"] floatValue] - [pi[@"min"] floatValue];
    NSString *unit = pi[@"unit"];
    if (range > 50.0f) return [NSString stringWithFormat:@"%.0f %@", value, unit];
    return [NSString stringWithFormat:@"%.1f %@", value, unit];
}

- (void)saveFXSlotAssignments {
    if (self.fxSlotEffectIDs.count != 4) return;
    NSString *key = [NSString stringWithFormat:@"fx_slots_ch_%ld", (long)self.activeEffectChannel];
    [[NSUserDefaults standardUserDefaults] setObject:self.fxSlotEffectIDs forKey:key];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)buildFXSectionInPanel:(UIView *)panel {
    NSInteger count = (NSInteger)[LiveAudioEngine effectNames].count;

    UILabel *title = [self makeLabelAt:CGRectMake(24, 388, 500, 26)
                                  text:@"4 EFECTOS SIMULTÁNEOS — PANEL 2 × 2" size:14];
    title.textColor = [UIColor colorWithRed:0.95 green:0.75 blue:0.30 alpha:1.0];
    [panel addSubview:title];

    self.fxPlusButton = [self makeButton:@"+ AGREGAR"
                                   frame:CGRectMake(790, 384, 140, 34)
                                   color:[UIColor colorWithRed:0.16 green:0.58 blue:0.32 alpha:1.0]
                                    size:14 action:@selector(toggleFXList)];
    [panel addSubview:self.fxPlusButton];

    self.fxSlotViews = [NSMutableArray array];
    self.fxSlotTitleButtons = [NSMutableArray array];
    self.fxSlotOnButtons = [NSMutableArray array];
    self.fxSlotRemoveButtons = [NSMutableArray array];
    self.fxSlotSliders = [NSMutableArray array];
    self.fxSlotParamLabels = [NSMutableArray array];

    NSString *key = [NSString stringWithFormat:@"fx_slots_ch_%ld", (long)self.activeEffectChannel];
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    self.fxSlotEffectIDs = [NSMutableArray arrayWithCapacity:4];
    for (NSInteger slot = 0; slot < 4; slot++) {
        NSInteger fx = (saved.count > slot) ? [saved[slot] integerValue] : -1;
        if (fx < 0 || fx >= count || ![self.engine isChannel:self.activeEffectChannel effectAdded:fx]) fx = -1;
        [self.fxSlotEffectIDs addObject:@(fx)];
    }

    // Cuatro módulos compactos: todos permanecen visibles y se ajustan de forma independiente.
    for (NSInteger slot = 0; slot < 4; slot++) {
        CGFloat x = 24 + (slot % 2) * 456;
        CGFloat y = 422 + (slot / 2) * 134;
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(x, y, 444, 128)];
        card.backgroundColor = [UIColor colorWithRed:0.16 green:0.17 blue:0.21 alpha:1.0];
        card.layer.cornerRadius = 14.0;
        card.layer.borderWidth = 1.0;
        card.layer.borderColor = [UIColor colorWithWhite:0.34 alpha:1.0].CGColor;
        [panel addSubview:card];
        [self.fxSlotViews addObject:card];

        UIButton *choose = [self makeButton:@"＋ ELEGIR EFECTO"
                                       frame:CGRectMake(8, 5, 198, 28)
                                       color:[UIColor colorWithRed:0.22 green:0.32 blue:0.48 alpha:1.0]
                                        size:12 action:@selector(fxSlotSelectTapped:)];
        choose.tag = 2200 + slot;
        [card addSubview:choose];
        [self.fxSlotTitleButtons addObject:choose];

        UIButton *on = [self makeButton:@"ENCENDIDO"
                                  frame:CGRectMake(212, 5, 104, 28)
                                  color:ColorOn() size:11 action:@selector(fxSlotToggleOn:)];
        on.tag = 2000 + slot;
        [card addSubview:on];
        [self.fxSlotOnButtons addObject:on];

        UIButton *remove = [self makeButton:@"QUITAR"
                                      frame:CGRectMake(322, 5, 112, 28)
                                      color:[UIColor colorWithRed:0.45 green:0.18 blue:0.18 alpha:1.0]
                                       size:11 action:@selector(fxSlotRemove:)];
        remove.tag = 2100 + slot;
        [card addSubview:remove];
        [self.fxSlotRemoveButtons addObject:remove];

        NSMutableArray *sliders = [NSMutableArray array];
        NSMutableArray *labels = [NSMutableArray array];
        for (NSInteger k = 0; k < 5; k++) {
            NSInteger col = k % 3;
            NSInteger row = k / 3;
            CGFloat px = 8 + col * 145;
            CGFloat py = 38 + row * 42;
            UILabel *label = [self makeLabelAt:CGRectMake(px, py, 136, 14) text:@"" size:10];
            label.adjustsFontSizeToFitWidth = YES;
            label.minimumScaleFactor = 0.65;
            [card addSubview:label];
            [labels addObject:label];

            UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(px, py + 13, 136, 22)];
            LMStyleSlider(slider, LMAccent(self.activeEffectChannel));
            slider.tag = 3000 + slot * 10 + k;
            [slider addTarget:self action:@selector(fxSlotParamChanged:) forControlEvents:UIControlEventValueChanged];
            [card addSubview:slider];
            [sliders addObject:slider];
        }
        [self.fxSlotSliders addObject:sliders];
        [self.fxSlotParamLabels addObject:labels];
    }

    // Selector flotante: permite escoger cualquiera de los efectos disponibles.
    self.fxListView = [[UIView alloc] initWithFrame:CGRectMake(530, 422, 400, MIN(count * 42 + 8, 260))];
    self.fxListView.backgroundColor = [UIColor colorWithRed:0.10 green:0.11 blue:0.14 alpha:1.0];
    self.fxListView.layer.cornerRadius = 14.0;
    self.fxListView.layer.borderWidth = 1.5;
    self.fxListView.layer.borderColor = [UIColor colorWithRed:0.16 green:0.58 blue:0.32 alpha:1.0].CGColor;
    self.fxListView.hidden = YES;
    [panel addSubview:self.fxListView];
    self.fxListButtons = [NSMutableArray array];
    for (NSInteger i = 0; i < count; i++) {
        UIButton *b = [self makeButton:@""
                                 frame:CGRectMake(6, 4 + i * 42, 388, 38)
                                 color:[UIColor colorWithRed:0.22 green:0.26 blue:0.34 alpha:1.0]
                                  size:13 action:@selector(fxListItemTapped:)];
        b.tag = 1100 + i;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 8);
        [self.fxListView addSubview:b];
        [self.fxListButtons addObject:b];
    }
    [self refreshFXUI];
}

// Mantiene de acuerdo la pantalla y el motor de audio:
//  - un módulo que apunta a un efecto que ya no está agregado se vacía;
//  - un efecto agregado (por ejemplo al cargar un preset) que no tiene módulo ocupa el primer espacio libre;
//  - si no cabe (más de 4), se quita, para que nunca suene algo que no se ve en pantalla.
- (void)reconcileFXSlots {
    if (self.fxSlotEffectIDs.count != 4) return;
    NSInteger ch = self.activeEffectChannel;
    NSInteger count = (NSInteger)[LiveAudioEngine effectNames].count;
    BOOL changed = NO;
    NSMutableSet *seen = [NSMutableSet set];
    for (NSInteger slot = 0; slot < 4; slot++) {
        NSInteger fx = [self.fxSlotEffectIDs[slot] integerValue];
        BOOL valid = (fx >= 0 && fx < count && [self.engine isChannel:ch effectAdded:fx] && ![seen containsObject:@(fx)]);
        if (valid) { [seen addObject:@(fx)]; continue; }
        if (fx != -1) { self.fxSlotEffectIDs[slot] = @(-1); changed = YES; }
    }
    for (NSInteger fx = 0; fx < count; fx++) {
        if (![self.engine isChannel:ch effectAdded:fx] || [seen containsObject:@(fx)]) continue;
        NSInteger free = -1;
        for (NSInteger slot = 0; slot < 4; slot++) {
            if ([self.fxSlotEffectIDs[slot] integerValue] < 0) { free = slot; break; }
        }
        if (free >= 0) {
            self.fxSlotEffectIDs[free] = @(fx);
            [seen addObject:@(fx)];
            changed = YES;
        } else {
            [self.engine setChannel:ch effect:fx added:NO];    // sin espacio en pantalla: no puede quedar sonando
        }
    }
    if (changed) [self saveFXSlotAssignments];
}

- (void)refreshFXUI {
    if (!self.fxSlotViews) return;
    [self reconcileFXSlots];
    NSInteger ch = self.activeEffectChannel;
    NSArray *names = [LiveAudioEngine effectNames];
    NSArray *descs = [LiveAudioEngine effectDescriptions];

    for (NSInteger slot = 0; slot < 4; slot++) {
        NSInteger fx = [self.fxSlotEffectIDs[slot] integerValue];
        BOOL has = (fx >= 0 && fx < (NSInteger)names.count && [self.engine isChannel:ch effectAdded:fx]);
        UIButton *choose = self.fxSlotTitleButtons[slot];
        UIButton *on = self.fxSlotOnButtons[slot];
        UIButton *remove = self.fxSlotRemoveButtons[slot];

        if (!has) {
            [choose setTitle:@"＋ ELEGIR EFECTO" forState:UIControlStateNormal];
            choose.backgroundColor = [UIColor colorWithRed:0.22 green:0.32 blue:0.48 alpha:1.0];
            on.hidden = YES;
            remove.hidden = YES;
        } else {
            [choose setTitle:[names[fx] uppercaseString] forState:UIControlStateNormal];
            choose.backgroundColor = [UIColor colorWithRed:0.22 green:0.32 blue:0.48 alpha:1.0];
            on.hidden = NO;
            remove.hidden = NO;
            BOOL enabled = [self.engine isChannel:ch effectEnabled:fx];
            on.backgroundColor = enabled ? ColorOn() : ColorOff();
            [on setTitle:(enabled ? @"ENCENDIDO" : @"APAGADO") forState:UIControlStateNormal];
        }

        NSArray *info = has ? [LiveAudioEngine effectParameterInfo:fx] : @[];
        NSMutableArray *sliders = self.fxSlotSliders[slot];
        NSMutableArray *labels = self.fxSlotParamLabels[slot];
        for (NSInteger k = 0; k < (NSInteger)sliders.count; k++) {
            UISlider *s = sliders[k];
            UILabel *l = labels[k];
            BOOL show = has && k < (NSInteger)info.count;
            s.hidden = !show;
            l.hidden = !show;
            if (!show) continue;
            NSDictionary *pi = info[k];
            s.minimumValue = [pi[@"min"] floatValue];
            s.maximumValue = [pi[@"max"] floatValue];
            s.value = [self.engine channel:ch effect:fx parameter:k];
            s.alpha = [self.engine isChannel:ch effectEnabled:fx] ? 1.0 : 0.5;
            l.text = [NSString stringWithFormat:@"%@: %@", pi[@"name"], [self fxValueText:s.value info:pi]];
        }
    }

    // Los efectos ya agregados siguen disponibles para asignarlos a cualquier espacio libre.
    for (NSInteger i = 0; i < (NSInteger)self.fxListButtons.count; i++) {
        UIButton *b = self.fxListButtons[i];
        BOOL added = [self.engine isChannel:ch effectAdded:i];
        BOOL usedElsewhere = NO;
        for (NSInteger slot = 0; slot < 4; slot++) {
            if (slot != self.fxSlotActive && [self.fxSlotEffectIDs[slot] integerValue] == i) usedElsewhere = YES;
        }
        NSString *mark = added ? @"✓ " : @"＋ ";
        [b setTitle:[NSString stringWithFormat:@"%@%@ — %@", mark, names[i], descs[i]] forState:UIControlStateNormal];
        b.enabled = !usedElsewhere;
        b.alpha = usedElsewhere ? 0.45 : 1.0;
    }
}

- (void)toggleFXList {
    if (self.fxListView.hidden) {
        if (self.fxSlotActive < 0 || self.fxSlotActive > 3) {
            self.fxSlotActive = 0;
            for (NSInteger i = 0; i < 4; i++) {
                if ([self.fxSlotEffectIDs[i] integerValue] < 0) { self.fxSlotActive = i; break; }
            }
        }
        [self refreshFXUI];
        self.fxListView.hidden = NO;
        [self.fxPlusButton setTitle:@"CERRAR LISTA" forState:UIControlStateNormal];
    } else {
        self.fxListView.hidden = YES;
        [self.fxPlusButton setTitle:@"+ AGREGAR" forState:UIControlStateNormal];
    }
}

- (void)fxSlotSelectTapped:(UIButton *)sender {
    self.fxSlotActive = sender.tag - 2200;
    if (self.fxListView.hidden) {
        [self refreshFXUI];
        self.fxListView.hidden = NO;
        [self.fxPlusButton setTitle:@"CERRAR LISTA" forState:UIControlStateNormal];
    } else {
        self.fxListView.hidden = YES;
        [self.fxPlusButton setTitle:@"+ AGREGAR" forState:UIControlStateNormal];
    }
}

- (void)fxListItemTapped:(UIButton *)sender {
    NSInteger fx = sender.tag - 1100;
    NSInteger slot = self.fxSlotActive;
    if (slot < 0 || slot > 3) slot = 0;
    for (NSInteger i = 0; i < 4; i++) {
        if (i != slot && [self.fxSlotEffectIDs[i] integerValue] == fx) return;
    }
    NSInteger ch = self.activeEffectChannel;
    // Si el módulo ya tenía otro efecto, ese se quita del audio: antes seguía sonando sin verse.
    NSInteger previous = [self.fxSlotEffectIDs[slot] integerValue];
    if (previous >= 0 && previous != fx) [self.engine setChannel:ch effect:previous added:NO];
    [self.engine setChannel:ch effect:fx added:YES];
    [self.engine setChannel:ch effect:fx enabled:YES];
    self.fxSlotEffectIDs[slot] = @(fx);
    self.fxListView.hidden = YES;
    [self.fxPlusButton setTitle:@"+ AGREGAR" forState:UIControlStateNormal];
    [self saveFXSlotAssignments];
    [self refreshFXUI];
    [self scheduleSave];
}

- (void)fxSlotToggleOn:(UIButton *)sender {
    NSInteger slot = sender.tag - 2000;
    NSInteger fx = [self.fxSlotEffectIDs[slot] integerValue];
    if (fx < 0) return;
    NSInteger ch = self.activeEffectChannel;
    [self.engine setChannel:ch effect:fx enabled:![self.engine isChannel:ch effectEnabled:fx]];
    [self refreshFXUI];
    [self scheduleSave];
}

- (void)fxSlotRemove:(UIButton *)sender {
    NSInteger slot = sender.tag - 2100;
    NSInteger fx = [self.fxSlotEffectIDs[slot] integerValue];
    // Quitar el módulo también quita el efecto del audio (antes solo se borraba de la pantalla
    // y el efecto seguía sonando sin poder apagarlo).
    if (fx >= 0) [self.engine setChannel:self.activeEffectChannel effect:fx added:NO];
    self.fxSlotEffectIDs[slot] = @(-1);
    [self saveFXSlotAssignments];
    [self refreshFXUI];
    [self scheduleSave];
}

- (void)fxSlotParamChanged:(UISlider *)sender {
    NSInteger code = sender.tag - 3000;
    NSInteger slot = code / 10;
    NSInteger parameter = code % 10;
    if (slot < 0 || slot > 3) return;
    NSInteger fx = [self.fxSlotEffectIDs[slot] integerValue];
    if (fx < 0) return;
    NSInteger ch = self.activeEffectChannel;
    [self.engine setChannel:ch effect:fx parameter:parameter value:sender.value];
    NSArray *info = [LiveAudioEngine effectParameterInfo:fx];
    if (parameter < (NSInteger)info.count) {
        NSDictionary *pi = info[parameter];
        self.fxSlotParamLabels[slot][parameter].text =
            [NSString stringWithFormat:@"%@: %@", pi[@"name"], [self fxValueText:sender.value info:pi]];
    }
    [self scheduleSave];
}

#pragma mark - Presets guardados (incluyen interruptores, EQ, reverb y efectos)

- (void)saveAndNamePreset {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Guardar Preset de Efecto"
                                                                message:@"Escribe el nombre (ej. Live, Custom 1, Voz):"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = @"Live";
    }];
    __weak MixerViewController *weakSelf = self;
    __weak UIAlertController *weakAC = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Guardar" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        MixerViewController *strongSelf = weakSelf;
        UIAlertController *strongAC = weakAC;
        if (!strongSelf) return;
        NSString *name = strongAC.textFields.firstObject.text;
        if (name.length == 0) name = @"Custom 1";
        NSInteger ch = strongSelf.activeEffectChannel;
        LiveAudioEngine *eng = strongSelf.engine;
        NSMutableArray *eqArr = [NSMutableArray array];
        for (int b = 0; b < 10; b++) {
            [eqArr addObject:@([eng channel:ch eqBandGainDB:b])];
        }
        NSMutableArray *fxArr = [NSMutableArray array];
        for (NSInteger f = 0; f < 6; f++) {
            NSMutableArray *ps = [NSMutableArray array];
            NSInteger np = (NSInteger)[LiveAudioEngine effectParameterInfo:f].count;
            for (NSInteger k = 0; k < np; k++) {
                [ps addObject:@([eng channel:ch effect:f parameter:k])];
            }
            [fxArr addObject:@{@"added": @([eng isChannel:ch effectAdded:f]),
                               @"on": @([eng isChannel:ch effectEnabled:f]),
                               @"p": ps}];
        }
        NSDictionary *preset = @{
            @"eq": eqArr,
            @"eqOn": @([eng isChannelEQEnabled:ch]),
            @"revOn": @([eng isChannelReverbEnabled:ch]),
            @"style": @([eng channelReverbStyle:ch]),
            @"mix": @([eng channelReverbMix:ch]),
            @"presence": @([eng channelReverbPresenceDB:ch]),
            @"decay": @([eng channelReverbDecaySec:ch]),
            @"fx": fxArr
        };
        NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
        NSMutableDictionary *all = [[ud dictionaryForKey:@"custom_fx_presets"] mutableCopy] ?: [NSMutableDictionary dictionary];
        all[name] = preset;
        [ud setObject:all forKey:@"custom_fx_presets"];
        [ud synchronize];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)loadNamedPreset {
    NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:@"custom_fx_presets"];
    if (all.count == 0) {
        UIAlertController *empty = [UIAlertController alertControllerWithTitle:@"Sin presets"
                                                                       message:@"Todavía no hay presets guardados. Usa GUARDAR / RENOMBRAR para crear uno."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [empty addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:empty animated:YES completion:nil];
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Seleccionar Preset"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    __weak MixerViewController *weakSelf = self;
    NSArray *names = [all.allKeys sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
    for (NSString *name in names) {
        [sheet addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            MixerViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSDictionary *p = all[name];
            NSInteger ch = strongSelf.activeEffectChannel;
            LiveAudioEngine *eng = strongSelf.engine;
            NSArray *eqArr = p[@"eq"];
            for (int b = 0; b < 10 && b < (int)eqArr.count; b++) {
                [eng setChannel:ch eqBand:b gainDB:[eqArr[b] floatValue]];
            }
            // Los presets viejos no traen interruptores: en ese caso quedan encendidos.
            [eng setChannel:ch eqEnabled:(p[@"eqOn"] ? [p[@"eqOn"] boolValue] : YES)];
            [eng setChannel:ch reverbEnabled:(p[@"revOn"] ? [p[@"revOn"] boolValue] : YES)];
            NSInteger style = [p[@"style"] integerValue];
            if (style < ReverbStyleRoom || style > ReverbStyleConcert) style = ReverbStyleVocal;
            [eng setChannel:ch reverbStyle:(ReverbStyle)style];   // sin sobrescribir los valores guardados
            [eng setChannel:ch reverbMix:[p[@"mix"] floatValue]];
            [eng setChannel:ch reverbPresenceDB:[p[@"presence"] floatValue]];
            [eng setChannel:ch reverbDecaySec:[p[@"decay"] floatValue]];
            // Los presets viejos no traen efectos adicionales: en ese caso se dejan como están.
            NSArray *fxArr = p[@"fx"];
            if ([fxArr isKindOfClass:[NSArray class]] && fxArr.count == 6) {
                for (NSInteger f = 0; f < 6; f++) {
                    NSDictionary *d = fxArr[f];
                    NSArray *ps = d[@"p"];
                    for (NSUInteger k = 0; k < ps.count; k++) {
                        [eng setChannel:ch effect:f parameter:(NSInteger)k value:[ps[k] floatValue]];
                    }
                    BOOL added = [d[@"added"] boolValue];
                    [eng setChannel:ch effect:f added:added];
                    [eng setChannel:ch effect:f enabled:(added && [d[@"on"] boolValue])];
                }
            }
            [strongSelf syncEffectsUI];
            [strongSelf scheduleSave];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(304, 600, 232, 44);
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - EQ Máster

- (void)openMasterEQ {
    [self closeModal];
    self.modalOverlay = [[UIView alloc] initWithFrame:self.view.bounds];
    self.modalOverlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.78];
    [self.view addSubview:self.modalOverlay];

    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(180, 120, 664, 520)];
    panel.backgroundColor = [UIColor colorWithRed:0.12 green:0.10 blue:0.17 alpha:1.0];
    panel.layer.cornerRadius = 20.0;
    panel.layer.borderWidth = 1.5;
    panel.layer.borderColor = [LMAccent(3) colorWithAlphaComponent:0.65].CGColor;
    LMShadow(panel.layer, 24.0, 0.6, 10.0);
    [self.modalOverlay addSubview:panel];

    UILabel *hdr = [[UILabel alloc] initWithFrame:CGRectMake(20, 16, 624, 34)];
    hdr.text = @"EQ MÁSTER GENERAL (SALIDA 1 + 2 SIMULTÁNEA)";
    hdr.font = [UIFont boldSystemFontOfSize:18];
    hdr.textColor = [UIColor whiteColor];
    hdr.textAlignment = NSTextAlignmentCenter;
    [panel addSubview:hdr];

    NSArray *names = @[@"GRAVES (80 Hz)", @"MEDIOS (1 kHz)", @"AGUDOS (10 kHz)"];
    for (int b = 0; b < 3; b++) {
        CGFloat cx = 130 + b * 200;
        UISlider *s = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 280, 40)];
        LMStyleSlider(s, LMAccent(3));
        s.minimumValue = -12.0f; s.maximumValue = 12.0f;
        s.value = [self.engine masterEQBandGainDB:b];
        s.tag = 600 + b;
        s.transform = CGAffineTransformMakeRotation(-M_PI_2);
        s.center = CGPointMake(cx, 230);
        [s addTarget:self action:@selector(masterEQChanged:) forControlEvents:UIControlEventValueChanged];
        [panel addSubview:s];

        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(cx - 80, 390, 160, 26)];
        lbl.text = names[b];
        lbl.font = [UIFont boldSystemFontOfSize:14];
        lbl.textColor = [UIColor whiteColor];
        lbl.textAlignment = NSTextAlignmentCenter;
        [panel addSubview:lbl];
    }

    UIButton *btnClose = [UIButton buttonWithType:UIButtonTypeCustom];
    btnClose.frame = CGRectMake(222, 445, 220, 50);
    btnClose.backgroundColor = [UIColor colorWithRed:0.75 green:0.22 blue:0.22 alpha:1.0];
    [self styleButton:btnClose];
    [btnClose setTitle:@"VOLVER AL MIXER" forState:UIControlStateNormal];
    btnClose.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    [btnClose addTarget:self action:@selector(closeModal) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:btnClose];
}

- (void)masterEQChanged:(UISlider *)s {
    [self.engine setMasterEQBand:(s.tag - 600) gainDB:s.value];
    [self scheduleSave];
}

- (void)closeModal {
    [self.modalOverlay removeFromSuperview];
    self.modalOverlay = nil;
    self.fxListView = nil;
    self.fxSlotViews = nil;
}

@end
