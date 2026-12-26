//
//  TidalPlaylistSync.h
//  foo_jl_tidal_mac
//
//  Bidirectional playlist sync between Tidal and foobar2000.
//  Uses Playlist Organizer's delimiter convention for folder hierarchy.
//

#pragma once

#import <Foundation/Foundation.h>
#include "tidal/SyncReport.h"

NS_ASSUME_NONNULL_BEGIN

@class JLTidalPlaylist;
@class JLTidalTrack;

/// Status report entry for a single playlist change, see tidal/SyncReport.h
@interface JLTidalSyncChange : NSObject
typedef NS_ENUM(NSInteger, JLTidalSyncChangeType) {
    JLTidalSyncChangeTypeCreate = (NSInteger)jl::tidal::SyncChangeType::Create,
    JLTidalSyncChangeTypeUpdate = (NSInteger)jl::tidal::SyncChangeType::Update,
    JLTidalSyncChangeTypeDelete = (NSInteger)jl::tidal::SyncChangeType::Delete,
    JLTidalSyncChangeTypeUnchanged = (NSInteger)jl::tidal::SyncChangeType::Unchanged,
    JLTidalSyncChangeTypeRename = (NSInteger)jl::tidal::SyncChangeType::Rename,
    JLTidalSyncChangeTypeUnlink = (NSInteger)jl::tidal::SyncChangeType::Unlink,
    JLTidalSyncChangeTypeSkip = (NSInteger)jl::tidal::SyncChangeType::Skip,
};
@property (nonatomic, readonly) const jl::tidal::SyncChange &core;
@property (nonatomic, readonly) JLTidalSyncChangeType changeType;
@property (nonatomic, readonly) NSString *playlistName;
@property (nonatomic, readonly, nullable) NSString *previousName;
@property (nonatomic, readonly) NSInteger tracksAdded;
@property (nonatomic, readonly) NSInteger tracksRemoved;
@property (nonatomic, readonly, nullable) NSString *tidalUUID;
@property (nonatomic, readonly, nullable) NSString *playlistGUID;
@property (nonatomic, readonly) NSString *skipDescription;

- (instancetype)initWithCore:(jl::tidal::SyncChange)core NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

/// Status report for a sync operation
@interface JLTidalSyncReport : NSObject
@property (nonatomic, strong, readonly) NSArray<JLTidalSyncChange *> *changes;
@property (nonatomic, readonly) NSInteger totalCreated;
@property (nonatomic, readonly) NSInteger totalRenamed;
@property (nonatomic, readonly) NSInteger totalUpdated;
@property (nonatomic, readonly) NSInteger totalDeleted;
@property (nonatomic, readonly) NSInteger totalUnlinked;
@property (nonatomic, readonly) NSInteger totalSkipped;
@property (nonatomic, readonly) NSInteger totalUnchanged;
@property (nonatomic, readonly) NSInteger unreadCount;

- (instancetype)initWithChanges:(NSArray<JLTidalSyncChange *> *)changes
                    unreadCount:(NSInteger)unreadCount NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
- (NSString *)summary;
- (NSString *)messageForNoChanges:(NSString *)message;
@end

/// Completion handler for sync preview (before confirmation)
typedef void (^JLTidalSyncPreviewCompletion)(JLTidalSyncReport * _Nullable report, NSError * _Nullable error);

/// Playlist sync engine
@interface JLTidalPlaylistSync : NSObject

+ (instancetype)shared;

/// Preview what would change when pulling from Tidal (does not apply changes)
- (void)previewPullFromTidalWithCompletion:(JLTidalSyncPreviewCompletion)completion;

/// Apply a previously previewed pull operation
- (void)applyPullWithReport:(JLTidalSyncReport *)report
                 completion:(void (^)(BOOL success, NSError * _Nullable error))completion;

/// Preview what would change when pushing to Tidal (does not apply changes)
- (void)previewPushToTidalWithCompletion:(JLTidalSyncPreviewCompletion)completion;

/// Apply a previously previewed push operation
- (void)applyPushWithReport:(JLTidalSyncReport *)report
                 completion:(void (^)(BOOL success, NSError * _Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
