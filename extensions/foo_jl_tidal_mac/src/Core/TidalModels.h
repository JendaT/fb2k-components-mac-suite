//
//  TidalModels.h
//  foo_jl_tidal_mac
//
//  The models of tidal/Models.h for Objective-C, where their fields are
//  explained
//

#pragma once

#import <Foundation/Foundation.h>
#import "../API/TidalConstants.h"
#include "tidal/Models.h"

NS_ASSUME_NONNULL_BEGIN

/// Track metadata model
@interface JLTidalTrack : NSObject

@property (nonatomic, readonly) const jl::tidal::Shared<jl::tidal::Track> &core;
@property (nonatomic, readonly) NSString *trackID;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly, nullable) NSString *artist;
@property (nonatomic, readonly, nullable) NSString *artistID;
@property (nonatomic, readonly, nullable) NSString *album;
@property (nonatomic, readonly, nullable) NSString *albumID;
@property (nonatomic, readonly, nullable) NSString *albumArtist;
@property (nonatomic, readonly) NSInteger duration;
@property (nonatomic, readonly) NSInteger trackNumber;
@property (nonatomic, readonly) NSInteger discNumber;
@property (nonatomic, readonly, nullable) NSURL *albumArtURL;
@property (nonatomic, readonly, nullable) NSString *coverID;
@property (nonatomic, readonly) BOOL isExplicit;
@property (nonatomic, readonly) BOOL allowStreaming;
@property (nonatomic, readonly) BOOL streamReady;
@property (nonatomic, readonly, nullable) NSString *version;
@property (nonatomic, readonly) NSString *displayTitle;
@property (nonatomic, readonly, nullable) NSArray<NSString *> *allArtists;
@property (nonatomic, readonly) BOOL hasReplayGain;
@property (nonatomic, readonly) double replayGain;
@property (nonatomic, readonly) double peakAmplitude;
@property (nonatomic, readonly, nullable) NSString *audioQuality;
@property (nonatomic, readonly, nullable) NSArray<NSString *> *mediaTags;
@property (nonatomic, readonly, nullable) NSString *isrc;
@property (nonatomic, readonly) double bpm;
@property (nonatomic, readonly, nullable) NSString *key;
@property (nonatomic, readonly, nullable) NSString *keyScale;
@property (nonatomic, readonly, nullable) NSString *copyright;
@property (nonatomic, readonly, nullable) NSDate *releaseDate;
@property (nonatomic, readonly) NSInteger totalTracks;

- (instancetype)initWithCore:(jl::tidal::Shared<jl::tidal::Track>)core NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithDictionary:(NSDictionary *)dict;
- (instancetype)init NS_UNAVAILABLE;

@end

/// Stream playback info model
@interface JLTidalPlaybackInfo : NSObject

@property (nonatomic, readonly) const jl::tidal::Shared<jl::tidal::PlaybackInfo> &core;
@property (nonatomic, readonly) NSString *trackID;
@property (nonatomic, readonly) NSURL *streamURL;
@property (nonatomic, readonly, nullable) NSString *manifestMimeType;
@property (nonatomic, readonly, nullable) NSString *manifest;
@property (nonatomic, readonly) JLTidalQuality quality;
@property (nonatomic, readonly) NSInteger bitDepth;
@property (nonatomic, readonly) NSInteger sampleRate;
@property (nonatomic, readonly, nullable) NSString *codec;
@property (nonatomic, readonly, getter=isDRMProtected) BOOL drmProtected;
@property (nonatomic, readonly) BOOL hasReplayGain;
@property (nonatomic, readonly) double trackReplayGain;
@property (nonatomic, readonly) double trackPeakAmplitude;
@property (nonatomic, readonly) BOOL hasAlbumReplayGain;
@property (nonatomic, readonly) double albumReplayGain;
@property (nonatomic, readonly) double albumPeakAmplitude;
@property (nonatomic, readonly, getter=isPreviewOnly) BOOL previewOnly;
@property (nonatomic, readonly, nullable) NSString *previewReason;
@property (nonatomic, readonly, nullable) NSString *dashMediaTemplate;
@property (nonatomic, readonly) NSInteger dashSegmentCount;
@property (nonatomic, readonly) int64_t dashTotalDuration;
@property (nonatomic, readonly) NSInteger dashTimescale;
@property (nonatomic, readonly, nullable) NSString *rawDASHManifest;
@property (nonatomic, readonly) NSString *qualityDescription;

