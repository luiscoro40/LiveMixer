#import "MixerViewController.h"

@interface MixerViewController ()
@property (nonatomic, strong) LiveAudioEngine *engine;
@property (nonatomic, strong) NSTimer *meterTimer;
@property (nonatomic, strong) NSMutableArray<UIProgressView *> *meters;
@property (nonatomic, strong) NSMutableArray<UILabel *> *dbLabels;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, assign) NSInteger activeEffectChannel;
@property (nonatomic, strong) UIView *modalOverlay;
@property (nonatomic, assign) NSInteger statusTick;
@property (nonatomic, strong) UILabel *auxTitleLabel;
@property (nonatomic, strong) UILabel *auxSubtitleLabel;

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
@end

@implementation MixerViewController

static UIColor *ColorOn(void)  { return [UIColor colorWithRed:0.14 green:0.65 blue:0.30 alpha:1.0]; }
static UIColor *ColorOff(void) { return [UIColor colorWithRed:0.65 green:0.16 blue:0.16 alpha:1.0]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.12 alpha:1.0];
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
    topBar.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.07 alpha:1.0];
    [self.view addSubview:topBar];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, 380, 30)];
    self.statusLabel.font = [UIFont boldSystemFontOfSize:14];
    self.statusLabel.adjustsFontSizeToFitWidth = YES;
    self.statusLabel.minimumScaleFactor = 0.7;
    self.statusLabel.textColor = [UIColor colorWithRed:0.2 green:0.9 blue:0.4 alpha:1.0];
    self.statusLabel.text = @"Iniciando audio…";
    [topBar addSubview:self.statusLabel];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(420, 8, 344, 30)];
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textColor = [UIColor whiteColor];
    title.textAlignment = NSTextAlignmentCenter;
    title.text = @"MEZCLADOR LIVE • 3 CANALES";
    [topBar addSubview:title];
}

// Muestra la ruta real de audio y reintenta arrancar el motor si no pudo iniciar.
- (void)refreshStatus {
    BOOL ok = [self.engine startEngine];     // devuelve YES enseguida si ya estaba iniciado
    if (!ok) {
        self.statusLabel.text = @"AUDIO NO INICIADO • revisa la conexión del iS202";
        self.statusLabel.textColor = [UIColor colorWithRed:0.95 green:0.35 blue:0.30 alpha:1.0];
        return;
    }
    [self updateAuxLabels];
    self.statusLabel.text = [self.engine routeDescription];
    self.statusLabel.textColor = self.engine.isHardwareConnected
        ? [UIColor colorWithRed:0.2 green:0.9 blue:0.4 alpha:1.0]
        : [UIColor colorWithRed:0.95 green:0.75 blue:0.30 alpha:1.0];
}

