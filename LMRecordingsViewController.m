#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "MixerViewController.h"

@interface LMRecordingsViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, AVAudioPlayerDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSArray<NSString *> *recordings;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) UILabel *nowPlayingLabel;
@end

@implementation LMRecordingsViewController

- (NSString *)recordingsFolder {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"Grabaciones LiveMixer"];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"MIS GRABACIONES";
    self.view.backgroundColor = [UIColor colorWithRed:0.09 green:0.10 blue:0.12 alpha:1.0];

    self.nowPlayingLabel = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, self.view.bounds.size.width - 24, 42)];
    self.nowPlayingLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.nowPlayingLabel.text = @"Selecciona una grabación para escucharla";
    self.nowPlayingLabel.textColor = [UIColor colorWithWhite:0.85 alpha:1.0];
    self.nowPlayingLabel.font = [UIFont systemFontOfSize:13];
    self.nowPlayingLabel.textAlignment = NSTextAlignmentCenter;
    [self.view addSubview:self.nowPlayingLabel];

    self.tableView = [[UITableView alloc] initWithFrame:CGRectMake(0, 42, self.view.bounds.size.width, self.view.bounds.size.height - 42) style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.backgroundColor = self.view.backgroundColor;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.rowHeight = 66;
    [self.view addSubview:self.tableView];

    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithTitle:@"CERRAR" style:UIBarButtonItemStyleDone target:self action:@selector(close)];
    self.navigationItem.rightBarButtonItem = done;
    if (self.navigationController) {
        self.navigationController.navigationBar.barTintColor = [UIColor colorWithRed:0.035 green:0.055 blue:0.085 alpha:1.0];
        self.navigationController.navigationBar.tintColor = [UIColor colorWithRed:0.25 green:0.78 blue:0.98 alpha:1.0];
        self.navigationController.navigationBar.titleTextAttributes = @{NSForegroundColorAttributeName:[UIColor colorWithRed:0.91 green:0.95 blue:0.98 alpha:1.0], NSFontAttributeName:[UIFont boldSystemFontOfSize:15.0]};
        self.navigationController.navigationBar.translucent = NO;
    }
    self.view.tintColor = [UIColor colorWithRed:0.20 green:0.72 blue:0.94 alpha:1.0];
    self.tableView.separatorColor = [UIColor colorWithRed:0.16 green:0.27 blue:0.38 alpha:1.0];
    self.tableView.separatorInset = UIEdgeInsetsMake(0, 14, 0, 14);
    self.nowPlayingLabel.backgroundColor = [UIColor colorWithRed:0.075 green:0.12 blue:0.18 alpha:1.0];
    self.nowPlayingLabel.layer.cornerRadius = 7.0;
    self.nowPlayingLabel.clipsToBounds = YES;
    self.nowPlayingLabel.font = [UIFont boldSystemFontOfSize:13.0];
    [self reloadRecordings];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRecordings];
}

- (void)close {
    [self.player stop];
    self.player = nil;
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)reloadRecordings {
    NSString *folder = [self recordingsFolder];
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:nil];
    NSPredicate *mp3 = [NSPredicate predicateWithBlock:^BOOL(NSString *name, NSDictionary *bindings) {
        return [[name.pathExtension lowercaseString] isEqualToString:@"mp3"];
    }];
    self.recordings = [[files filteredArrayUsingPredicate:mp3] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        return [b compare:a options:NSNumericSearch];
    }];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.recordings.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"LMRecordingCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
        cell.backgroundColor = [UIColor colorWithRed:0.075 green:0.105 blue:0.15 alpha:1.0];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:14];
        cell.detailTextLabel.textColor = [UIColor lightGrayColor];
        cell.selectionStyle = UITableViewCellSelectionStyleGray;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    NSString *name = self.recordings[indexPath.row];
    cell.textLabel.text = name;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:[[self recordingsFolder] stringByAppendingPathComponent:name] error:nil];
    unsigned long long bytes = [attrs[NSFileSize] unsignedLongLongValue];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"MP3 estéreo • %.2f MB • Toca para opciones", bytes / 1048576.0];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *name = self.recordings[indexPath.row];
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:@"REPRODUCIR" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self playRecording:name]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"COMPARTIR / EXPORTAR" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self shareRecording:name fromIndexPath:indexPath]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"CAMBIAR NOMBRE" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) { [self renameRecording:name]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"ELIMINAR" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) { [self confirmDelete:name]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"CANCELAR" style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    menu.popoverPresentationController.sourceView = cell;
    menu.popoverPresentationController.sourceRect = cell.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)playRecording:(NSString *)name {
    [self.player stop];
    NSString *path = [[self recordingsFolder] stringByAppendingPathComponent:name];
    NSError *error = nil;
    self.player = [[AVAudioPlayer alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] error:&error];
    self.player.delegate = self;
    if (!self.player || ![self.player prepareToPlay] || ![self.player play]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"No se pudo reproducir" message:(error.localizedDescription ?: @"No se pudo abrir el MP3.") preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"ACEPTAR" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    self.nowPlayingLabel.text = [@"REPRODUCIENDO: " stringByAppendingString:name];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    self.nowPlayingLabel.text = @"Reproducción finalizada";
}

- (void)shareRecording:(NSString *)name fromIndexPath:(NSIndexPath *)indexPath {
    NSString *path = [[self recordingsFolder] stringByAppendingPathComponent:name];
    NSURL *url = [NSURL fileURLWithPath:path];
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    UITableViewCell *cell = [self.tableView cellForRowAtIndexPath:indexPath];
    share.popoverPresentationController.sourceView = cell ?: self.view;
    share.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:share animated:YES completion:nil];
}

