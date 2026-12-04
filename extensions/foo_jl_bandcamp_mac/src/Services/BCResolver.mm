//
//  BCResolver.mm
//

#import "BCResolver.h"
#import "BCCatalogue.h"
#import "BCWishlist.h"
#import "BCLabels.h"
#include "../Core/LabelCore.h"
#include "../Core/ResolverCore.h"
#include "../fb2k_sdk.h"

#include <atomic>
#include <functional>
#include <unordered_map>
#include <unordered_set>

NSNotificationName const BCResolverDidChangeNotification = @"fb2k.remoteAlbumsDidChange";
NSNotificationName const BCResolverWishlistDidChangeNotification = @"fb2k.remoteWishlistDidChange";

static const NSTimeInterval kRematchDelay = 2;

namespace {

std::string Str(NSString *s) { return s ? std::string(s.UTF8String ?: "") : std::string(); }
NSString *NS(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

// `merge`: the purchases keep both copies of a double purchase, which are shown once; wishlist items are
// never merged.
std::vector<bcresolve::RemoteAlbum> RemoteAlbumsFrom(NSArray<BCAlbum *> *albums, bool merge) {
    std::vector<bcresolve::RemoteAlbum> out;
    out.reserve(albums.count);
    for (BCAlbum *a in albums) {
        bcresolve::RemoteAlbum r;
        r.id = Str(a.albumId); r.title = Str(a.title); r.artist = Str(a.artist);
        r.url = Str(a.pageURL); r.seller = Str(a.labelName);
        r.matchArtist = Str(a.rawArtist);   // the library is matched with the album artist as sent
        if (![a.title isEqualToString:a.rawTitle]) r.corrections++;
        if (![a.artist isEqualToString:a.rawArtist]) r.corrections++;
        r.year = Str(a.year); r.genre = Str(a.genre);
        for (BCSong *s in a.songs) {
            bcresolve::RemoteSong rs;
            rs.path = Str(s.path); rs.title = Str(s.title); rs.artist = Str(s.artist);
            rs.number = (int)s.number; rs.duration = s.duration;
            if (![s.title isEqualToString:s.rawTitle]) r.corrections++;
            if (![s.artist isEqualToString:s.rawArtist]) r.corrections++;
            r.songs.push_back(std::move(rs));
        }
        out.push_back(std::move(r));
    }
    return merge ? bcresolve::mergeDuplicates(out) : out;
}

// The local albums none of whose songs a purchase plays: a wishlist album never takes a local song or
// album from a purchase, and the purchases are matched exactly as without a wishlist.
std::vector<bcresolve::LocalAlbum> LocalsLeftAfter(const std::vector<bcresolve::LocalAlbum> &locals,
                                                   const std::vector<bcresolve::Published> &purchases) {
    std::unordered_set<std::string> used;
    for (const bcresolve::Published &p : purchases)
        for (const bcresolve::Track &t : p.tracks)
            if (t.local) used.insert(t.path);
    std::vector<bcresolve::LocalAlbum> left;
    left.reserve(locals.size());
    for (const bcresolve::LocalAlbum &a : locals) {
        bool taken = false;
        for (const bcresolve::LocalSong &s : a.songs) if (used.count(s.path)) { taken = true; break; }
        if (!taken) left.push_back(a);
    }
    return left;
}

// Groups the handles as AlbumViewVanced does: "%album%||%date%", several artists make
// "Various Artists". Every item is grouped, so the album values equal AlbumViewVanced's; only
// local files are kept as songs that can match. Runs in the background; empty when cancelled.
std::vector<bcresolve::LocalAlbum> GroupLocal(const std::vector<metadb_handle_ptr> &handles,
                                              const std::function<bool()> &cancelled) {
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
        if (cancelled()) return {};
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

        if (!bcresolve::isLocalPath(h->get_path())) continue;   // streams and other schemes never match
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
            @"genre": NS(a.genre), @"url": NS(a.url), @"seller": NS(a.seller), @"sellerUrl": NS(a.sellerUrl), @"matched": @(a.matched), @"tracks": tracks,
        }];
    }
    return out;
}