// El canal 3 se rotula según lo que el hardware entrega de verdad.
- (void)updateAuxLabels {
    BOOL independent = self.engine.auxIsIndependent;
    self.auxTitleLabel.text = independent ? @"RCA / AUX" : @"SUMA 1 + 2 (MONO)";
    self.auxSubtitleLabel.text = independent ? @"ENTRADA PROPIA (3-4)" : @"L+R DE LAS ENTRADAS 1 Y 2";
}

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
            ? [UIColor colorWithRed:0.15 green:0.13 blue:0.13 alpha:1.0]
            : [UIColor colorWithRed:0.13 green:0.14 blue:0.17 alpha:1.0];
        col.layer.cornerRadius = 10.0;
        col.layer.borderWidth = 1.0;
        col.layer.borderColor = [UIColor colorWithWhite:0.25 alpha:1.0].CGColor;
        [self.view addSubview:col];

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
            btnOn.layer.cornerRadius = 8.0;
            BOOL isOn = [self.engine isChannelEnabled:i];
            btnOn.backgroundColor = isOn ? [UIColor colorWithRed:0.14 green:0.65 blue:0.30 alpha:1.0]
                                         : [UIColor colorWithRed:0.65 green:0.16 blue:0.16 alpha:1.0];
            [btnOn setTitle:(isOn ? @"ENCENDIDO" : @"APAGADO") forState:UIControlStateNormal];
            btnOn.titleLabel.font = [UIFont boldSystemFontOfSize:15];
            [btnOn addTarget:self action:@selector(toggleChannel:) forControlEvents:UIControlEventTouchUpInside];
            [col addSubview:btnOn];

            UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"SAL 1", @"SAL 2", @"1+2"]];
            seg.frame = CGRectMake(16, 124, colW - 32, 38);
            seg.tag = 200 + i;
            seg.selectedSegmentIndex = [self.engine channelRoute:i];
            seg.tintColor = [UIColor colorWithRed:0.25 green:0.65 blue:0.95 alpha:1.0];
            [seg addTarget:self action:@selector(changeRoute:) forControlEvents:UIControlEventValueChanged];
            [col addSubview:seg];
        } else {
            UIButton *btnMasterEQ = [UIButton buttonWithType:UIButtonTypeCustom];
            btnMasterEQ.frame = CGRectMake(16, 66, colW - 32, 46);
            btnMasterEQ.layer.cornerRadius = 8.0;
            btnMasterEQ.backgroundColor = [UIColor colorWithRed:0.80 green:0.45 blue:0.12 alpha:1.0];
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
            lblDual.layer.cornerRadius = 6.0;
            [col addSubview:lblDual];
        }

        UISlider *fader = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 380, 44)];
        fader.minimumValue = -60.0f;
        fader.maximumValue = 6.0f;
        fader.value = isMaster ? [self.engine masterFaderDB] : [self.engine channelFaderDB:i];
        fader.tag = 300 + i;
        fader.transform = CGAffineTransformMakeRotation(-M_PI_2);
        fader.center = CGPointMake(colW * 0.42, 375);
        fader.minimumTrackTintColor = isMaster
            ? [UIColor colorWithRed:0.95 green:0.55 blue:0.15 alpha:1.0]
            : [UIColor colorWithRed:0.20 green:0.75 blue:0.95 alpha:1.0];
        [fader addTarget:self action:@selector(faderChanged:) forControlEvents:UIControlEventValueChanged];
        [col addSubview:fader];

        UIProgressView *meter = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        meter.frame = CGRectMake(0, 0, 360, 14);
        meter.transform = CGAffineTransformMakeRotation(-M_PI_2);
        meter.center = CGPointMake(colW * 0.72, 375);
        meter.progressTintColor = [UIColor colorWithRed:0.18 green:0.88 blue:0.42 alpha:1.0];
        meter.trackTintColor = [UIColor colorWithWhite:0.2 alpha:1.0];
        [col addSubview:meter];
        [self.meters addObject:meter];

        UILabel *lblDB = [[UILabel alloc] initWithFrame:CGRectMake(16, 580, colW - 32, 24)];
        float initDB = isMaster ? [self.engine masterFaderDB] : [self.engine channelFaderDB:i];
        lblDB.text = [NSString stringWithFormat:@"%.1f dB", initDB];
        lblDB.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightBold];
        lblDB.textColor = [UIColor whiteColor];
        lblDB.textAlignment = NSTextAlignmentCenter;
        [col addSubview:lblDB];
        [self.dbLabels addObject:lblDB];

        if (!isMaster) {
            UIButton *btnFX = [UIButton buttonWithType:UIButtonTypeCustom];
            btnFX.frame = CGRectMake(16, 616, colW - 32, 64);
            btnFX.tag = 400 + i;
            btnFX.layer.cornerRadius = 8.0;
            btnFX.backgroundColor = [UIColor colorWithRed:0.22 green:0.32 blue:0.48 alpha:1.0];
            [btnFX setTitle:@"EFECTOS\n(EQ 10B • REVERB)" forState:UIControlStateNormal];
            btnFX.titleLabel.numberOfLines = 2;
            btnFX.titleLabel.textAlignment = NSTextAlignmentCenter;
            btnFX.titleLabel.font = [UIFont boldSystemFontOfSize:13];
            [btnFX addTarget:self action:@selector(openChannelEffects:) forControlEvents:UIControlEventTouchUpInside];
            [col addSubview:btnFX];
        } else {
            UILabel *lblNoRev = [[UILabel alloc] initWithFrame:CGRectMake(16, 616, colW - 32, 64)];
            lblNoRev.text = @"MÁSTER GENERAL\nSIN REVERB";
            lblNoRev.numberOfLines = 2;
            lblNoRev.font = [UIFont boldSystemFontOfSize:13];
            lblNoRev.textColor = [UIColor lightGrayColor];
            lblNoRev.textAlignment = NSTextAlignmentCenter;
            [col addSubview:lblNoRev];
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

    // Cada ~1 s se actualiza el estado de la conexión de audio.
    if (++self.statusTick >= 20) {
        self.statusTick = 0;
        [self refreshStatus];
    }
}

#pragma mark - Panel de efectos por canal

