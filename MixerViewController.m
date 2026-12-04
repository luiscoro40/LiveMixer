#import "MixerViewController.h"

@interface MixerViewController ()
@property (nonatomic, strong) LiveAudioEngine *engine;
@property (nonatomic, strong) NSTimer *meterTimer;
@property (nonatomic, strong) NSMutableArray<UIProgressView *> *meters;
@property (nonatomic, strong) NSMutableArray<UILabel *> *dbLabels;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UILabel *rawStatusLabel;
@property (nonatomic, assign) NSInteger activeEffectChannel;
@property (nonatomic, strong) UIView *modalOverlay;
@end

@implementation MixerViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.12 alpha:1.0];
    self.engine = [[LiveAudioEngine alloc] init];
    [self.engine startEngine];

    self.meters = [NSMutableArray array];
    self.dbLabels = [NSMutableArray array];

    [self buildTopBar];
    [self buildMixerColumns];

    self.meterTimer = [NSTimer scheduledTimerWithTimeInterval:0.05
                                                       target:self
                                                     selector:@selector(updateMeters)
                                                     userInfo:nil
                                                      repeats:YES];
}

- (void)buildTopBar {
    UIView *topBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1024, 46)];
    topBar.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.07 alpha:1.0];
    [self.view addSubview:topBar];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, 320, 30)];
    self.statusLabel.font = [UIFont boldSystemFontOfSize:14];
    self.statusLabel.textColor = [UIColor colorWithRed:0.2 green:0.9 blue:0.4 alpha:1.0];
    self.statusLabel.text = [NSString stringWithFormat:@"ENTRADAS: MAX %ld / SESIÓN %ld / REMOTEIO %ld",
                             (long)self.engine.maximumInputChannelCount,
                             (long)self.engine.sessionInputChannelCount,
                             (long)self.engine.inputChannelCount];
    self.statusLabel.font = [UIFont boldSystemFontOfSize:12];
    self.statusLabel.frame = CGRectMake(12, 7, 390, 30);
    [topBar addSubview:self.statusLabel];

    self.rawStatusLabel = [[UILabel alloc] initWithFrame:CGRectMake(690, 7, 325, 30)];
    self.rawStatusLabel.font = [UIFont monospacedDigitSystemFontOfSize:10 weight:UIFontWeightMedium];
    self.rawStatusLabel.textColor = [UIColor colorWithRed:0.25 green:0.9 blue:0.6 alpha:1.0];
    self.rawStatusLabel.textAlignment = NSTextAlignmentRight;
    self.rawStatusLabel.text = @"RAW 1:0 2:0 3:0 4:0";
    [topBar addSubview:self.rawStatusLabel];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(340, 8, 344, 30)];
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textColor = [UIColor whiteColor];
    title.textAlignment = NSTextAlignmentCenter;
    title.text = @"MEZCLADOR LIVE • 3 CANALES";
    [topBar addSubview:title];
}

