//
//  SVArtistLibrary.mm
//  foo_jl_shellvanced_mac
//

#import "SVArtistLibrary.h"
#include <atomic>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <unordered_map>
#include <vector>

#include "ArtistIndexCore.h"
#include "LabelCore.h"
#include "../../../../shared/jl_remote_albums_api.h"   // after the SDK include

NSNotificationName const SVArtistLibraryDidChangeNotification = @"SVArtistLibraryDidChangeNotification";

namespace {

// Immutable result of one rebuild; published on the main thread.
struct Snapshot {
    std::vector<artistindex::ArtistEntry> entries;
    std::unordered_map<std::string, size_t> byKey;
    metadb_handle_list handles;
    std::vector<std::string> handleAlbums;  // parallel to handles
    std::vector<std::string> handleDates;   // parallel to handles
    std::vector<int> handleDiscs, handleTracks;   // parallel to handles (0 = unknown)
    size_t localCount = 0;                  // handles [0, localCount) are library items, the rest streamed-only tracks
    std::map<std::string, artistindex::CoArtistInfo> coArtists;
    std::set<std::string> songArtistKeys;   // keys of every credited song artist
};

// A streamed-only song of the Bandcamp component (local = NO), taken on the main thread.
struct RemoteRow {
    std::string path, albumArtist, artist, album, year;
    int track = 0;
};

std::string Str(id v) { return [v isKindOfClass:[NSString class]] ? std::string([(NSString *)v UTF8String] ?: "") : std::string(); }

// Album artist, artist, album and year come from the dictionaries (an album's title, artist and year are the
// local album's when it matched, so a matched album folds into the library's). Local songs are already library items.
std::vector<RemoteRow> RemoteRows() {
    std::vector<RemoteRow> rows;
    for (NSDictionary *album in jl_remote_albums_list()) {
        if (![album isKindOfClass:[NSDictionary class]] || ![album[@"tracks"] isKindOfClass:[NSArray class]]) continue;
        const std::string albumArtist = Str(album[@"artist"]), title = Str(album[@"title"]), year = Str(album[@"year"]);
        for (NSDictionary *track in album[@"tracks"]) {
            if (![track isKindOfClass:[NSDictionary class]]) continue;
            if ([track[@"local"] respondsToSelector:@selector(boolValue)] && [track[@"local"] boolValue]) continue;
            std::string path = Str(track[@"path"]);
            if (path.empty()) continue;
            std::string artist = Str(track[@"artist"]);
            RemoteRow row{path, albumArtist, artist.empty() ? albumArtist : artist, title, year};
            if ([track[@"number"] respondsToSelector:@selector(intValue)]) row.track = [track[@"number"] intValue];
            rows.push_back(row);
        }
    }
    return rows;
}

// What the Bandcamp purchases and the wishlist say about labels. Main thread.
std::shared_ptr<const labelcore::Lookup> Labels() {
    auto out = std::make_shared<labelcore::Lookup>();
    for (NSArray *list in @[jl_remote_albums_list(), jl_remote_wishlist_list()]) {
        for (NSDictionary *album in list) {
            if (![album isKindOfClass:[NSDictionary class]]) continue;
            std::vector<std::string> paths;
            if ([album[@"tracks"] isKindOfClass:[NSArray class]])
                for (NSDictionary *t in album[@"tracks"])
                    if ([t isKindOfClass:[NSDictionary class]]) paths.push_back(Str(t[@"path"]));
            out->add(Str(album[@"seller"]), Str(album[@"sellerUrl"]), paths);
        }
    }
    return out;
}

NSString *NS(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

}  // namespace

@class SVArtistLibrary;
static void SVArtistLibraryScheduleRebuild(SVArtistLibrary *lib);

// Receives library change notifications (main thread) and forwards to the singleton.
namespace {
class SVLibraryListener : public library_callback_dynamic_impl_base {
public:
    explicit SVLibraryListener(SVArtistLibrary *owner) : m_owner(owner) {}
    void on_items_added(metadb_handle_list_cref) override { SVArtistLibraryScheduleRebuild(m_owner); }
    void on_items_removed(metadb_handle_list_cref) override { SVArtistLibraryScheduleRebuild(m_owner); }
    void on_items_modified(metadb_handle_list_cref) override {
        if (library_callback::is_modified_from_hook()) return;  // display hooks cannot change artist names
        SVArtistLibraryScheduleRebuild(m_owner);
    }
private:
    __unsafe_unretained SVArtistLibrary *m_owner;  // singleton, never deallocated
};
}  // namespace

@implementation SVArtistLibrary {
    std::shared_ptr<const Snapshot> _snapshot;
    std::unique_ptr<SVLibraryListener> _listener;
    NSArray<NSString *> *_names;
    NSSet<NSString *> *_songArtistKeys;
    NSUInteger _generation;  // debounce token
    std::atomic<NSUInteger> _buildSerial;  // discards stale builds; read from the build queue
    dispatch_queue_t _buildQueue;
}

+ (instancetype)shared {
    static SVArtistLibrary *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[SVArtistLibrary alloc] init];
        [instance start];
    });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _names = @[];
        _songArtistKeys = [NSSet set];
        _snapshot = std::make_shared<const Snapshot>();
        _buildQueue = dispatch_queue_create("foo_jl_shellvanced.artistindex", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)start {
    _listener = std::make_unique<SVLibraryListener>(self);
    // The service posts this whenever its albums change; rebuilding does not call back into it.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(remoteAlbumsDidChange:)
                                                 name:JL_REMOTE_ALBUMS_CHANGED_NOTIFICATION object:nil];
    // The wishlist only names labels; its songs never enter the index.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(remoteAlbumsDidChange:)
                                                 name:JL_REMOTE_WISHLIST_CHANGED_NOTIFICATION object:nil];
    [self rebuildNow];
}