// Copies of the dictionaries with `sellerIsLabel` set from the label lookup (cheap: runs on the main thread).
NSArray<NSDictionary *> *WithLabelFlags(NSArray<NSDictionary *> *albums) {
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:albums.count];
    for (NSDictionary *d in albums) {
        NSString *host = [NSString stringWithUTF8String:bclabel::hostOf(Str(d[@"sellerUrl"])).c_str()] ?: @"";
        NSMutableDictionary *m = [d mutableCopy];
        m[@"sellerIsLabel"] = @([BCLabels.shared isLabelHost:host]);
        [out addObject:m];
    }
    return out;
}

}  // namespace

@implementation BCResolver {
    NSArray<NSDictionary *> *_albums;     // main thread
    NSArray<NSDictionary *> *_wishlistAlbums;   // main thread
    NSArray<BCAlbum *> *_matchedWishlist; // main thread; the wishlist the latest run was started with
    NSString *_publishedStatus;           // the status text at the last publication
    NSString *_publishedWishlistStatus;
    dispatch_source_t _timer;             // main thread; one timer, reset by every library change
    dispatch_group_t _running;            // the background run in flight, if any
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
        _wishlistAlbums = @[];
        _matchedWishlist = @[];
        _publishedStatus = @"";
        _publishedWishlistStatus = @"";
        _liveGeneration = 0;
        _running = dispatch_group_create();
        _work = dispatch_queue_create("foo_jl_bandcamp.resolver", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (NSArray<NSDictionary *> *)albums { return _albums; }
- (NSString *)statusText { return BCCatalogue.shared.statusText; }
- (NSArray<NSDictionary *> *)wishlistAlbums { return _wishlistAlbums; }
- (NSString *)wishlistStatusText { return BCWishlist.shared.statusText; }

- (void)start {
    if (_started || _shutdown) return;
    _started = YES;
    // A catalogue refresh posts this after every change. Never refresh from here: that would loop.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(catalogueChanged:)
                                               name:BCCatalogueDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(wishlistChanged:)
                                               name:BCWishlistDidChangeNotification object:nil];
    // Only re-flags the published albums: never starts a lookup, so it cannot loop.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(labelsChanged:)
                                               name:BCLabelsDidChangeNotification object:nil];
    [self libraryChanged];
}

- (void)shutdown {
    _shutdown = YES;
    if (_timer) { dispatch_source_cancel(_timer); _timer = nil; }
    _generation++;
    _liveGeneration = _generation;   // the running work stops at its next item
    [NSNotificationCenter.defaultCenter removeObserver:self];
    // Wait briefly for it so it doesn't touch the library while foobar2000 shuts down; never hang.
    dispatch_group_wait(_running, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)));
}

- (void)catalogueChanged:(NSNotification *)note {
    [self rematch];
}

// Main thread. Only a changed status text needs no new match.
- (void)wishlistChanged:(NSNotification *)note {
    if (_shutdown) return;
    if ([BCWishlist.shared.albums isEqualToArray:_matchedWishlist]) {   // the same album objects
        [self publishWishlistStatusIfChanged];
        return;
    }
    [self rematch];
}

// Main thread. A label answer arrived: publishes the lists whose flags changed.
- (void)labelsChanged:(NSNotification *)note {
    if (_shutdown) return;
    [self publishPurchases:WithLabelFlags(_albums)];
    [self publishWishlist:WithLabelFlags(_wishlistAlbums)];
}

- (void)publishWishlistStatusIfChanged {
    NSString *status = self.wishlistStatusText;
    if ([status isEqualToString:_publishedWishlistStatus]) return;
    _publishedWishlistStatus = status;
    [NSNotificationCenter.defaultCenter postNotificationName:BCResolverWishlistDidChangeNotification object:self];
}

- (void)libraryChanged {
    if (_shutdown) return;
    if (!_timer) {
        _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        __weak BCResolver *weak = self;
        dispatch_source_set_event_handler(_timer, ^{ [weak rematch]; });
        dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRematchDelay * NSEC_PER_SEC)),
                                  DISPATCH_TIME_FOREVER, 100 * NSEC_PER_MSEC);
        dispatch_resume(_timer);
        return;
    }
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRematchDelay * NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER, 100 * NSEC_PER_MSEC);
}

