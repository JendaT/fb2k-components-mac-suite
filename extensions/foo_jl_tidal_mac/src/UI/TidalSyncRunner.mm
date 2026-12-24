//
//  TidalSyncRunner.mm
//  foo_jl_tidal_mac
//

#import "TidalSyncRunner.h"
#import <AppKit/AppKit.h>
#import "../Core/TidalPlaylistSync.h"
#import "../Services/TidalAuthService.h"

NSNotificationName const JLTidalSyncRunnerDidStartNotification = @"JLTidalSyncRunnerDidStartNotification";
NSNotificationName const JLTidalSyncRunnerStatusNotification = @"JLTidalSyncRunnerStatusNotification";
NSNotificationName const JLTidalSyncRunnerDidFinishNotification = @"JLTidalSyncRunnerDidFinishNotification";
NSString *const JLTidalSyncRunnerOriginKey = @"origin";
NSString *const JLTidalSyncRunnerMessageKey = @"message";
NSString *const JLTidalSyncRunnerBusyKey = @"busy";

typedef void (^JLTidalSyncApplyBlock)(JLTidalSyncReport *report, void (^completion)(BOOL, NSError *));

@implementation JLTidalSyncRunner {
    BOOL _running;
    __weak id _origin;
    BOOL _menuStart;
    NSString *_title;
}

+ (instancetype)shared {
    static JLTidalSyncRunner *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [[JLTidalSyncRunner alloc] init]; });
    return instance;
}

- (BOOL)isRunning {
    return _running;
}

- (NSDictionary *)userInfoWith:(NSDictionary *)extra {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:extra ?: @{}];
    id origin = _origin;
    if (origin) info[JLTidalSyncRunnerOriginKey] = origin;
    return info;
}

- (void)postStatus:(NSString *)message busy:(BOOL)busy {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:JLTidalSyncRunnerStatusNotification
                      object:self
                    userInfo:[self userInfoWith:@{JLTidalSyncRunnerMessageKey: message,
                                                  JLTidalSyncRunnerBusyKey: @(busy)}]];
}

// `showAlert`: a result worth telling a user who started from the menu.
// A Cancel in the confirmation is not.
- (void)finishWithMessage:(NSString *)message showAlert:(BOOL)showAlert {
    NSDictionary *info = [self userInfoWith:@{JLTidalSyncRunnerMessageKey: message}];
    // A panel start whose panel went away meanwhile reports like a menu start.
    const BOOL toAlert = showAlert && (_menuStart || _origin == nil);
    NSString *title = _title;
    _running = NO;
    _origin = nil;
    _menuStart = NO;
    _title = nil;
    [[NSNotificationCenter defaultCenter] postNotificationName:JLTidalSyncRunnerDidFinishNotification
                                                        object:self
                                                      userInfo:info];
    if (toAlert) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = title ?: @"TIDAL";
        alert.informativeText = message;
        alert.alertStyle = NSAlertStyleInformational;
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    }
}