- (void)remoteAlbumsDidChange:(NSNotification *)note { [self scheduleRebuild]; }

- (NSArray<NSString *> *)artistNames { return _names; }

- (NSSet<NSString *> *)songArtistKeys { return _songArtistKeys; }

#pragma mark - Rebuild

- (void)scheduleRebuild {
    NSUInteger gen = ++_generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gen == self->_generation) [self rebuildNow];
    });
}

- (void)rebuildNow {
    metadb_handle_list all;
    try {
        library_manager::get()->get_all_items(all);
    } catch (...) {
        return;
    }
    // Main thread, together with the library items: the service's calls are main thread only.
    // The streamed rows wait until the library has loaded: "there are artists" must keep meaning "the library is loaded".
    bool libraryReady = true;
    try {
        service_ptr_t<library_manager_v4> v4;
        if (library_manager::get()->service_query_t(v4)) libraryReady = v4->is_initialized();
    } catch (...) {}
    std::vector<RemoteRow> remote;
    if (libraryReady) { try { remote = RemoteRows(); } catch (...) {} }
    else [self scheduleRebuild];   // look again (also covers an empty library, which raises no callback)
    std::shared_ptr<const labelcore::Lookup> labels = std::make_shared<labelcore::Lookup>();
    try { labels = Labels(); } catch (...) {}
    const NSUInteger serial = ++_buildSerial;
    std::atomic<NSUInteger> *latest = &_buildSerial;  // singleton lives forever

    dispatch_async(_buildQueue, ^{
        if (latest->load() != serial) return;  // superseded while queued: skip the work
        auto snap = std::make_shared<Snapshot>();
        snap->handles = all;
        snap->localCount = all.get_count();
        std::vector<RemoteRow> usable;   // remote rows that got a handle
        try {
            auto db = metadb::get();
            usable.reserve(remote.size());
            for (const RemoteRow &r : remote) {
                metadb_handle_ptr h = db->handle_create(r.path.c_str(), 0);
                if (h.is_empty()) continue;   // rows and handles stay parallel
                snap->handles.add_item(h);
                usable.push_back(r);
            }
        } catch (...) {
            return;
        }
        try {
            // \x01 separates fields (never occurs in tags).
            auto script = titleformat_compiler::get()->compile_force(
                "%album artist%$char(1)%artist%$char(1)%album%$char(1)%date%$char(1)%discnumber%$char(1)%tracknumber%"
                "$char(1)[%comment%]$char(1)[%label%]$char(1)[%publisher%]");
            std::vector<artistindex::TrackRow> rows;
            const size_t n = all.get_count();
            rows.reserve(n + usable.size());
            snap->handleAlbums.reserve(n);
            snap->handleDates.reserve(n);
            snap->handleDiscs.reserve(n + usable.size());
            snap->handleTracks.reserve(n + usable.size());
            pfc::string8 out;
            for (size_t i = 0; i < n; i++) {
                out.reset();
                all[i]->format_title(nullptr, out, script, nullptr);
                std::string parts[9];
                size_t field = 0;
                for (const char *p = out.c_str(); *p; p++) {
                    if (*p == '\x01') { if (++field > 8) break; }
                    else parts[field].push_back(*p);
                }
                rows.push_back({parts[0], parts[1], parts[2], parts[3], i, false,
                                labels->labelFor(all[i]->get_path(), parts[6], parts[7], parts[8])});
                snap->handleAlbums.push_back(parts[2]);
                snap->handleDates.push_back(parts[3]);
                snap->handleDiscs.push_back(atoi(parts[4].c_str()));
                snap->handleTracks.push_back(atoi(parts[5].c_str()));
            }
            for (size_t j = 0; j < usable.size(); j++) {
                const RemoteRow &r = usable[j];
                rows.push_back({r.albumArtist, r.artist, r.album, r.year, n + j, true, labels->labelFor(r.path, "", "", "")});
                snap->handleAlbums.push_back(r.album);
                snap->handleDates.push_back(r.year);
                snap->handleDiscs.push_back(0);
                snap->handleTracks.push_back(r.track);
            }
            snap->entries = artistindex::buildIndex(rows);
            snap->coArtists = artistindex::buildCoArtists(rows);
            for (const artistindex::TrackRow &r : rows) {
                if (artistnames::isVariousArtists(r.artist)) continue;
                for (const std::string &part : artistnames::splitArtists(r.artist)) {
                    const std::string k = artistnames::artistKey(part);
                    if (!k.empty()) snap->songArtistKeys.insert(k);
                }
            }
            for (size_t i = 0; i < snap->entries.size(); i++) snap->byKey[snap->entries[i].key] = i;
        } catch (...) {
            return;
        }

        NSMutableArray<NSString *> *names = [NSMutableArray arrayWithCapacity:snap->entries.size()];
        for (const auto &e : snap->entries) [names addObject:NS(e.name)];

        NSMutableSet<NSString *> *credited = [NSMutableSet setWithCapacity:snap->songArtistKeys.size()];
        for (const auto &k : snap->songArtistKeys) [credited addObject:NS(k)];

        dispatch_async(dispatch_get_main_queue(), ^{
            if (serial != self->_buildSerial.load()) return;  // a newer build superseded this one
            self->_snapshot = snap;
            self->_names = names;
            self->_songArtistKeys = credited;
            [[NSNotificationCenter defaultCenter] postNotificationName:SVArtistLibraryDidChangeNotification
                                                                object:self];
        });
    });
}

