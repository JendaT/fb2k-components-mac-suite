//
//  BCCatalogue.mm
//

#import "BCCatalogue.h"
#import "BCFileInfo.h"
#import "../API/BCClient.h"
#import "../API/BCCredentials.h"
#include "../fb2k_sdk.h"

NSNotificationName const BCCatalogueDidChangeNotification = @"BCCatalogueDidChangeNotification";

static NSString *const kTextNoLogin = @"Add your Bandcamp login in Preferences > Tools > Bandcamp";
static NSString *const kTextLoading = @"Loading your Bandcamp collection…";
static NSString *const kTextBadLogin = @"Bandcamp didn't accept the login";
static NSString *const kTextOffline = @"Can't reach Bandcamp";
static const NSUInteger kListPage = 500;
static const NSUInteger kMaxListPages = 20;
static const NSUInteger kSaveEvery = 10;
static const NSTimeInterval kStartupDelay = 5;

#pragma mark - Persistence helpers

static NSURL *CatalogueFileURL(void) {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                       inDomains:NSUserDomainMask].firstObject;
    return [[base URLByAppendingPathComponent:@"foo_jl_bandcamp" isDirectory:YES]
            URLByAppendingPathComponent:@"catalogue.json"];
}

static NSDictionary *SongDict(BCSong *s) {
    return @{ @"id": s.songId, @"title": s.title, @"artist": s.artist, @"album": s.album,
              @"albumArtist": s.albumArtist, @"coverArt": s.coverArt, @"genre": s.genre,
              @"year": s.year, @"number": @(s.number), @"duration": @(s.duration), @"size": @(s.size) };
}

static NSDictionary *AlbumDict(BCAlbum *a) {
    NSMutableArray *songs = [NSMutableArray arrayWithCapacity:a.songs.count];
    for (BCSong *s in a.songs) [songs addObject:SongDict(s)];
    return @{ @"id": a.albumId, @"title": a.title, @"artist": a.artist, @"coverArt": a.coverArt,
              @"genre": a.genre, @"year": a.year, @"created": a.created,
              @"songCount": @(a.songCount), @"songs": songs };
}

static NSString *S(id v) { return [v isKindOfClass:NSString.class] ? v : @""; }

// Rebuilds a catalogue from the saved JSON by running each album through the response parser,
// so the same validation applies as for live answers.
static NSArray<BCAlbum *> *AlbumsFromSaved(NSData *data) {
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class] || [root[@"version"] integerValue] != 1) return nil;
    NSArray *list = root[@"albums"];
    if (![list isKindOfClass:NSArray.class]) return nil;
    NSMutableArray<BCAlbum *> *out = [NSMutableArray array];
    for (NSDictionary *d in list) {
        if (![d isKindOfClass:NSDictionary.class]) continue;
        NSMutableArray *songs = [NSMutableArray array];
        for (NSDictionary *sd in ([d[@"songs"] isKindOfClass:NSArray.class] ? d[@"songs"] : @[])) {
            if (![sd isKindOfClass:NSDictionary.class]) continue;
            NSMutableDictionary *m = [sd mutableCopy];
            m[@"title"] = S(sd[@"title"]);
            [songs addObject:m];
        }
        NSDictionary *wrapped = @{ @"subsonic-response": @{ @"album": @{
            @"id": S(d[@"id"]), @"name": S(d[@"title"]), @"artist": S(d[@"artist"]),
            @"coverArt": S(d[@"coverArt"]), @"genre": S(d[@"genre"]), @"created": S(d[@"created"]),
            @"songCount": d[@"songCount"] ?: @0, @"song": songs } } };
        NSData *json = [NSJSONSerialization dataWithJSONObject:wrapped options:0 error:nil];
        BCAlbum *a = json ? [BCResponseParser albumFromData:json] : nil;
        if (!a) continue;
        if (a.year.length == 0) a.year = S(d[@"year"]);
        [out addObject:a];
    }
    return out;
}

