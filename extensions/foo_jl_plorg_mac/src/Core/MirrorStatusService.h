//
//  MirrorStatusService.h
//  foo_plorg_mac
//
//  Keeps the mirror SSD state behind %plorg_mirror_status%: watches the disk
//  (DiskArbitration, matched by volume UUID only), lists its files in the
//  background (on connect, every 15 minutes, on settings change and on
//  "Rescan now") and publishes one immutable snapshot that the field reads.
//  Nothing is ever written to the SSD or the share. See docs/shadow-link.md.
//

#pragma once

#import <Foundation/Foundation.h>

#include <memory>

#include "PlorgCore.h"
#include "plorg/MirrorIndex.h"

NS_ASSUME_NONNULL_BEGIN

// Posted on the main thread whenever statusText may have changed.
extern NSNotificationName const PlorgMirrorStatusChangedNotification;

// Keys of the +connectedLocalVolumes dictionaries.
extern NSString * const PlorgMirrorVolumeUUIDKey;       // uppercase
extern NSString * const PlorgMirrorVolumeNameKey;
extern NSString * const PlorgMirrorVolumeMountPathKey;

// Main thread only. The snapshot itself is read through
// PlorgMirrorCurrentSnapshot() from any thread.
@interface PlorgMirrorStatusService : NSObject

+ (instancetype)shared;

// Called from initquit. stop never waits for a running walk.
- (void)start;
- (void)stop;

// Re-reads the mirror_* settings (call after the preferences change them).
- (void)settingsChanged;

// Re-checks the connection and scans now (or right after the running scan).
- (void)rescanNow;

// One line for the preferences page.
@property (nonatomic, readonly) NSString *statusText;

// Called on the main thread after every published snapshot.
@property (nonatomic, copy, nullable) void (^snapshotPublishedHandler)(void);

// Mounted local disks with a volume UUID, from the mount table (MNT_NOWAIT);
// network mounts are skipped before anything queries them.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)connectedLocalVolumes;

// Settings validation shared with the preferences page.
+ (BOOL)isValidShareFolderSetting:(NSString *)setting;          // "" counts as valid (not set)
+ (nullable NSString *)normalizedSubfolderSetting:(NSString *)setting;  // nil when refused

@end

NS_ASSUME_NONNULL_END

// Current snapshot, any thread, never blocks on I/O. Null before start.
std::shared_ptr<const plorg_mirror::MirrorSnapshot> PlorgMirrorCurrentSnapshot();
