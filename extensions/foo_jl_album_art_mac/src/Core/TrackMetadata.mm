//
//  TrackMetadata.mm
//  foo_jl_album_art_mac
//
//  TrackInfo's Objective-C side (Foundation-only)
//

#import "TrackMetadata.h"
#include "Bridge.h"

@implementation TrackMetadata {
    jl::album_art::TrackInfo _info;
}

- (instancetype)initWithInfo:(jl::album_art::TrackInfo)info {
    self = [super init];
    if (self) {
        _info = std::move(info);
        // Once: NSURL asks the disk whether the path is a folder
        _fileURL = _info.file ? [NSURL fileURLWithPath:jl::ns(*_info.file)] : nil;
        _folderURL = [_fileURL URLByDeletingLastPathComponent];
    }
    return self;
}

- (instancetype)initWithArtist:(NSString *)artist
                   albumArtist:(NSString *)albumArtist
                         album:(NSString *)album
                         title:(NSString *)title
          musicBrainzReleaseID:(nullable NSString *)mbReleaseID
     musicBrainzReleaseGroupID:(nullable NSString *)mbReleaseGroupID
              discogsReleaseID:(nullable NSString *)discogsReleaseID
                     trackPath:(nullable NSString *)trackPath {
    return [self initWithInfo:jl::album_art::completed({.artist = jl::str(artist),
                                                        .albumArtist = jl::str(albumArtist),
                                                        .album = jl::str(album),
                                                        .title = jl::str(title),
                                                        .releaseId = jl::optStr(mbReleaseID),
                                                        .releaseGroupId = jl::optStr(mbReleaseGroupID),
                                                        .discogsReleaseId = jl::optStr(discogsReleaseID)},
                                                       jl::str(trackPath))];
}

+ (nullable NSURL *)fileURLFromFB2KPath:(nullable NSString *)path {
    const auto file = jl::album_art::localFile(jl::str(path));
    return file ? [NSURL fileURLWithPath:jl::ns(*file)] : nil;
}

static NSString *_Nullable OptionalString(const std::optional<std::string> &s) { return s ? jl::ns(*s) : nil; }

- (const jl::album_art::TrackInfo &)info { return _info; }
- (NSString *)artist { return jl::ns(_info.artist); }
- (NSString *)albumArtist { return jl::ns(_info.albumArtist); }
- (NSString *)album { return jl::ns(_info.album); }
- (NSString *)title { return jl::ns(_info.title); }
- (NSString *)musicBrainzReleaseID { return OptionalString(_info.releaseId); }
- (NSString *)musicBrainzReleaseGroupID { return OptionalString(_info.releaseGroupId); }
- (NSString *)discogsReleaseID { return OptionalString(_info.discogsReleaseId); }
- (BOOL)isSearchable { return _info.searchable(); }
- (BOOL)hasMusicBrainzIDs { return _info.hasMusicBrainzIds(); }

- (NSString *)description {
    return [NSString stringWithFormat:@"<TrackMetadata: %@ - %@ [MBID: %@]>",
            self.albumArtist, self.album,
            self.musicBrainzReleaseID ?: @"none"];
}

@end
