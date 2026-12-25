//
//  TidalModels.mm
//  foo_jl_tidal_mac
//

#import "TidalModels.h"
#import "TidalConvert.h"

using jl::ns;
using jl::str;

static NSURL *urlOrNil(const std::optional<std::string> &address) {
    return address ? [NSURL URLWithString:ns(*address)] : nil;
}

static NSArray<NSString *> *listOrNil(const std::optional<std::vector<std::string>> &list) {
    return list ? ns(std::span<const std::string>(*list)) : nil;
}

// nil for a model without an id.
template <class Model> static tidal::Shared<Model> sharedOrNull(std::optional<Model> model) {
    return model ? std::make_shared<const Model>(*std::move(model)) : nullptr;
}

template <class Facade, class Model> static NSArray<Facade *> *facades(const tidal::ListOf<Model> &models) {
    NSMutableArray<Facade *> *out = [NSMutableArray arrayWithCapacity:models.size()];
    for (const auto &model : models) [out addObject:[[Facade alloc] initWithCore:model]];
    return [out copy];
}

@implementation JLTidalTrack {
    tidal::Shared<tidal::Track> _core;
}

- (instancetype)initWithCore:(tidal::Shared<tidal::Track>)core {
    self = [super init];
    if (self) _core = std::move(core);
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict {
    auto core = tidal::raising([&] { return sharedOrNull(tidal::readTrack(tidal::jsonFrom(dict))); });
    return core ? [self initWithCore:std::move(core)] : nil;
}

- (const tidal::Shared<tidal::Track> &)core { return _core; }

- (NSString *)trackID { return ns(_core->id); }
- (NSString *)title { return ns(_core->title); }
- (NSString *)artist { return tidal::nsOrNil(_core->artist); }
- (NSString *)artistID { return tidal::nsOrNil(_core->artistId); }
- (NSString *)album { return tidal::nsOrNil(_core->album); }
- (NSString *)albumID { return tidal::nsOrNil(_core->albumId); }
- (NSString *)albumArtist { return tidal::nsOrNil(_core->albumArtist); }
- (NSInteger)duration { return _core->duration; }
- (NSInteger)trackNumber { return _core->trackNumber; }
- (NSInteger)discNumber { return _core->discNumber; }
- (NSURL *)albumArtURL { return urlOrNil(_core->albumArtUrl); }
- (NSString *)coverID { return tidal::nsOrNil(_core->coverId); }
- (BOOL)isExplicit { return _core->isExplicit; }
- (BOOL)allowStreaming { return _core->allowStreaming; }
- (BOOL)streamReady { return _core->streamReady; }
- (NSString *)version { return tidal::nsOrNil(_core->version); }
- (NSString *)displayTitle { return ns(_core->displayTitle()); }
- (NSArray<NSString *> *)allArtists {
    return _core->allArtists.empty() ? nil : ns(std::span<const std::string>(_core->allArtists));
}
- (BOOL)hasReplayGain { return _core->hasReplayGain; }
- (double)replayGain { return _core->replayGain; }
- (double)peakAmplitude { return _core->peakAmplitude; }
- (NSString *)audioQuality { return tidal::nsOrNil(_core->audioQuality); }
- (NSArray<NSString *> *)mediaTags { return listOrNil(_core->mediaTags); }
- (NSString *)isrc { return tidal::nsOrNil(_core->isrc); }
- (double)bpm { return _core->bpm; }
- (NSString *)key { return tidal::nsOrNil(_core->key); }
- (NSString *)keyScale { return tidal::nsOrNil(_core->keyScale); }
- (NSString *)copyright { return tidal::nsOrNil(_core->copyright); }
- (NSDate *)releaseDate { return tidal::nsDate(_core->releaseDate); }
- (NSInteger)totalTracks { return _core->totalTracks; }

@end

@implementation JLTidalAlbum {
    tidal::Shared<tidal::Album> _core;
}

- (instancetype)initWithCore:(tidal::Shared<tidal::Album>)core {
    self = [super init];
    if (self) _core = std::move(core);
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict {
    auto core = tidal::raising([&] { return sharedOrNull(tidal::readAlbum(tidal::jsonFrom(dict))); });
    return core ? [self initWithCore:std::move(core)] : nil;
}

- (const tidal::Shared<tidal::Album> &)core { return _core; }

- (NSString *)albumID { return ns(_core->id); }
- (NSString *)title { return ns(_core->title); }
- (NSString *)artist { return tidal::nsOrNil(_core->artist); }
- (NSString *)coverID { return tidal::nsOrNil(_core->coverId); }
- (NSInteger)numberOfTracks { return _core->numberOfTracks; }
- (NSInteger)duration { return _core->duration; }
- (NSString *)audioQuality { return tidal::nsOrNil(_core->audioQuality); }
- (NSDate *)releaseDate { return tidal::nsDate(_core->releaseDate); }

@end

@implementation JLTidalArtist {
    tidal::Shared<tidal::Artist> _core;
}

- (instancetype)initWithCore:(tidal::Shared<tidal::Artist>)core {
    self = [super init];
    if (self) _core = std::move(core);
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict {
    auto core = tidal::raising([&] { return sharedOrNull(tidal::readArtist(tidal::jsonFrom(dict))); });
    return core ? [self initWithCore:std::move(core)] : nil;
}

- (const tidal::Shared<tidal::Artist> &)core { return _core; }

- (NSString *)artistID { return ns(_core->id); }
- (NSString *)name { return ns(_core->name); }
- (NSString *)pictureID { return tidal::nsOrNil(_core->pictureId); }

@end

@implementation JLTidalPlaylist {
    tidal::Shared<tidal::Playlist> _core;
}

- (instancetype)initWithCore:(tidal::Shared<tidal::Playlist>)core {
    self = [super init];
    if (self) _core = std::move(core);
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict {
    auto core = tidal::raising([&] { return sharedOrNull(tidal::readPlaylist(tidal::jsonFrom(dict))); });
    return core ? [self initWithCore:std::move(core)] : nil;
}

- (const tidal::Shared<tidal::Playlist> &)core { return _core; }

- (NSString *)playlistUUID { return ns(_core->uuid); }
- (NSString *)title { return ns(_core->title); }
- (NSString *)playlistDescription { return tidal::nsOrNil(_core->description); }
- (NSInteger)numberOfTracks { return _core->numberOfTracks; }
- (NSInteger)duration { return _core->duration; }
- (NSString *)coverID { return tidal::nsOrNil(_core->coverId); }
- (NSDate *)lastUpdated { return tidal::nsDate(_core->lastUpdated); }

@end

@implementation JLTidalPlaylistFolder

- (instancetype)initWithFolderID:(NSString *)folderID name:(NSString *)name {
    self = [super init];
    if (self) {
        _folderID = [folderID copy];
        _name = [name copy];
        _subfolders = [NSMutableArray array];
        _playlistUUIDs = [NSMutableArray array];
    }
    return self;
}

- (instancetype)initWithCore:(const tidal::PlaylistFolder &)folder {
    return [self initWithFolderID:ns(folder.id) name:ns(folder.name)];
}

@end

@implementation JLTidalPlaybackInfo {
    tidal::Shared<tidal::PlaybackInfo> _core;
}

- (instancetype)initWithCore:(tidal::Shared<tidal::PlaybackInfo>)core {
    self = [super init];
    if (self) _core = std::move(core);
    return self;
}

- (instancetype)initWithDictionary:(NSDictionary *)dict
                           trackID:(NSString *)trackID
                   requestedQuality:(JLTidalQuality)requestedQuality {
    return [self initWithCore:std::make_shared<const tidal::PlaybackInfo>(tidal::raising([&] {
        return tidal::readPlaybackInfo(tidal::jsonFrom(dict), str(trackID), JLTidalCoreQuality(requestedQuality));
    }))];
}

- (const tidal::Shared<tidal::PlaybackInfo> &)core { return _core; }

- (NSString *)trackID { return ns(_core->trackId); }
- (NSURL *)streamURL { return urlOrNil(_core->streamUrl); }
- (NSString *)manifestMimeType { return tidal::nsOrNil(_core->manifestMimeType); }
- (NSString *)manifest { return tidal::nsOrNil(_core->manifest); }
- (JLTidalQuality)quality { return JLTidalQualityFromCore(_core->quality); }
- (NSInteger)bitDepth { return _core->bitDepth; }
- (NSInteger)sampleRate { return _core->sampleRate; }
- (NSString *)codec { return tidal::nsOrNil(_core->codec); }
- (BOOL)isDRMProtected { return _core->drmProtected; }
- (BOOL)hasReplayGain { return _core->hasReplayGain; }
- (double)trackReplayGain { return _core->trackReplayGain; }
- (double)trackPeakAmplitude { return _core->trackPeakAmplitude; }
- (BOOL)hasAlbumReplayGain { return _core->hasAlbumReplayGain; }
- (double)albumReplayGain { return _core->albumReplayGain; }
- (double)albumPeakAmplitude { return _core->albumPeakAmplitude; }
- (BOOL)isPreviewOnly { return _core->previewOnly; }
- (NSString *)previewReason { return tidal::nsOrNil(_core->previewReason); }
- (NSString *)dashMediaTemplate { return tidal::nsOrNil(_core->dashMediaTemplate); }
- (NSInteger)dashSegmentCount { return _core->dashSegmentCount; }
- (int64_t)dashTotalDuration { return _core->dashTotalDuration; }
- (NSInteger)dashTimescale { return _core->dashTimescale; }
- (NSString *)rawDASHManifest { return tidal::nsOrNil(_core->rawDashManifest); }
- (NSString *)qualityDescription { return ns(_core->qualityDescription()); }

@end

NSArray<JLTidalTrack *> *JLTidalTracks(const tidal::ListOf<tidal::Track> &tracks) { return facades<JLTidalTrack>(tracks); }
NSArray<JLTidalAlbum *> *JLTidalAlbums(const tidal::ListOf<tidal::Album> &albums) { return facades<JLTidalAlbum>(albums); }
NSArray<JLTidalArtist *> *JLTidalArtists(const tidal::ListOf<tidal::Artist> &artists) { return facades<JLTidalArtist>(artists); }
NSArray<JLTidalPlaylist *> *JLTidalPlaylists(const tidal::ListOf<tidal::Playlist> &playlists) {
    return facades<JLTidalPlaylist>(playlists);
}