// Main thread. Gives foobar2000 the songs' metadata so lists show titles without opening a stream.
static void HintSongs(NSArray<BCSong *> *songs) {
    if (songs.count == 0) return;
    try {
        metadb_hint_list::ptr hints = metadb_hint_list::create();
        auto db = metadb::get();
        for (BCSong *s in songs) {
            metadb_handle_ptr h = db->handle_create(s.path.UTF8String, 0);
            file_info_impl info;
            bcFillFileInfo(info, s);
            t_filestats stats = filestats_invalid;
            if (s.size > 0) stats.m_size = (t_filesize)s.size;
            hints->add_hint(h, info, stats, false);
        }
        hints->on_done();
    } catch (...) {
    }
}

static void HintSongsOnMain(NSArray<BCSong *> *songs) {
    if (songs.count == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{ HintSongs(songs); });
}

#pragma mark - Catalogue

@implementation BCCatalogue {
    NSLock *_lock;                       // guards the fields below
    NSArray<BCAlbum *> *_albums;
    NSDictionary<NSString *, BCSong *> *_byPath;
    NSString *_error;                    // status text of the last failed refresh, or nil
    BOOL _refreshing;
    uint64_t _runningStamp;
    NSDate *_lastRefresh;
    uint64_t _epoch;                     // bumped by clear

    NSLock *_fileLock;                   // serialises file writes against clear
    dispatch_queue_t _work;
    BOOL _started;
}

+ (instancetype)shared {
    static BCCatalogue *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [[BCCatalogue alloc] init]; });
    return c;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [[NSLock alloc] init];
        _fileLock = [[NSLock alloc] init];
        _albums = @[];
        _byPath = @{};
        _work = dispatch_queue_create("foo_jl_bandcamp.catalogue", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

#pragma mark Reads

- (NSArray<BCAlbum *> *)albums {
    [_lock lock]; NSArray *a = _albums; [_lock unlock];
    return a;
}

- (NSString *)statusText {
    const BOOL configured = BCCredentials.isConfigured;
    [_lock lock];
    NSString *text = @"";
    if (!configured) text = kTextNoLogin;
    else if (_error) text = _error;
    else if (_refreshing && _albums.count == 0) text = kTextLoading;
    [_lock unlock];
    return text;
}

- (BCSong *)songForPath:(NSString *)path {
    [_lock lock]; BCSong *s = _byPath[path]; [_lock unlock];
    return s;
}

#pragma mark State changes

// Lock held.
- (uint64_t)stampLocked {
    return (_epoch << 32) | (uint32_t)BCCredentials.version;
}

- (uint64_t)currentStamp {
    [_lock lock]; uint64_t s = [self stampLocked]; [_lock unlock];
    return s;
}

// Lock held.
- (void)setAlbumsLocked:(NSArray<BCAlbum *> *)albums {
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    for (BCAlbum *a in albums) for (BCSong *s in a.songs) map[s.path] = s;
    _albums = [albums copy];
    _byPath = map;
}

- (void)postChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:BCCatalogueDidChangeNotification object:self];
    });
}

// Writes the file only while `stamp` is still current.
- (void)saveAlbums:(NSArray<BCAlbum *> *)albums stamp:(uint64_t)stamp {
    NSMutableArray *list = [NSMutableArray arrayWithCapacity:albums.count];
    for (BCAlbum *a in albums) [list addObject:AlbumDict(a)];
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{ @"version": @1, @"albums": list } options:0 error:nil];
    if (!json) return;
    NSURL *url = CatalogueFileURL();
    [_fileLock lock];
    if ([self currentStamp] == stamp) {
        [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                               withIntermediateDirectories:YES attributes:nil error:nil];
        [json writeToURL:url options:NSDataWritingAtomic error:nil];
    }
    [_fileLock unlock];
}