- (void)buildMixerColumns {
    BOOL hasFourDiscreteInputs = (self.engine.inputChannelCount >= 4);
    NSArray *titles = hasFourDiscreteInputs
        ? @[@"MIC / LINE 1", @"AUDIO IN / LINE 2", @"RCA IN", @"MÁSTER"]
        : @[@"MIC", @"AUDIO IN", @"RCA IN", @"MÁSTER"];
    // Con 4 canales, los dos últimos son RCA L/R. Con captura estéreo,
    // el tercer strip es una suma y no una entrada RCA aislada.
    NSArray *subtitles = hasFourDiscreteInputs
        ? @[@"CAPTURA 1", @"CAPTURA 2", @"RCA L+R • CAPTURA 3+4", @"SALIDA 1 + 2 (SIN REVERB)"]
        : @[@"ENTRADA 1", @"ENTRADA 2", @"RCA: CAPTURA NO AISLADA", @"SALIDA 1 + 2 (SIN REVERB)"];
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

        UILabel *lblSub = [[UILabel alloc] initWithFrame:CGRectMake(8, 36, colW - 16, 18)];
        lblSub.text = subtitles[i];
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

            if (i == 2) {
                UILabel *rcaLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 168, colW - 24, 18)];
                rcaLabel.text = (self.engine.inputChannelCount >= 4)
                    ? @"FUENTE RCA → MONO"
                    : @"RCA L/R (SEGÚN CANALES DISPONIBLES)";
                rcaLabel.font = [UIFont boldSystemFontOfSize:11];
                rcaLabel.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
                rcaLabel.textAlignment = NSTextAlignmentCenter;
                [col addSubview:rcaLabel];

                UISegmentedControl *rcaSeg = [[UISegmentedControl alloc] initWithItems:@[@"L", @"R", @"L+R"]];
                rcaSeg.frame = CGRectMake(16, 188, colW - 32, 34);
                rcaSeg.tag = 500;
                rcaSeg.selectedSegmentIndex = [self.engine rcaInputSelection];
                rcaSeg.tintColor = [UIColor colorWithRed:0.85 green:0.55 blue:0.20 alpha:1.0];
                [rcaSeg addTarget:self action:@selector(changeRCAInput:) forControlEvents:UIControlEventValueChanged];
                [col addSubview:rcaSeg];
            }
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
    sender.backgroundColor = next ? [UIColor colorWithRed:0.14 green:0.65 blue:0.30 alpha:1.0]
                                  : [UIColor colorWithRed:0.65 green:0.16 blue:0.16 alpha:1.0];
    [sender setTitle:(next ? @"ENCENDIDO" : @"APAGADO") forState:UIControlStateNormal];
    [self.engine saveCurrentState];
}

- (void)changeRoute:(UISegmentedControl *)sender {
    NSInteger ch = sender.tag - 200;
    [self.engine setChannel:ch route:(OutputRoute)sender.selectedSegmentIndex];
    [self.engine saveCurrentState];
}

- (void)changeRCAInput:(UISegmentedControl *)sender {
    [self.engine setRCAInputSelection:(RCAInputSelection)sender.selectedSegmentIndex];
    [self.engine saveCurrentState];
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
    [self.engine saveCurrentState];
}

- (void)updateMeters {
    for (int i = 0; i < 3; i++) {
        self.meters[i].progress = MIN(1.0f, [self.engine channelPeakLevel:i] * 1.4f);
    }
    self.meters[3].progress = MIN(1.0f, [self.engine masterPeakLevel] * 1.4f);
    self.rawStatusLabel.text = [NSString stringWithFormat:@"RAW 1:%.2f 2:%.2f 3:%.2f 4:%.2f",
                                [self.engine rawInputPeakLevel:0], [self.engine rawInputPeakLevel:1],
                                [self.engine rawInputPeakLevel:2], [self.engine rawInputPeakLevel:3]];
}

