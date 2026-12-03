//
//  BCResolver.mm
//

#import "BCResolver.h"
#import "BCCatalogue.h"
#include "../Core/ResolverCore.h"
#include "../fb2k_sdk.h"

#include <atomic>
#include <unordered_map>

NSNotificationName const BCResolverDidChangeNotification = @"fb2k.remoteAlbumsDidChange";

static const NSTimeInterval kRematchDelay = 2;

namespace {

std::string Str(NSString *s) { return s ? std::string(s.UTF8String ?: "") : std::string(); }
NSString *NS(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

std::vector<bcresolve::RemoteAlbum> RemoteAlbumsFrom(NSArray<BCAlbum *> *albums) {
    std::vector<bcresolve::RemoteAlbum> out;
    out.reserve(albums.count);
    for (BCAlbum *a in albums) {
        bcresolve::RemoteAlbum r;
        r.id = Str(a.albumId); r.title = Str(a.title); r.artist = Str(a.artist);
        r.year = Str(a.year); r.genre = Str(a.genre);
        for (BCSong *s in a.songs) {
            bcresolve::RemoteSong rs;
            rs.path = Str(s.path); rs.title = Str(s.title); rs.artist = Str(s.artist);
            rs.number = (int)s.number; rs.duration = s.duration;
            r.songs.push_back(std::move(rs));
        }
        out.push_back(std::move(r));
    }
    return out;
}

// Groups the handles as AlbumViewVanced does: "%album%||%date%", several artists make
// "Various Artists". Runs in the background.
std::vector<bcresolve::LocalAlbum> GroupLocal(const std::vector<metadb_handle_ptr> &handles) {
    titleformat_object_ptr groupFmt, titleFmt, albumArtistFmt, artistFmt, albumFmt, yearFmt, trackFmt;
    auto compiler = titleformat_compiler::get();
    compiler->compile_safe_ex(groupFmt, "%album%||%date%");
    compiler->compile_safe_ex(titleFmt, "%title%");
    compiler->compile_safe_ex(albumArtistFmt, "%album artist%");
    compiler->compile_safe_ex(artistFmt, "%artist%");
    compiler->compile_safe_ex(albumFmt, "%album%");
    compiler->compile_safe_ex(yearFmt, "%date%");
    compiler->compile_safe_ex(trackFmt, "%tracknumber%");

    std::vector<bcresolve::LocalAlbum> albums;
    std::vector<std::vector<std::string>> artistSets;
    std::unordered_map<std::string, size_t> index;

    for (const metadb_handle_ptr &h : handles) {
        pfc::string8 group, title, albumArtist, artist, album, year, track;
        h->format_title(nullptr, group, groupFmt, nullptr);
        h->format_title(nullptr, title, titleFmt, nullptr);
        h->format_title(nullptr, albumArtist, albumArtistFmt, nullptr);
        h->format_title(nullptr, artist, artistFmt, nullptr);
        h->format_title(nullptr, album, albumFmt, nullptr);
        h->format_title(nullptr, year, yearFmt, nullptr);
        h->format_title(nullptr, track, trackFmt, nullptr);

        auto it = index.find(group.c_str());
        if (it == index.end()) {
            it = index.emplace(group.c_str(), albums.size()).first;
            bcresolve::LocalAlbum a;
            a.title = album.c_str(); a.artist = albumArtist.c_str(); a.year = year.c_str();
            albums.push_back(std::move(a));
            artistSets.emplace_back();
        }
        auto &set = artistSets[it->second];
        if (std::find(set.begin(), set.end(), albumArtist.c_str()) == set.end()) set.push_back(albumArtist.c_str());

        bcresolve::LocalSong s;
        s.path = h->get_path();
        s.subsong = (int)h->get_subsong_index();
        s.song.title = title.c_str(); s.song.artist = artist.c_str();
        s.song.number = atoi(track.c_str());
        const double len = h->get_length();
        s.song.duration = len > 0 ? len : 0;
        albums[it->second].songs.push_back(std::move(s));
    }
    for (size_t i = 0; i < albums.size(); i++)
        if (artistSets[i].size() > 1) albums[i].artist = "Various Artists";
    return albums;
}

NSArray<NSDictionary *> *DictionariesFrom(const std::vector<bcresolve::Published> &albums) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:albums.size()];
    for (const bcresolve::Published &a : albums) {
        NSMutableArray *tracks = [NSMutableArray arrayWithCapacity:a.tracks.size()];
        for (const bcresolve::Track &t : a.tracks) {
            [tracks addObject:@{
                @"path": NS(t.path), @"title": NS(t.title), @"artist": NS(t.artist),
                @"duration": @(t.duration), @"number": @(t.number), @"local": @(t.local),
            }];
        }
        [out addObject:@{
            @"id": NS(a.id), @"title": NS(a.title), @"artist": NS(a.artist), @"year": NS(a.year),
            @"genre": NS(a.genre), @"matched": @(a.matched), @"tracks": tracks,
        }];
    }
    return out;
}

}  // namespace