- (void)clear {
    [_fileLock lock];
    [_lock lock];
    _epoch++;
    [self setAlbumsLocked:@[]];
    _error = nil;
    _refreshing = NO;
    _lastRefresh = nil;
    [_lock unlock];
    [NSFileManager.defaultManager removeItemAtURL:CatalogueFileURL() error:nil];
    [_fileLock unlock];
    [self postChange];
}

#pragma mark Startup

// Main thread, once, from the initquit hook.
- (void)startup {
    if (_started) return;
    _started = YES;
    NSData *data = [NSData dataWithContentsOfURL:CatalogueFileURL()];
    NSArray<BCAlbum *> *saved = data ? AlbumsFromSaved(data) : nil;
    if (saved.count) {
        [_lock lock]; [self setAlbumsLocked:saved]; [_lock unlock];
        NSMutableArray<BCSong *> *all = [NSMutableArray array];
        for (BCAlbum *a in saved) [all addObjectsFromArray:a.songs];
        HintSongs(all);
        [self postChange];
    }
    if (BCCredentials.isConfigured) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStartupDelay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ [self refresh]; });
    }
}

#pragma mark Refresh

- (void)refreshIfOlderThan:(NSTimeInterval)seconds {
    [_lock lock];
    const BOOL stale = !_lastRefresh || -[_lastRefresh timeIntervalSinceNow] > seconds;
    [_lock unlock];
    if (stale) [self refresh];
}

- (void)refresh {
    if (!BCCredentials.isConfigured) {
        [self postChange];
        return;
    }
    const uint64_t stamp = [self currentStamp];
    [_lock lock];
    if (_refreshing && _runningStamp == stamp) { [_lock unlock]; return; }
    _refreshing = YES;
    _runningStamp = stamp;
    [_lock unlock];
    [self postChange];  // "Loading…" while empty
    dispatch_async(_work, ^{ @autoreleasepool { [self runRefreshWithStamp:stamp]; } });
}

// One call, abandoned (nil result) as soon as the refresh is no longer current.
- (BCResult)callName:(NSString *)name params:(NSDictionary *)params stamp:(uint64_t)stamp data:(NSData **)out {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block BCResult result = BCResultServerError;
    __block NSData *body = nil;
    [BCClient.shared call:name params:params completion:^(BCResult r, NSData *d) {
        result = r; body = d;
        dispatch_semaphore_signal(sem);
    }];
    while (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC)) != 0) {
        if ([self currentStamp] != stamp) return BCResultServerError;
    }
    *out = body;
    return result;
}

- (NSString *)textForFailure:(BCResult)r {
    return r == BCResultBadLogin ? kTextBadLogin : kTextOffline;
}

// Ends a refresh. Only the current refresh may change state.
- (void)finishWithStamp:(uint64_t)stamp error:(NSString *)error {
    [_lock lock];
    if ([self stampLocked] != stamp) { [_lock unlock]; return; }
    _refreshing = NO;
    _error = error;
    if (!error) _lastRefresh = [NSDate date];
    [_lock unlock];
    [self postChange];
}