- (UIButton *)makeButton:(NSString *)title frame:(CGRect)frame color:(UIColor *)color size:(CGFloat)size action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = frame;
    b.backgroundColor = color;
    b.layer.cornerRadius = 8.0;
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
    panel.backgroundColor = [UIColor colorWithRed:0.12 green:0.13 blue:0.16 alpha:1.0];
    panel.layer.cornerRadius = 12.0;
    panel.layer.borderWidth = 1.5;
    panel.layer.borderColor = [UIColor colorWithWhite:0.35 alpha:1.0].CGColor;
    [self.modalOverlay addSubview:panel];

    UILabel *hdr = [self makeLabelAt:CGRectMake(20, 12, 700, 34)
                                text:[NSString stringWithFormat:@"CANAL %ld — EQ 10 BANDAS Y REVERB", (long)(ch + 1)]
                                size:18];
    [panel addSubview:hdr];

    // ---------- EQ ----------
    self.eqToggleButton = [self makeButton:@"EQ" frame:CGRectMake(24, 52, 220, 34)
                                     color:ColorOn() size:14 action:@selector(toggleEQ)];
    [panel addSubview:self.eqToggleButton];

    [self.eqSliders removeAllObjects];
    NSArray *freqs = @[@"31.5", @"63", @"125", @"250", @"500", @"1k", @"2k", @"4k", @"8k", @"16k"];
    for (int b = 0; b < 10; b++) {
        CGFloat bx = 24 + b * 48;
        UISlider *s = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 340, 32)];
        s.minimumValue = -12.0f;
        s.maximumValue = 12.0f;
        s.value = [self.engine channel:ch eqBandGainDB:b];
        s.tag = 500 + b;
        s.transform = CGAffineTransformMakeRotation(-M_PI_2);
        s.center = CGPointMake(bx + 18, 260);
        [s addTarget:self action:@selector(eqBandChanged:) forControlEvents:UIControlEventValueChanged];
        [panel addSubview:s];
        [self.eqSliders addObject:s];

        UILabel *fl = [[UILabel alloc] initWithFrame:CGRectMake(bx - 4, 445, 44, 20)];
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
                                  frame:CGRectMake(24 + i * 97, 478, 93, 40)
                                  color:[UIColor colorWithRed:0.22 green:0.26 blue:0.34 alpha:1.0]
                                   size:12
                                 action:@selector(eqPresetTapped:)];
        pb.tag = 800 + (NSInteger)i;
        [panel addSubview:pb];
        [self.eqPresetButtons addObject:pb];
    }
    self.lblEQPreset = [self makeLabelAt:CGRectMake(24, 526, 480, 22) text:@"" size:13];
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
    self.sliderMix.minimumValue = 0.0f; self.sliderMix.maximumValue = 1.0f;
    [self.sliderMix addTarget:self action:@selector(reverbMixChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:self.sliderMix];

    self.lblPres = [self makeLabelAt:CGRectMake(530, 244, 400, 22) text:@"" size:14];
    [panel addSubview:self.lblPres];
    self.sliderPres = [[UISlider alloc] initWithFrame:CGRectMake(530, 268, 400, 34)];
    self.sliderPres.minimumValue = -6.0f; self.sliderPres.maximumValue = 12.0f;
    [self.sliderPres addTarget:self action:@selector(reverbPresenceChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:self.sliderPres];

    self.lblDec = [self makeLabelAt:CGRectMake(530, 314, 400, 22) text:@"" size:14];
    [panel addSubview:self.lblDec];
    self.sliderDec = [[UISlider alloc] initWithFrame:CGRectMake(530, 338, 400, 34)];
    self.sliderDec.minimumValue = 0.3f; self.sliderDec.maximumValue = 5.0f;
    [self.sliderDec addTarget:self action:@selector(reverbDecayChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:self.sliderDec];

    // Presets guardados por el usuario
    [panel addSubview:[self makeButton:@"GUARDAR / RENOMBRAR" frame:CGRectMake(530, 410, 192, 46)
                                 color:[UIColor colorWithRed:0.16 green:0.58 blue:0.32 alpha:1.0]
                                  size:13 action:@selector(saveAndNamePreset)]];
    [panel addSubview:[self makeButton:@"CARGAR PRESET" frame:CGRectMake(738, 410, 192, 46)
                                 color:[UIColor colorWithRed:0.25 green:0.45 blue:0.75 alpha:1.0]
                                  size:13 action:@selector(loadNamedPreset)]];

    [panel addSubview:[self makeButton:@"VOLVER AL MIXER" frame:CGRectMake(720, 625, 210, 52)
                                 color:[UIColor colorWithRed:0.75 green:0.22 blue:0.22 alpha:1.0]
                                  size:15 action:@selector(closeModal)]];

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
        // Gran Hall y Concert traen sus propios valores: se aplican y se muestran.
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

#pragma mark - Presets guardados (incluyen interruptores, EQ y reverb)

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
        NSDictionary *preset = @{
            @"eq": eqArr,
            @"eqOn": @([eng isChannelEQEnabled:ch]),
            @"revOn": @([eng isChannelReverbEnabled:ch]),
            @"style": @([eng channelReverbStyle:ch]),
            @"mix": @([eng channelReverbMix:ch]),
            @"presence": @([eng channelReverbPresenceDB:ch]),
            @"decay": @([eng channelReverbDecaySec:ch])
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
            [strongSelf syncEffectsUI];
            [strongSelf scheduleSave];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(770, 444, 192, 46);
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - EQ Máster

- (void)openMasterEQ {
    [self closeModal];
    self.modalOverlay = [[UIView alloc] initWithFrame:self.view.bounds];
    self.modalOverlay.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.78];
    [self.view addSubview:self.modalOverlay];

    UIView *panel = [[UIView alloc] initWithFrame:CGRectMake(180, 120, 664, 520)];
    panel.backgroundColor = [UIColor colorWithRed:0.15 green:0.13 blue:0.13 alpha:1.0];
    panel.layer.cornerRadius = 12.0;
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
    btnClose.layer.cornerRadius = 8.0;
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
}

@end