- (void)renameRecording:(NSString *)name {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Cambiar nombre" message:@"Escribe el nuevo nombre de la grabación." preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = [name stringByDeletingPathExtension];
        field.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"CANCELAR" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"GUARDAR" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        NSString *newBase = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (!newBase.length || [newBase containsString:@"/"] || [newBase containsString:@":"]) return;
        NSString *newName = [[newBase stringByDeletingPathExtension] stringByAppendingPathExtension:@"mp3"];
        NSString *folder = [self recordingsFolder];
        NSString *oldPath = [folder stringByAppendingPathComponent:name];
        NSString *newPath = [folder stringByAppendingPathComponent:newName];
        if ([[NSFileManager defaultManager] fileExistsAtPath:newPath]) {
            [self showMessage:@"Ese nombre ya existe."];
            return;
        }
        NSError *error = nil;
        if (![[NSFileManager defaultManager] moveItemAtPath:oldPath toPath:newPath error:&error]) {
            [self showMessage:(error.localizedDescription ?: @"No se pudo cambiar el nombre.")];
        }
        [self reloadRecordings];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDelete:(NSString *)name {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Eliminar grabación" message:[NSString stringWithFormat:@"¿Deseas borrar %@? Esta acción no se puede deshacer.", name] preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"CANCELAR" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"ELIMINAR" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        if ([self.player.url.lastPathComponent isEqualToString:name]) { [self.player stop]; self.player = nil; }
        NSString *path = [[self recordingsFolder] stringByAppendingPathComponent:name];
        NSError *error = nil;
        if (![[NSFileManager defaultManager] removeItemAtPath:path error:&error]) [self showMessage:(error.localizedDescription ?: @"No se pudo borrar el archivo.")];
        [self reloadRecordings];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)showMessage:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"MIS GRABACIONES" message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"ACEPTAR" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

@interface MixerViewController (LMRecordingsButton)
- (void)lm_viewDidLoad;
- (void)lm_openRecordings:(id)sender;
@end

@implementation MixerViewController (LMRecordingsButton)

+ (void)load {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        SEL originalSelector = @selector(viewDidLoad);
        SEL replacementSelector = @selector(lm_viewDidLoad);
        Method original = class_getInstanceMethod(self, originalSelector);
        Method replacement = class_getInstanceMethod(self, replacementSelector);
        BOOL added = class_addMethod(self, originalSelector, method_getImplementation(replacement), method_getTypeEncoding(original));
        if (added) {
            class_replaceMethod(self, replacementSelector, method_getImplementation(original), method_getTypeEncoding(original));
        } else {
            method_exchangeImplementations(original, replacement);
        }
    });
}

- (void)lm_viewDidLoad {
    [self lm_viewDidLoad];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    button.frame = CGRectMake(796, 7, 214, 32);
    button.backgroundColor = [UIColor colorWithRed:0.16 green:0.42 blue:0.62 alpha:1.0];
    button.layer.cornerRadius = 7.0;
    [button setTitle:@"MIS GRABACIONES" forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:12];
    [button addTarget:self action:@selector(lm_openRecordings:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:button];
}

- (void)lm_openRecordings:(id)sender {
    LMRecordingsViewController *list = [[LMRecordingsViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:list];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:nav animated:YES completion:nil];
}
@end