#pragma mark - Queries

- (const artistindex::ArtistEntry *)entryForName:(NSString *)name {
    if (name.length == 0) return nullptr;
    auto key = artistnames::artistKey(std::string(name.UTF8String));
    auto it = _snapshot->byKey.find(key);
    return it == _snapshot->byKey.end() ? nullptr : &_snapshot->entries[it->second];
}

- (metadb_handle_list)handlesForArtist:(NSString *)name {
    metadb_handle_list out;
    const auto *e = [self entryForName:name];
    if (!e) return out;
    bool anyStreamed = false;
    for (size_t idx : e->trackIndices) {
        if (idx >= _snapshot->localCount) anyStreamed = true;
        out.add_item(_snapshot->handles[idx]);
    }
    if (anyStreamed) {
        // Library and streamed songs sorted together, so a partly streamed album stays in one piece.
        std::vector<artistindex::SongOrderRow> rows;
        rows.reserve(e->trackIndices.size());
        for (size_t idx : e->trackIndices)
            rows.push_back({_snapshot->handleDates[idx], _snapshot->handleAlbums[idx],
                            _snapshot->handleDiscs[idx], _snapshot->handleTracks[idx]});
        metadb_handle_list sorted;
        for (size_t i : artistindex::artistSongOrder(rows)) sorted.add_item(out[i]);
        return sorted;
    }
    try {
        static titleformat_object::ptr sorter;
        if (sorter.is_empty())
            titleformat_compiler::get()->compile_force(sorter, "%date%|%album%|%discnumber%|%tracknumber%");
        metadb_handle_list_helper::sort_by_format(out, sorter, nullptr);
    } catch (...) {}
    return out;
}

