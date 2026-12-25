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

// Foundation drops one U+FEFF in front, and a tag may begin with one: a second one goes instead.
static NSString *Tag(const std::string &s) { return s.starts_with("\xEF\xBB\xBF") ? jl::ns("\xEF\xBB\xBF" + s) : jl::ns(s); }
static NSString *_Nullable OptionalTag(const std::optional<std::string> &s) { return s ? Tag(*s) : nil; }

- (const jl::album_art::TrackInfo &)info { return _info; }
- (NSString *)artist { return Tag(_info.artist); }
- (NSString *)albumArtist { return Tag(_info.albumArtist); }
- (NSString *)album { return Tag(_info.album); }
- (NSString *)title { return Tag(_info.title); }
- (NSString *)musicBrainzReleaseID { return OptionalTag(_info.releaseId); }
- (NSString *)musicBrainzReleaseGroupID { return OptionalTag(_info.releaseGroupId); }
- (NSString *)discogsReleaseID { return OptionalTag(_info.discogsReleaseId); }
- (BOOL)isSearchable { return _info.searchable(); }
- (BOOL)hasMusicBrainzIDs { return _info.hasMusicBrainzIds(); }

- (NSString *)description {
    return [NSString stringWithFormat:@"<TrackMetadata: %@ - %@ [MBID: %@]>",
            self.albumArtist, self.album,
            self.musicBrainzReleaseID ?: @"none"];
}

@end