@implementation BCResolver {
    NSArray<NSDictionary *> *_albums;     // main thread
    NSString *_publishedStatus;           // the status text at the last publication
    NSUInteger _timerToken;               // main thread; a newer library change replaces the timer
    uint64_t _generation;                 // main thread; the latest run wins
    std::atomic<uint64_t> _liveGeneration;  // the same, readable by the background run
    BOOL _started, _shutdown;
    dispatch_queue_t _work;
}

+ (instancetype)shared {
    static BCResolver *r;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ r = [[BCResolver alloc] init]; });
    return r;
}

- (instancetype)init {
    if ((self = [super init])) {
        _albums = @[];
        _publishedStatus = @"";
        _liveGeneration = 0;
        _work = dispatch_queue_create("foo_jl_bandcamp.resolver", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (NSArray<NSDictionary *> *)albums { return _albums; }
- (NSString *)statusText { return BCCatalogue.shared.statusText; }

- (void)start {
    if (_started || _shutdown) return;
    _started = YES;
    // A catalogue refresh posts this after every change. Never refresh from here: that would loop.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(catalogueChanged:)
                                               name:BCCatalogueDidChangeNotification object:nil];
    [self libraryChanged];
}

- (void)shutdown {
    _shutdown = YES;
    _timerToken++;
    _generation++;
    _liveGeneration = _generation;
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)catalogueChanged:(NSNotification *)note {
    [self rematch];
}

- (void)libraryChanged {
    if (_shutdown) return;
    const NSUInteger token = ++_timerToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRematchDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (self->_shutdown || token != self->_timerToken) return;
        [self rematch];
    });
}

// Main thread.
- (void)rematch {
    if (_shutdown) return;
    _timerToken++;   // a pending timer is no longer needed
    const uint64_t generation = ++_generation;
    _liveGeneration = generation;

    std::vector<bcresolve::RemoteAlbum> remotes = RemoteAlbumsFrom(BCCatalogue.shared.albums);
    if (remotes.empty()) {   // nothing to match: no need to read the library
        [self finishGeneration:generation albums:@[]];
        return;
    }

    std::vector<metadb_handle_ptr> handles;
    try {
        metadb_handle_list all;
        library_manager::get()->get_all_items(all);
        handles.reserve(all.get_count());
        for (size_t i = 0; i < all.get_count(); i++) {
            // Only library items count; streams and other schemes never match.
            if (bcresolve::isLocalPath(all[i]->get_path())) handles.push_back(all[i]);
        }
    } catch (...) {
        handles.clear();
    }

    dispatch_async(_work, ^{
        @autoreleasepool {
            if (self->_liveGeneration.load() != generation) return;   // superseded
            std::vector<bcresolve::LocalAlbum> locals = GroupLocal(handles);
            if (self->_liveGeneration.load() != generation) return;
            NSArray<NSDictionary *> *albums = DictionariesFrom(bcresolve::resolve(remotes, locals));
            dispatch_async(dispatch_get_main_queue(), ^{
                [self finishGeneration:generation albums:albums];
            });
        }
    });
}

// Main thread. Publishes only when the albums or the status text changed.
- (void)finishGeneration:(uint64_t)generation albums:(NSArray<NSDictionary *> *)albums {
    if (_shutdown || generation != _generation) return;
    NSString *status = self.statusText;
    if ([albums isEqualToArray:_albums] && [status isEqualToString:_publishedStatus]) return;
    _albums = albums;
    _publishedStatus = status;
    [NSNotificationCenter.defaultCenter postNotificationName:BCResolverDidChangeNotification object:self];
}

@end