- (NSString *)listedNameForArtist:(NSString *)name {
    const auto *e = [self entryForName:name];
    return e ? NS(e->name) : nil;
}

- (NSUInteger)albumCountForArtist:(NSString *)name {
    const auto *e = [self entryForName:name];
    return e ? e->ownedAlbums.size() + e->appearsOnAlbums.size() : 0;
}

- (NSUInteger)trackCountForArtist:(NSString *)name {
    const auto *e = [self entryForName:name];
    return e ? e->trackIndices.size() : 0;
}

- (NSArray<NSString *> *)albumTitlesForArtist:(NSString *)name {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    const auto *e = [self entryForName:name];
    if (!e) return titles;
    for (const auto &a : e->ownedAlbums) [titles addObject:NS(a)];
    for (const auto &a : e->appearsOnAlbums) [titles addObject:NS(a)];
    return titles;
}

- (NSArray<NSString *> *)userTitlesForArtist:(NSString *)name {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    const auto *e = [self entryForName:name];
    if (!e) return titles;
    for (const auto &a : e->ownedAlbums) [titles addObject:NS(a)];
    for (const auto &a : e->appearsOnAlbums) [titles addObject:NS(a)];
    try {
        auto script = titleformat_compiler::get()->compile_force("%title%");
        pfc::string8 out;
        for (size_t idx : e->trackIndices) {
            if (idx >= _snapshot->localCount) continue;   // streamed songs: no tag lookups, nothing leaves the Mac
            out.reset();
            _snapshot->handles[idx]->format_title(nullptr, out, script, nullptr);
            if (out.length()) [titles addObject:[NSString stringWithUTF8String:out.c_str()] ?: @""];
        }
    } catch (...) {}
    return titles;
}

- (NSArray<NSString *> *)coArtistKeysForArtist:(NSString *)name {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    const auto *e = [self entryForName:name];
    if (!e) return out;
    auto it = _snapshot->coArtists.find(e->key);
    if (it == _snapshot->coArtists.end()) return out;
    for (const auto &k : it->second.keys) [out addObject:NS(k)];
    return out;
}

- (NSArray<NSString *> *)collabStringsForArtist:(NSString *)name {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    const auto *e = [self entryForName:name];
    if (!e) return out;
    auto it = _snapshot->coArtists.find(e->key);
    if (it == _snapshot->coArtists.end()) return out;
    for (const auto &s : it->second.collabStrings) [out addObject:NS(s)];
    return out;
}

- (metadb_handle_list)coverProbeHandlesForArtist:(NSString *)name {
    metadb_handle_list out;
    const auto *e = [self entryForName:name];
    if (!e) return out;
    std::vector<artistindex::CoverProbeRow> rows;
    rows.reserve(e->trackIndices.size());
    // Local songs first; streamed songs only when the artist has none. The cover is only displayed
    // (album art service, nothing is sent anywhere); photo services never see these handles' tags.
    for (size_t idx : e->trackIndices)
        if (idx < _snapshot->localCount) rows.push_back({_snapshot->handleAlbums[idx], _snapshot->handleDates[idx], idx});
    if (rows.empty())
        for (size_t idx : e->trackIndices) rows.push_back({_snapshot->handleAlbums[idx], _snapshot->handleDates[idx], idx});
    for (size_t idx : artistindex::coverProbeOrder(rows, 6)) out.add_item(_snapshot->handles[idx]);
    return out;
}

- (metadb_handle_ptr)representativeHandleForArtist:(NSString *)name {
    const auto *e = [self entryForName:name];
    if (!e || e->newestAlbum.empty()) return metadb_handle_ptr();
    for (size_t idx : e->trackIndices)
        if (idx < _snapshot->localCount && _snapshot->handleAlbums[idx] == e->newestAlbum) return _snapshot->handles[idx];
    return metadb_handle_ptr();
}

@end

static void SVArtistLibraryScheduleRebuild(SVArtistLibrary *lib) { [lib scheduleRebuild]; }