- (void)openChannelEffects:(UIButton *)sender {
    self.activeEffectChannel = sender.tag - 400;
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

    UILabel *hdr = [[UILabel alloc] initWithFrame:CGRectMake(20, 14, 520, 34)];
    NSArray *channelNames = (self.engine.inputChannelCount >= 4)
        ? @[@"MIC / LINE 1", @"AUDIO IN / LINE 2", @"RCA IN"]
        : @[@"MIC", @"AUDIO IN", @"RCA IN (CAPTURA COMPARTIDA)"];
    hdr.text = [NSString stringWithFormat:@"%@ — EQ 10 BANDAS Y REVERB", channelNames[self.activeEffectChannel]];
    hdr.font = [UIFont boldSystemFontOfSize:18];
    hdr.textColor = [UIColor whiteColor];
    [panel addSubview:hdr];

    UIButton *eqToggle = [UIButton buttonWithType:UIButtonTypeCustom];
    eqToggle.frame = CGRectMake(550, 18, 170, 42);
    eqToggle.layer.cornerRadius = 7.0;
    eqToggle.tag = 810;
    BOOL eqOn = [self.engine channelEQEnabled:self.activeEffectChannel];
    eqToggle.backgroundColor = eqOn ? [UIColor colorWithRed:0.12 green:0.58 blue:0.28 alpha:1.0] : [UIColor darkGrayColor];
    [eqToggle setTitle:(eqOn ? @"EQ: ENCENDIDO" : @"EQ: APAGADO") forState:UIControlStateNormal];
    [eqToggle addTarget:self action:@selector(toggleEffect:) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:eqToggle];

    UIButton *revToggle = [UIButton buttonWithType:UIButtonTypeCustom];
    revToggle.frame = CGRectMake(740, 18, 190, 42);
    revToggle.layer.cornerRadius = 7.0;
    revToggle.tag = 811;
    BOOL revOn = [self.engine channelReverbEnabled:self.activeEffectChannel];
    revToggle.backgroundColor = revOn ? [UIColor colorWithRed:0.12 green:0.58 blue:0.28 alpha:1.0] : [UIColor darkGrayColor];
    [revToggle setTitle:(revOn ? @"REVERB: ENCENDIDO" : @"REVERB: APAGADO") forState:UIControlStateNormal];
    [revToggle addTarget:self action:@selector(toggleEffect:) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:revToggle];

    NSArray *freqs = @[@"31.5", @"63", @"125", @"250", @"500", @"1k", @"2k", @"4k", @"8k", @"16k"];
    for (int b = 0; b < 10; b++) {
        CGFloat bx = 24 + b * 48;
        UISlider *s = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 340, 32)];
        s.minimumValue = -12.0f;
        s.maximumValue = 12.0f;
        s.value = [self.engine channel:self.activeEffectChannel eqBandGainDB:b];
        s.tag = 500 + b;
        s.transform = CGAffineTransformMakeRotation(-M_PI_2);
        s.center = CGPointMake(bx + 18, 260);
        [s addTarget:self action:@selector(eqBandChanged:) forControlEvents:UIControlEventValueChanged];
        [panel addSubview:s];

        UILabel *fl = [[UILabel alloc] initWithFrame:CGRectMake(bx - 4, 445, 44, 20)];
        fl.text = freqs[b];
        fl.font = [UIFont boldSystemFontOfSize:11];
        fl.textColor = [UIColor lightGrayColor];
        fl.textAlignment = NSTextAlignmentCenter;
        [panel addSubview:fl];
    }

    UISegmentedControl *revTypes = [[UISegmentedControl alloc] initWithItems:@[@"Room", @"Hall", @"Plate", @"Vocal", @"Big Hall", @"Concert"]];
    revTypes.frame = CGRectMake(530, 80, 400, 42);
    revTypes.apportionsSegmentWidthsByContent = NO;
    revTypes.selectedSegmentIndex = [self.engine channelReverbStyle:self.activeEffectChannel];
    [revTypes addTarget:self action:@selector(reverbTypeChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:revTypes];

    UILabel *lMix = [[UILabel alloc] initWithFrame:CGRectMake(530, 145, 400, 24)];
    lMix.text = @"Mezcla Reverb (Intensidad)";
    lMix.textColor = [UIColor whiteColor];
    [panel addSubview:lMix];

    UISlider *sMix = [[UISlider alloc] initWithFrame:CGRectMake(530, 175, 400, 34)];
    sMix.minimumValue = 0.0f; sMix.maximumValue = 1.0f;
    sMix.value = [self.engine channelReverbMix:self.activeEffectChannel];
    sMix.tag = 820;
    [sMix addTarget:self action:@selector(reverbMixChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:sMix];
    UILabel *vMix = [[UILabel alloc] initWithFrame:CGRectMake(875, 145, 55, 24)];
    vMix.tag = 830; vMix.textColor = [UIColor yellowColor]; vMix.textAlignment = NSTextAlignmentRight;
    vMix.font = [UIFont boldSystemFontOfSize:13]; vMix.text = [NSString stringWithFormat:@"%.2f", sMix.value];
    [panel addSubview:vMix];

    UILabel *lPres = [[UILabel alloc] initWithFrame:CGRectMake(530, 230, 400, 24)];
    lPres.text = @"Presencia del Efecto";
    lPres.textColor = [UIColor whiteColor];
    [panel addSubview:lPres];

    UISlider *sPres = [[UISlider alloc] initWithFrame:CGRectMake(530, 260, 400, 34)];
    sPres.minimumValue = -6.0f; sPres.maximumValue = 12.0f;
    sPres.value = [self.engine channelReverbPresenceDB:self.activeEffectChannel];
    sPres.tag = 821;
    [sPres addTarget:self action:@selector(reverbPresenceChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:sPres];
    UILabel *vPres = [[UILabel alloc] initWithFrame:CGRectMake(875, 230, 55, 24)];
    vPres.tag = 831; vPres.textColor = [UIColor yellowColor]; vPres.textAlignment = NSTextAlignmentRight;
    vPres.font = [UIFont boldSystemFontOfSize:13]; vPres.text = [NSString stringWithFormat:@"%.1f dB", sPres.value];
    [panel addSubview:vPres];

    UILabel *lDec = [[UILabel alloc] initWithFrame:CGRectMake(530, 315, 400, 24)];
    lDec.text = @"Duración / Cola (Corto <-> Largo)";
    lDec.textColor = [UIColor whiteColor];
    [panel addSubview:lDec];

    UISlider *sDec = [[UISlider alloc] initWithFrame:CGRectMake(530, 345, 400, 34)];
    sDec.minimumValue = 0.3f; sDec.maximumValue = 5.0f;
    sDec.value = [self.engine channelReverbDecaySec:self.activeEffectChannel];
    sDec.tag = 822;
    [sDec addTarget:self action:@selector(reverbDecayChanged:) forControlEvents:UIControlEventValueChanged];
    [panel addSubview:sDec];
    UILabel *vDec = [[UILabel alloc] initWithFrame:CGRectMake(875, 315, 55, 24)];
    vDec.tag = 832; vDec.textColor = [UIColor yellowColor]; vDec.textAlignment = NSTextAlignmentRight;
    vDec.font = [UIFont boldSystemFontOfSize:13]; vDec.text = [NSString stringWithFormat:@"%.1f s", sDec.value];
    [panel addSubview:vDec];

    UIButton *btnEQPresets = [UIButton buttonWithType:UIButtonTypeCustom];
    btnEQPresets.frame = CGRectMake(530, 420, 192, 46);
    btnEQPresets.backgroundColor = [UIColor colorWithRed:0.55 green:0.36 blue:0.15 alpha:1.0];
    btnEQPresets.layer.cornerRadius = 8.0;
    [btnEQPresets setTitle:@"PRESETS DE EQ" forState:UIControlStateNormal];
    btnEQPresets.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [btnEQPresets addTarget:self action:@selector(showEQPresets) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:btnEQPresets];

    UIButton *btnSavePreset = [UIButton buttonWithType:UIButtonTypeCustom];
    btnSavePreset.frame = CGRectMake(738, 420, 192, 46);
    btnSavePreset.backgroundColor = [UIColor colorWithRed:0.16 green:0.58 blue:0.32 alpha:1.0];
    btnSavePreset.layer.cornerRadius = 8.0;
    [btnSavePreset setTitle:@"GUARDAR / RENOMBRAR" forState:UIControlStateNormal];
    btnSavePreset.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [btnSavePreset addTarget:self action:@selector(saveAndNamePreset) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:btnSavePreset];

    UIButton *btnLoadPreset = [UIButton buttonWithType:UIButtonTypeCustom];
    btnLoadPreset.frame = CGRectMake(530, 480, 400, 46);
    btnLoadPreset.backgroundColor = [UIColor colorWithRed:0.25 green:0.45 blue:0.75 alpha:1.0];
    btnLoadPreset.layer.cornerRadius = 8.0;
    [btnLoadPreset setTitle:@"CARGAR PRESET" forState:UIControlStateNormal];
    btnLoadPreset.titleLabel.font = [UIFont boldSystemFontOfSize:13];
    [btnLoadPreset addTarget:self action:@selector(loadNamedPreset) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:btnLoadPreset];

    UIButton *btnClose = [UIButton buttonWithType:UIButtonTypeCustom];
    btnClose.frame = CGRectMake(720, 625, 210, 52);
    btnClose.backgroundColor = [UIColor colorWithRed:0.75 green:0.22 blue:0.22 alpha:1.0];
    btnClose.layer.cornerRadius = 8.0;
    [btnClose setTitle:@"VOLVER AL MIXER" forState:UIControlStateNormal];
    btnClose.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    [btnClose addTarget:self action:@selector(closeModal) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:btnClose];
}

- (void)toggleEffect:(UIButton *)sender {
    BOOL next;
    if (sender.tag == 810) {
        next = ![self.engine channelEQEnabled:self.activeEffectChannel];
        [self.engine setChannel:self.activeEffectChannel eqEnabled:next];
        [sender setTitle:(next ? @"EQ: ENCENDIDO" : @"EQ: APAGADO") forState:UIControlStateNormal];
    } else {
        next = ![self.engine channelReverbEnabled:self.activeEffectChannel];
        [self.engine setChannel:self.activeEffectChannel reverbEnabled:next];
        [sender setTitle:(next ? @"REVERB: ENCENDIDO" : @"REVERB: APAGADO") forState:UIControlStateNormal];
    }
    sender.backgroundColor = next ? [UIColor colorWithRed:0.12 green:0.58 blue:0.28 alpha:1.0] : [UIColor darkGrayColor];
    [self.engine saveCurrentState];
}

- (void)showEQPresets {
    NSArray *names = @[@"Plano", @"Voz masculina", @"Voz femenina", @"Cálido", @"Música"];
    NSArray *values = @[
        @[@0,@0,@0,@0,@0,@0,@0,@0,@0,@0],
        @[@2,@3,@2,@0,@(-2),@(-1),@2,@3,@2,@0],
        @[@0,@1,@1,@(-1),@(-2),@0,@2,@3,@3,@1],
        @[@2,@2,@1,@1,@0,@(-1),@(-1),@0,@1,@0],
        @[@1,@1,@0,@(-1),@0,@1,@1,@1,@0,@0]
    ];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Preset de ecualización" message:@"Se aplicará únicamente al canal activo." preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSUInteger i = 0; i < names.count; i++) {
        [sheet addAction:[UIAlertAction actionWithTitle:names[i] style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSArray *preset = values[i];
            for (NSInteger b = 0; b < 10; b++) {
                [self.engine setChannel:self.activeEffectChannel eqBand:b gainDB:[preset[b] floatValue]];
            }
            [self.engine saveCurrentState];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(620, 470, 180, 40);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)eqBandChanged:(UISlider *)s {
    [self.engine setChannel:self.activeEffectChannel eqBand:(s.tag - 500) gainDB:s.value];
    [self.engine saveCurrentState];
}
- (void)refreshReverbValueDisplays {
    UISlider *mix = (UISlider *)[self.modalOverlay viewWithTag:820];
    UISlider *presence = (UISlider *)[self.modalOverlay viewWithTag:821];
    UISlider *decay = (UISlider *)[self.modalOverlay viewWithTag:822];
    UILabel *mixValue = (UILabel *)[self.modalOverlay viewWithTag:830];
    UILabel *presenceValue = (UILabel *)[self.modalOverlay viewWithTag:831];
    UILabel *decayValue = (UILabel *)[self.modalOverlay viewWithTag:832];
    if (mix) { mix.value = [self.engine channelReverbMix:self.activeEffectChannel]; mixValue.text = [NSString stringWithFormat:@"%.2f", mix.value]; }
    if (presence) { presence.value = [self.engine channelReverbPresenceDB:self.activeEffectChannel]; presenceValue.text = [NSString stringWithFormat:@"%.1f dB", presence.value]; }
    if (decay) { decay.value = [self.engine channelReverbDecaySec:self.activeEffectChannel]; decayValue.text = [NSString stringWithFormat:@"%.1f s", decay.value]; }
}

- (void)reverbTypeChanged:(UISegmentedControl *)s {
    // Cada tipo carga sus tres valores iniciales. El usuario puede moverlos después.
    static const float defaults[6][3] = {
        {0.16f, 0.0f, 1.0f},   // Room: mix, presencia dB, duración s
        {0.24f, 1.0f, 2.4f},   // Hall
        {0.22f, 3.0f, 1.8f},   // Plate
        {0.18f, 1.5f, 1.4f},   // Vocal
        {0.32f, 2.0f, 4.2f},   // Big Hall
        {0.38f, 1.0f, 5.0f}    // Concert
    };
    NSInteger style = MAX(0, MIN(5, s.selectedSegmentIndex));
    [self.engine setChannel:self.activeEffectChannel reverbStyle:(ReverbStyle)style];
    [self.engine setChannel:self.activeEffectChannel reverbMix:defaults[style][0]];
    [self.engine setChannel:self.activeEffectChannel reverbPresenceDB:defaults[style][1]];
    [self.engine setChannel:self.activeEffectChannel reverbDecaySec:defaults[style][2]];
    [self refreshReverbValueDisplays];
    [self.engine saveCurrentState];
}
- (void)reverbMixChanged:(UISlider *)s {
    [self.engine setChannel:self.activeEffectChannel reverbMix:s.value];
    ((UILabel *)[self.modalOverlay viewWithTag:830]).text = [NSString stringWithFormat:@"%.2f", s.value];
    [self.engine saveCurrentState];
}
- (void)reverbPresenceChanged:(UISlider *)s {
    [self.engine setChannel:self.activeEffectChannel reverbPresenceDB:s.value];
    ((UILabel *)[self.modalOverlay viewWithTag:831]).text = [NSString stringWithFormat:@"%.1f dB", s.value];
    [self.engine saveCurrentState];
}
- (void)reverbDecayChanged:(UISlider *)s {
    [self.engine setChannel:self.activeEffectChannel reverbDecaySec:s.value];
    ((UILabel *)[self.modalOverlay viewWithTag:832]).text = [NSString stringWithFormat:@"%.1f s", s.value];
    [self.engine saveCurrentState];
}

- (void)saveAndNamePreset {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"Guardar Preset de Efecto"
                                                                message:@"Escribe el nombre (ej. Live, Custom 1, Voz):"
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = @"Live";
    }];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Guardar" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *name = ac.textFields.firstObject.text;
        if (name.length == 0) name = @"Custom 1";
        NSMutableArray *eqArr = [NSMutableArray array];
        for (int b = 0; b < 10; b++) {
            [eqArr addObject:@([self.engine channel:self.activeEffectChannel eqBandGainDB:b])];
        }
        NSDictionary *preset = @{
            @"eq": eqArr,
            @"style": @([self.engine channelReverbStyle:self.activeEffectChannel]),
            @"mix": @([self.engine channelReverbMix:self.activeEffectChannel]),
            @"presence": @([self.engine channelReverbPresenceDB:self.activeEffectChannel]),
            @"decay": @([self.engine channelReverbDecaySec:self.activeEffectChannel]),
            @"eqOn": @([self.engine channelEQEnabled:self.activeEffectChannel]),
            @"revOn": @([self.engine channelReverbEnabled:self.activeEffectChannel])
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
    if (all.count == 0) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Seleccionar Preset"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSString *name in all.allKeys) {
        [sheet addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            NSDictionary *p = all[name];
            NSArray *eqArr = p[@"eq"];
            for (int b = 0; b < 10 && b < eqArr.count; b++) {
                [self.engine setChannel:self.activeEffectChannel eqBand:b gainDB:[eqArr[b] floatValue]];
            }
            [self.engine setChannel:self.activeEffectChannel reverbStyle:[p[@"style"] integerValue]];
            [self.engine setChannel:self.activeEffectChannel reverbMix:[p[@"mix"] floatValue]];
            [self.engine setChannel:self.activeEffectChannel reverbPresenceDB:[p[@"presence"] floatValue]];
            [self.engine setChannel:self.activeEffectChannel reverbDecaySec:[p[@"decay"] floatValue]];
            if (p[@"eqOn"]) [self.engine setChannel:self.activeEffectChannel eqEnabled:[p[@"eqOn"] boolValue]];
            if (p[@"revOn"]) [self.engine setChannel:self.activeEffectChannel reverbEnabled:[p[@"revOn"] boolValue]];
            [self.engine saveCurrentState];
            [self closeModal];
        }]];
    }
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(738, 450, 100, 40);
    [self presentViewController:sheet animated:YES completion:nil];
}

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
    [self.engine saveCurrentState];
}

- (void)closeModal {
    [self.modalOverlay removeFromSuperview];
    self.modalOverlay = nil;
}

@end
