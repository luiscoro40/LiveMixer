#import <UIKit/UIKit.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "MixerViewController.h"

@interface LMRecordingsViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, AVAudioPlayerDelegate>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) NSArray<NSString *> *recordings;
@property (nonatomic, strong) AVAudioPlayer *player;
@property (nonatomic, strong) UILabel *nowPlayingLabel;
@property (nonatomic, strong) NSTimer *playTimer;
@end

@implementation LMRecordingsViewController

- (NSString *)recordingsFolder {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"Grabaciones LiveMixer"];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.edgesForExtendedLayout = UIRectEdgeNone;      // sin esto la primera fila queda tapada por la barra superior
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
    [self reloadRecordings];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadRecordings];
}

- (void)close {
    [self stopPlayback];
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (self.isMovingFromParentViewController || self.isBeingDismissed) [self stopPlayback];
}

- (NSString *)formatTime:(NSTimeInterval)t {
    NSInteger secs = (NSInteger)MAX(0, t);
    if (secs >= 3600) return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)(secs / 3600), (long)((secs % 3600) / 60), (long)(secs % 60)];
    return [NSString stringWithFormat:@"%02ld:%02ld", (long)(secs / 60), (long)(secs % 60)];
}

// Texto de reposo: cuántas grabaciones hay y cuánto espacio queda en el iPad.
- (void)showIdleSummary {
    unsigned long long used = 0;
    for (NSString *name in self.recordings) {
        NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:[[self recordingsFolder] stringByAppendingPathComponent:name] error:nil];
        used += [a[NSFileSize] unsignedLongLongValue];
    }
    NSDictionary *fs = [[NSFileManager defaultManager] attributesOfFileSystemForPath:NSHomeDirectory() error:nil];
    double freeGB = [fs[NSFileSystemFreeSize] doubleValue] / 1073741824.0;
    self.nowPlayingLabel.text = [NSString stringWithFormat:@"%lu grabaciones • %.0f MB usados • %.1f GB libres en el iPad",
                                 (unsigned long)self.recordings.count, used / 1048576.0, freeGB];
}

#pragma mark - Reproducción

- (void)startPlayTimer {
    [self.playTimer invalidate];
    self.playTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 target:self selector:@selector(updatePlayback) userInfo:nil repeats:YES];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"DETENER" style:UIBarButtonItemStylePlain target:self action:@selector(stopPlaybackTapped)];
}

- (void)updatePlayback {
    if (!self.player) return;
    self.nowPlayingLabel.text = [NSString stringWithFormat:@"▶︎ %@   %@ / %@", self.player.url.lastPathComponent,
                                 [self formatTime:self.player.currentTime], [self formatTime:self.player.duration]];
}

- (void)stopPlaybackTapped { [self stopPlayback]; }

- (void)stopPlayback {
    [self.playTimer invalidate];
    self.playTimer = nil;
    [self.player stop];
    self.player = nil;
    self.navigationItem.leftBarButtonItem = nil;
    if (self.tableView) [self showIdleSummary];
}

- (void)reloadRecordings {
    NSString *folder = [self recordingsFolder];
    NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:nil];
    NSPredicate *mp3 = [NSPredicate predicateWithBlock:^BOOL(NSString *name, NSDictionary *bindings) {
        return [[name.pathExtension lowercaseString] isEqualToString:@"mp3"];
    }];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *name in [files filteredArrayUsingPredicate:mp3]) {
        NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:[folder stringByAppendingPathComponent:name] error:nil];
        NSDate *d = a[NSFileModificationDate] ?: [NSDate distantPast];
        [items addObject:@{@"n": name, @"d": d}];
    }
    [items sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
        return [y[@"d"] compare:x[@"d"]];
    }];
    self.recordings = [items valueForKey:@"n"];
    [self.tableView reloadData];
    if (!self.player) [self showIdleSummary];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.recordings.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    static NSString *identifier = @"LMRecordingCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier];
        cell.backgroundColor = [UIColor colorWithRed:0.14 green:0.15 blue:0.18 alpha:1.0];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.textLabel.font = [UIFont boldSystemFontOfSize:15];
        cell.detailTextLabel.textColor = [UIColor lightGrayColor];
        cell.selectionStyle = UITableViewCellSelectionStyleBlue;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    NSString *name = self.recordings[indexPath.row];
    cell.textLabel.text = name;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:[[self recordingsFolder] stringByAppendingPathComponent:name] error:nil];
    unsigned long long bytes = [attrs[NSFileSize] unsignedLongLongValue];
    NSTimeInterval approx = bytes / 32000.0;     // MP3 256 kbps de tasa constante = 32 000 bytes por segundo
    cell.detailTextLabel.text = [NSString stringWithFormat:@"MP3 estéreo • %@ • %.1f MB • Toca para opciones",
                                 [self formatTime:approx], bytes / 1048576.0];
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
    [self.playTimer invalidate];
    self.playTimer = nil;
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
    [self startPlayTimer];
    [self updatePlayback];
}

- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag {
    [self stopPlayback];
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
        if ([self.player.url.lastPathComponent isEqualToString:name]) [self stopPlayback];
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