- (void)runRefreshWithStamp:(uint64_t)stamp {
    if ([self currentStamp] != stamp) return;

    // 1. The album list.
    NSMutableArray<BCAlbum *> *listed = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSUInteger page = 0; page < kMaxListPages; page++) {
        NSData *body = nil;
        const BCResult r = [self callName:@"getAlbumList2" params:@{
            @"type": @"alphabeticalByName", @"size": [@(kListPage) stringValue],
            @"offset": [@(page * kListPage) stringValue] } stamp:stamp data:&body];
        if ([self currentStamp] != stamp) return;
        NSArray<BCAlbum *> *got = r == BCResultOK ? [BCResponseParser albumsFromListData:body] : nil;
        if (r != BCResultOK || !got) {
            [self finishWithStamp:stamp error:[self textForFailure:r == BCResultOK ? BCResultServerError : r]];
            return;
        }
        NSUInteger fresh = 0;
        for (BCAlbum *a in got) {
            if ([seen containsObject:a.albumId]) continue;
            [seen addObject:a.albumId];
            [listed addObject:a];
            fresh++;
        }
        if (got.count < kListPage || fresh == 0) break;
    }

    // 2. Reuse albums whose song count is unchanged; fetch the rest one at a time.
    NSMutableDictionary<NSString *, BCAlbum *> *old = [NSMutableDictionary dictionary];
    for (BCAlbum *a in self.albums) old[a.albumId] = a;
    NSMutableDictionary<NSString *, BCAlbum *> *working = [NSMutableDictionary dictionary];
    NSMutableArray<BCAlbum *> *pending = [NSMutableArray array];
    for (BCAlbum *l in listed) {
        BCAlbum *o = old[l.albumId];
        if (o && o.songs.count > 0 && o.songCount == l.songCount) {
            // A copy: readers may still hold the old object.
            BCAlbum *c = [[BCAlbum alloc] init];
            c.albumId = o.albumId;
            c.title = l.title.length ? l.title : o.title;
            c.artist = l.artist.length ? l.artist : o.artist;
            c.coverArt = l.coverArt.length ? l.coverArt : o.coverArt;
            c.created = l.created.length ? l.created : o.created;
            c.genre = l.genre.length ? l.genre : o.genre;
            c.year = o.year;
            c.songCount = o.songCount;
            c.songs = o.songs;
            working[l.albumId] = c;
        } else {
            if (o) working[l.albumId] = o;  // keep showing the old version until the new one arrives
            [pending addObject:l];
        }
    }

    NSMutableArray<BCSong *> *newSongs = [NSMutableArray array];
    NSUInteger sinceSave = 0;

    // Publishes `working` in list order; saves and hints. Returns NO when no longer current.
    BOOL (^publish)(void) = ^BOOL {
        NSMutableArray<BCAlbum *> *ordered = [NSMutableArray array];
        for (BCAlbum *l in listed) { BCAlbum *a = working[l.albumId]; if (a) [ordered addObject:a]; }
        [self->_lock lock];
        if ([self stampLocked] != stamp) { [self->_lock unlock]; return NO; }
        [self setAlbumsLocked:ordered];
        [self->_lock unlock];
        [self saveAlbums:ordered stamp:stamp];
        HintSongsOnMain([newSongs copy]);
        [newSongs removeAllObjects];
        [self postChange];
        return YES;
    };

    for (BCAlbum *l in pending) {
        NSData *body = nil;
        const BCResult r = [self callName:@"getAlbum" params:@{ @"id": l.albumId } stamp:stamp data:&body];
        if ([self currentStamp] != stamp) return;
        BCAlbum *fetched = r == BCResultOK ? [BCResponseParser albumFromData:body] : nil;
        if (!fetched) {
            [self finishWithStamp:stamp error:[self textForFailure:r == BCResultOK ? BCResultServerError : r]];
            return;
        }
        fetched.songCount = l.songCount;
        if (fetched.coverArt.length == 0) fetched.coverArt = l.coverArt;
        if (fetched.created.length == 0) fetched.created = l.created;
        if (fetched.genre.length == 0) fetched.genre = l.genre;
        if (fetched.title.length == 0) fetched.title = l.title;
        if (fetched.artist.length == 0) fetched.artist = l.artist;
        working[l.albumId] = fetched;
        [newSongs addObjectsFromArray:fetched.songs];
        if (++sinceSave >= kSaveEvery) {
            sinceSave = 0;
            if (!publish()) return;
        }
    }

    if (!publish()) return;
    [self finishWithStamp:stamp error:nil];
}

@end

#pragma mark - Startup hook

namespace {
class bc_catalogue_initquit : public initquit {
public:
    void on_init() override {
        @autoreleasepool { [[BCCatalogue shared] startup]; }
    }
};
FB2K_SERVICE_FACTORY(bc_catalogue_initquit);
}