// Main thread.
- (void)rematch {
    if (_shutdown) return;
    if (_timer) dispatch_source_set_timer(_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);   // disarm
    const uint64_t generation = ++_generation;
    _liveGeneration = generation;

    std::vector<bcresolve::RemoteAlbum> remotes = RemoteAlbumsFrom(BCCatalogue.shared.albums, true);
    NSArray<BCAlbum *> *wishlist = BCWishlist.shared.albums;
    _matchedWishlist = wishlist;
    std::vector<bcresolve::RemoteAlbum> wishRemotes = RemoteAlbumsFrom(wishlist, false);
    if (remotes.empty() && wishRemotes.empty()) {   // nothing to match: no need to read the library
        [self finishGeneration:generation albums:@[] wishlist:@[]];
        return;
    }
    // No purchases: nothing waits for the library match, the empty list shows at once and the wishlist follows.
    if (remotes.empty()) [self publishPurchases:@[]];

    std::vector<metadb_handle_ptr> handles;
    try {
        // The library loads in the background: an unfinished one would match nothing.
        library_manager_v4::ptr v4;
        if (library_manager_v4::tryGet(v4) && !v4->is_initialized()) {
            _generation++;
            _liveGeneration = _generation;
            [self libraryChanged];
            return;
        }
        metadb_handle_list all;
        library_manager::get()->get_all_items(all);
        handles.reserve(all.get_count());
        for (size_t i = 0; i < all.get_count(); i++) handles.push_back(all[i]);
    } catch (...) {
        handles.clear();
    }

    dispatch_group_async(_running, _work, ^{
        @autoreleasepool {
            auto cancelled = [self, generation]() { return self->_liveGeneration.load() != generation; };
            if (!cancelled()) {
                std::vector<bcresolve::LocalAlbum> locals = GroupLocal(handles, cancelled);
                if (!cancelled()) {
                    std::vector<bcresolve::Published> published =
                        remotes.empty() ? std::vector<bcresolve::Published>() : bcresolve::resolve(remotes, locals, cancelled);
                    if (!cancelled()) {
                        // The wishlist is matched with what the purchases left over.
                        std::vector<bcresolve::Published> wished;
                        if (!wishRemotes.empty())
                            wished = bcresolve::resolve(wishRemotes, LocalsLeftAfter(locals, published), cancelled);
                        if (!cancelled()) {
                            NSArray<NSDictionary *> *albums = DictionariesFrom(published);
                            NSArray<NSDictionary *> *wishAlbums = DictionariesFrom(wished);
                            dispatch_async(dispatch_get_main_queue(), ^{
                                [self finishGeneration:generation albums:albums wishlist:wishAlbums];
                            });
                        }
                    }
                }
            }
        }
    });
}

// Main thread. Publishes the purchases only when the albums or the status text changed.
- (void)publishPurchases:(NSArray<NSDictionary *> *)albums {
    NSString *status = self.statusText;
    if ([albums isEqualToArray:_albums] && [status isEqualToString:_publishedStatus]) return;
    _albums = albums;
    _publishedStatus = status;
    [NSNotificationCenter.defaultCenter postNotificationName:BCResolverDidChangeNotification object:self];
}

// Main thread. Publishes only when the albums or the status text changed.
- (void)finishGeneration:(uint64_t)generation albums:(NSArray<NSDictionary *> *)albums
               wishlist:(NSArray<NSDictionary *> *)wishlist {
    if (_shutdown || generation != _generation) return;
    [self publishPurchases:WithLabelFlags(albums)];
    [self publishWishlist:WithLabelFlags(wishlist)];
}

// Main thread. Publishes the wishlist only when the albums or the status text changed.
- (void)publishWishlist:(NSArray<NSDictionary *> *)wishlist {
    NSString *wishStatus = self.wishlistStatusText;
    if ([wishlist isEqualToArray:_wishlistAlbums] && [wishStatus isEqualToString:_publishedWishlistStatus]) return;
    _wishlistAlbums = wishlist;
    _publishedWishlistStatus = wishStatus;
    [NSNotificationCenter.defaultCenter postNotificationName:BCResolverWishlistDidChangeNotification object:self];
}

@end
