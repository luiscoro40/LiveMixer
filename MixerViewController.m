#import "MixerViewController.h"

@interface MixerViewController ()
@property (nonatomic, strong) LiveAudioEngine *engine;
@property (nonatomic, strong) NSTimer *meterTimer;
@property (nonatomic, strong) NSMutableArray<UIProgressView *> *meters;
@property (nonatomic, strong) NSMutableArray<UILabel *> *dbLabels;
@property (nonatomic, strong) UILabel *statusLabel;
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
    self.statusLabel.text = @"iS202 • 30-PIN • 44.1 kHz";
    [topBar addSubview:self.statusLabel];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(340, 8, 344, 30)];
    title.font = [UIFont boldSystemFontOfSize:17];
    title.textColor = [UIColor whiteColor];
    title.textAlignment = NSTextAlignmentCenter;
    title.text = @"MEZCLADOR LIVE • 3 CANALES";
    [topBar addSubview:title];
}

- (void)buildMixerColumns {
    NSArray *titles = @[@"MIC / LÍNEA 1", @"MIC / LÍNEA 2", @"AUXILIAR MONO", @"MÁSTER"];
    NSArray *subtitles = @[@"MONO IN 1", @"MONO IN 2", @"L+R SUM -> MONO", @"SALIDA 1 + 2 (SIN REVERB)"];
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
            lblDual.text = @"SALIDA 1
