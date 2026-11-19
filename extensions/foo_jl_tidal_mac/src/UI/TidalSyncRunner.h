//
//  TidalSyncRunner.h
//  foo_jl_tidal_mac
//
//  The Pull / Push flow shared by the browser panel's buttons and the
//  Library > TIDAL menu commands: preview, the "up to date" result, the
//  Apply/Cancel alert, apply, result. One sync at a time, from the start of
//  its preview until its apply has finished (imports included): the
//  preview cache in JLTidalPlaylistSync is shared, and a second preview
//  taken while an apply's imports are in flight sees half-filled playlists.
//
//  Where the result shows follows where the sync started: a browser panel
//  start shows its progress and result in that panel's status line, as the
//  buttons always did; a menu start (or a panel closed meanwhile) shows the
//  result in an alert. Every browser panel greys its buttons while any sync
//  runs, and a panel created mid-run asks `running` when it loads.
//
//  Main thread only.
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, JLTidalSyncDirection) {
    JLTidalSyncDirectionPull = 0,
    JLTidalSyncDirectionPush = 1,
};

/// Posted on the main thread with the runner as object. userInfo carries
/// JLTidalSyncRunnerOriginKey (absent for a menu start).
extern NSNotificationName const JLTidalSyncRunnerDidStartNotification;
/// Progress: userInfo adds JLTidalSyncRunnerMessageKey (NSString) and
/// JLTidalSyncRunnerBusyKey (NSNumber BOOL, whether to show a spinner).
extern NSNotificationName const JLTidalSyncRunnerStatusNotification;
/// The sync is over: userInfo adds JLTidalSyncRunnerMessageKey, the result.
extern NSNotificationName const JLTidalSyncRunnerDidFinishNotification;

extern NSString *const JLTidalSyncRunnerOriginKey;
extern NSString *const JLTidalSyncRunnerMessageKey;
extern NSString *const JLTidalSyncRunnerBusyKey;

@interface JLTidalSyncRunner : NSObject

+ (instancetype)shared;

/// YES from the start of a preview until the sync has finished.
@property (nonatomic, readonly, getter=isRunning) BOOL running;

/// Starts a sync. `origin` is the browser panel that started it, nil for
/// the menu. Returns nil when it started, else why not (not signed in, or a
/// sync is already running).
- (nullable NSString *)startDirection:(JLTidalSyncDirection)direction origin:(nullable id)origin;

@end

NS_ASSUME_NONNULL_END