- (instancetype)initWithCore:(jl::tidal::Shared<jl::tidal::PlaybackInfo>)core NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithDictionary:(NSDictionary *)dict
                           trackID:(NSString *)trackID
                   requestedQuality:(JLTidalQuality)requestedQuality;
- (instancetype)init NS_UNAVAILABLE;

@end

/// Album metadata model
@interface JLTidalAlbum : NSObject

@property (nonatomic, readonly) const jl::tidal::Shared<jl::tidal::Album> &core;
@property (nonatomic, readonly) NSString *albumID;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly, nullable) NSString *artist;
@property (nonatomic, readonly, nullable) NSString *coverID;
@property (nonatomic, readonly) NSInteger numberOfTracks;
@property (nonatomic, readonly) NSInteger duration;
@property (nonatomic, readonly, nullable) NSString *audioQuality;
@property (nonatomic, readonly, nullable) NSDate *releaseDate;

- (instancetype)initWithCore:(jl::tidal::Shared<jl::tidal::Album>)core NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithDictionary:(NSDictionary *)dict;
- (instancetype)init NS_UNAVAILABLE;

@end

/// Artist metadata model
@interface JLTidalArtist : NSObject

@property (nonatomic, readonly) const jl::tidal::Shared<jl::tidal::Artist> &core;
@property (nonatomic, readonly) NSString *artistID;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly, nullable) NSString *pictureID;

- (instancetype)initWithCore:(jl::tidal::Shared<jl::tidal::Artist>)core NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithDictionary:(NSDictionary *)dict;
- (instancetype)init NS_UNAVAILABLE;

@end

/// Playlist metadata model
@interface JLTidalPlaylist : NSObject

@property (nonatomic, readonly) const jl::tidal::Shared<jl::tidal::Playlist> &core;
@property (nonatomic, readonly) NSString *playlistUUID;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly, nullable) NSString *playlistDescription;
@property (nonatomic, readonly) NSInteger numberOfTracks;
@property (nonatomic, readonly) NSInteger duration;
@property (nonatomic, readonly, nullable) NSString *coverID;
@property (nonatomic, readonly, nullable) NSDate *lastUpdated;
@property (nonatomic, copy, nullable) NSString *etag;

- (instancetype)initWithCore:(jl::tidal::Shared<jl::tidal::Playlist>)core NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithDictionary:(NSDictionary *)dict;
- (instancetype)init NS_UNAVAILABLE;

@end

/// Playlist folder model (from v2 API). A listing returns one level only, so
/// subfolders and playlistUUIDs are filled in by JLTidalFolderTreeWalker as
/// it lists each folder.
@interface JLTidalPlaylistFolder : NSObject

@property (nonatomic, copy, readonly) NSString *folderID;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, strong, readonly) NSMutableArray<JLTidalPlaylistFolder *> *subfolders;
@property (nonatomic, strong, readonly) NSMutableArray<NSString *> *playlistUUIDs;

- (instancetype)initWithFolderID:(NSString *)folderID name:(NSString *)name;
- (instancetype)initWithCore:(const jl::tidal::PlaylistFolder &)folder;

@end

/// The models of a list, in its order.
JL_HIDDEN NSArray<JLTidalTrack *> *JLTidalTracks(const jl::tidal::ListOf<jl::tidal::Track> &tracks);
JL_HIDDEN NSArray<JLTidalAlbum *> *JLTidalAlbums(const jl::tidal::ListOf<jl::tidal::Album> &albums);
JL_HIDDEN NSArray<JLTidalArtist *> *JLTidalArtists(const jl::tidal::ListOf<jl::tidal::Artist> &artists);
JL_HIDDEN NSArray<JLTidalPlaylist *> *JLTidalPlaylists(const jl::tidal::ListOf<jl::tidal::Playlist> &playlists);

NS_ASSUME_NONNULL_END