- (NSString *)startDirection:(JLTidalSyncDirection)direction origin:(id)origin {
    if (![[JLTidalAuthService shared] hasSession]) return @"Not signed in - configure in Preferences";
    if (_running) return @"A sync is already running";

    const BOOL pull = direction == JLTidalSyncDirectionPull;
    NSString *checkingMessage = pull ? @"Checking TIDAL playlists..." : @"Checking local playlists...";
    NSString *title = pull ? @"Pull from TIDAL" : @"Push to TIDAL";
    NSString *emptyMessage = pull ? @"Everything is up to date" : @"Nothing to push";
    NSString *applyingMessage = pull ? @"Syncing playlists..." : @"Pushing to TIDAL...";
    NSString *successPrefix = pull ? @"Pull complete" : @"Push complete";
    NSString *errorPrefix = pull ? @"Sync error" : @"Push error";
    // Deletions count toward "anything to do" for a pull only; push is add-only.
    const BOOL includesDeletions = pull;
    void (^preview)(JLTidalSyncPreviewCompletion) = pull
        ? ^(JLTidalSyncPreviewCompletion c) { [[JLTidalPlaylistSync shared] previewPullFromTidalWithCompletion:c]; }
        : ^(JLTidalSyncPreviewCompletion c) { [[JLTidalPlaylistSync shared] previewPushToTidalWithCompletion:c]; };
    JLTidalSyncApplyBlock apply = pull
        ? ^(JLTidalSyncReport *r, void (^c)(BOOL, NSError *)) { [[JLTidalPlaylistSync shared] applyPullWithReport:r completion:c]; }
        : ^(JLTidalSyncReport *r, void (^c)(BOOL, NSError *)) { [[JLTidalPlaylistSync shared] applyPushWithReport:r completion:c]; };

    // Single-flight from here until the apply has really finished. Re-arming
    // when the PREVIEW returned meant a second preview could be taken while
    // the first apply's imports were still in flight: it saw the
    // not-yet-populated playlists as empty, planned an Update, and when both
    // imports landed every track was there twice -- which the set-based
    // planner then reported as Unchanged forever.
    _running = YES;
    _origin = origin;
    _menuStart = (origin == nil);
    _title = title;
    [[NSNotificationCenter defaultCenter] postNotificationName:JLTidalSyncRunnerDidStartNotification
                                                        object:self
                                                      userInfo:[self userInfoWith:nil]];
    [self postStatus:checkingMessage busy:YES];

    preview(^(JLTidalSyncReport *report, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error) {
                [self finishWithMessage:[NSString stringWithFormat:@"Sync failed: %@", error.localizedDescription]
                              showAlert:YES];
                return;
            }

            // Moves count: a pull that only moves playlists into their TIDAL
            // folders still has to show its preview.
            if (report.totalCreated == 0 && report.totalUpdated == 0 && report.totalRenamed == 0 &&
                (!includesDeletions || (report.totalDeleted == 0 && report.totalUnlinked == 0))) {
                NSString *message = report.totalSkipped > 0
                    ? [NSString stringWithFormat:@"%@. Skipped %ld playlist(s) with a name that several have; see the console",
                       emptyMessage, (long)report.totalSkipped]
                    : emptyMessage;
                [self finishWithMessage:message showAlert:YES];
                return;
            }

            [self postStatus:checkingMessage busy:NO];
            if (![self confirmReport:report title:title]) {
                [self finishWithMessage:@"Sync cancelled" showAlert:NO];
                return;
            }

            [self postStatus:applyingMessage busy:YES];
            apply(report, ^(BOOL success, NSError *applyError) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self finishWithMessage:(success
                        ? [NSString stringWithFormat:@"%@: %@", successPrefix, [report summary]]
                        : [NSString stringWithFormat:@"%@: %@", errorPrefix,
                           applyError.localizedDescription ?: @"unknown error"])
                                  showAlert:YES];
                });
            });
        });
    });
    return nil;
}

// The Apply/Cancel alert listing every change. YES for Apply.
- (BOOL)confirmReport:(JLTidalSyncReport *)report title:(NSString *)title {
    NSMutableString *details = [NSMutableString string];
    for (JLTidalSyncChange *change in report.changes) {
        if (change.changeType == JLTidalSyncChangeTypeUnchanged) continue;

        NSString *action;
        switch (change.changeType) {
            case JLTidalSyncChangeTypeCreate: action = @"Create"; break;
            case JLTidalSyncChangeTypeRename: action = @"Move"; break;
            case JLTidalSyncChangeTypeUpdate: action = @"Update"; break;
            case JLTidalSyncChangeTypeDelete: action = @"Remove"; break;
            case JLTidalSyncChangeTypeUnlink: action = @"Keep, gone from TIDAL"; break;
            case JLTidalSyncChangeTypeSkip: action = @"Skip, several have this name"; break;
            default: continue;
        }
        if (change.changeType == JLTidalSyncChangeTypeRename) {
            [details appendFormat:@"%@: %@ -> %@", action, change.previousName, change.playlistName];
        } else {
            [details appendFormat:@"%@: %@", action, change.playlistName];
        }
        if (change.tracksAdded > 0) [details appendFormat:@" (+%ld)", (long)change.tracksAdded];
        if (change.tracksRemoved > 0) [details appendFormat:@" (-%ld)", (long)change.tracksRemoved];
        [details appendString:@"\n"];
    }

    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = [NSString stringWithFormat:@"%@\n\n%@", [report summary], details];
    [alert addButtonWithTitle:@"Apply"];
    [alert addButtonWithTitle:@"Cancel"];
    alert.alertStyle = NSAlertStyleInformational;
    return [alert runModal] == NSAlertFirstButtonReturn;
}

@end
