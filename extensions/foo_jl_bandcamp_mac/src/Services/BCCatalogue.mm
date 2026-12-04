//
//  BCCatalogue.mm
//

#import "BCCatalogue.h"
#import "BCFileInfo.h"
#import "../Core/BCCatalogueStore.h"
#include "../Core/BCRefreshCore.h"
#include "../Core/NamesCore.h"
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

static BOOL gQuitting;   // main thread; set in on_quit, after which metadb must not be touched

// Main thread. Gives foobar2000 the songs' metadata so lists show titles without opening a stream.
static void HintSongs(NSArray<BCSong *> *songs) {
    if (songs.count == 0 || gQuitting) return;
    try {
        // Forced hints: a normal hint is skipped when the file stats did not change, so a corrected
        // title or artist would never replace what foobar2000 already holds for the path.
        metadb_hint_list_v3::ptr hints = metadb_hint_list_v3::create();
        auto db = metadb::get();
        for (BCSong *s in songs) {
            metadb_handle_ptr h = db->handle_create(s.path.UTF8String, 0);
            // A forced hint replaces all the info held for the path, including the bitrate and codec
            // learned in playback; build on what is held, and skip songs where nothing changes.
            file_info_impl info;
            if (!bcBuildHintInfo(info, h, s)) continue;
            t_filestats stats = filestats_invalid;
            if (s.size > 0) stats.m_size = (t_filesize)s.size;
            hints->add_hint_forced(h, info, stats, false);
        }
        hints->on_done();
    } catch (...) {
    }
}

// True when the display names of the two copies of an album differ.
static BOOL NamesDiffer(BCAlbum *a, BCAlbum *b) {
    if (![a.artist isEqualToString:b.artist] || ![a.title isEqualToString:b.title]) return YES;
    if (a.songs.count != b.songs.count) return YES;
    for (NSUInteger i = 0; i < a.songs.count; i++) {
        BCSong *x = a.songs[i], *y = b.songs[i];
        if (![x.title isEqualToString:y.title] || ![x.artist isEqualToString:y.artist] ||
            ![x.albumArtist isEqualToString:y.albumArtist] || ![x.album isEqualToString:y.album]) return YES;
    }
    return NO;
}

void BCHintSongsOnMain(NSArray<BCSong *> *songs) {
    if (songs.count == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{ HintSongs(songs); });
}

static const NSUInteger kHintChunk = 200;   // songs per main-thread turn

// Main thread. Hints songs[from...] in one chunk, then lets the main thread breathe before the next. Songs
// that are purchases are left to the purchases: their hints must not be overwritten by the wishlist's.
static void HintWishlistChunk(NSArray<BCSong *> *songs, NSUInteger from) {
    if (from >= songs.count || gQuitting) return;
    const NSUInteger to = MIN(from + kHintChunk, songs.count);
    NSMutableArray<BCSong *> *chunk = [NSMutableArray arrayWithCapacity:to - from];
    for (NSUInteger i = from; i < to; i++)
        if ([BCCatalogue.shared songForPath:songs[i].path] == nil) [chunk addObject:songs[i]];
    HintSongs(chunk);
    if (to < songs.count) dispatch_async(dispatch_get_main_queue(), ^{ HintWishlistChunk(songs, to); });
}

void BCHintWishlistSongsOnMain(NSArray<BCSong *> *songs) {
    if (songs.count == 0) return;
    dispatch_async(dispatch_get_main_queue(), ^{ HintWishlistChunk(songs, 0); });
}

#pragma mark - Catalogue

@implementation BCCatalogue {
    NSLock *_lock;                       // guards the fields below
    NSArray<BCAlbum *> *_albums;
    NSDictionary<NSString *, BCSong *> *_byPath;
    NSString *_error;                    // status text of the last failed refresh, or nil
    BOOL _refreshing;
    BOOL _quit;                          // set by shutdown; no refresh starts afterwards
    uint64_t _runningStamp;
    NSDate *_lastRefresh;
    uint64_t _epoch;                     // bumped by clear

    NSLock *_fileLock;                   // serialises file writes against clear
    dispatch_queue_t _work;
    BOOL _started;
    NSMutableSet<NSString *> *_labelTried;  // work queue only: albums whose public details were looked up this session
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
        _labelTried = [NSMutableSet set];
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

- (BOOL)refreshing {
    [_lock lock]; const BOOL r = _refreshing; [_lock unlock];
    return r;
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
    NSData *json = [BCCatalogueStore dataForAlbums:albums];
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
    NSArray<BCAlbum *> *saved = data ? [BCCatalogueStore albumsFromData:data] : nil;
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

// Main thread, from on_quit: the running refresh stops (its stamp is stale) and none starts.
- (void)shutdown {
    gQuitting = YES;
    [_lock lock];
    _quit = YES;
    _epoch++;
    [_lock unlock];
}

- (void)refresh {
    if (!BCCredentials.isConfigured) {
        [self postChange];
        return;
    }
    const uint64_t stamp = [self currentStamp];
    [_lock lock];
    if (_quit || (_refreshing && _runningStamp == stamp)) { [_lock unlock]; return; }
    _refreshing = YES;
    _runningStamp = stamp;
    _error = nil;  // an old failure must not hide "Loading…" or outlive a corrected login
    [_lock unlock];
    [self postChange];  // "Loading…" while empty
    dispatch_async(_work, ^{ @autoreleasepool { [self runRefreshWithStamp:stamp]; } });
}

// One catalogue call; cancelled (and its request stopped) as soon as the refresh is no longer current.
- (BCResult)callName:(NSString *)name params:(NSDictionary *)params stamp:(uint64_t)stamp data:(NSData **)out {
    return [BCClient.shared callBlocking:name params:params data:out isCancelled:^BOOL {
        return [self currentStamp] != stamp;
    }];
}

- (NSString *)textForFailure:(BCResult)r {
    return r == BCResultBadLogin ? kTextBadLogin : kTextOffline;
}

// Ends a refresh. Only the current refresh may change state.
- (void)finishWithStamp:(uint64_t)stamp error:(NSString *)error recordSuccess:(BOOL)recordSuccess {
    [_lock lock];
    if ([self stampLocked] != stamp) { [_lock unlock]; return; }
    _refreshing = NO;
    _error = error;
    _lastRefresh = (!error && recordSuccess) ? [NSDate date] : nil;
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
            [self finishWithStamp:stamp error:[self textForFailure:r == BCResultOK ? BCResultServerError : r] recordSuccess:NO];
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

    // A valid but empty list must not wipe a collection we already hold.
    if (listed.count == 0 && self.albums.count > 0) {
        [self finishWithStamp:stamp error:kTextOffline recordSuccess:NO];
        return;
    }

    // 2. Reuse albums that hold all the songs the list reports; fetch the rest one at a time.
    NSMutableDictionary<NSString *, BCAlbum *> *old = [NSMutableDictionary dictionary];
    for (BCAlbum *a in self.albums) old[a.albumId] = a;
    NSMutableDictionary<NSString *, BCAlbum *> *working = [NSMutableDictionary dictionary];
    NSMutableArray<BCAlbum *> *pending = [NSMutableArray array];
    for (BCAlbum *l in listed) {
        BCAlbum *o = old[l.albumId];
        if (o && o.songs.count > 0 && (NSInteger)o.songs.count == l.songCount) {
            // A copy: readers may still hold the old object.
            BCAlbum *t = [[BCAlbum alloc] init];
            t.albumId = o.albumId;
            t.rawTitle = l.rawTitle.length ? l.rawTitle : o.rawTitle;
            t.rawArtist = l.rawArtist.length ? l.rawArtist : o.rawArtist;
            t.coverArt = l.coverArt.length ? l.coverArt : o.coverArt;
            t.created = l.created.length ? l.created : o.created;
            t.genre = l.genre.length ? l.genre : o.genre;
            t.year = o.year;
            t.songCount = o.songCount;
            t.songs = o.songs;
            t.pageURL = o.pageURL;
            working[l.albumId] = [BCResponseParser albumWithDisplayNames:t label:o.labelName];
        } else {
            if (o) working[l.albumId] = o;  // keep showing the old version until the new one arrives
            [pending addObject:l];
        }
    }

    NSMutableArray<BCSong *> *newSongs = [NSMutableArray array];
    NSUInteger sinceSave = 0;
    size_t skipped = 0;

    // Publishes `working` in list order; saves and hints. Returns NO when no longer current.
    BOOL (^publish)(void) = ^BOOL {
        NSMutableArray<BCAlbum *> *ordered = [NSMutableArray array];
        for (BCAlbum *l in listed) { BCAlbum *a = working[l.albumId]; if (a) [ordered addObject:a]; }
        [self->_lock lock];
        if ([self stampLocked] != stamp) { [self->_lock unlock]; return NO; }
        [self setAlbumsLocked:ordered];
        [self->_lock unlock];
        [self saveAlbums:ordered stamp:stamp];
        BCHintSongsOnMain([newSongs copy]);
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
            if (r == BCResultOffline) {
                // Keep what was fetched so far, then stop.
                if (!publish()) return;
                [self finishWithStamp:stamp error:kTextOffline recordSuccess:NO];
                return;
            }
            skipped++;  // this album fails on its own (the list call just worked): skip it
            continue;
        }
        fetched.songCount = l.songCount;
        if (fetched.coverArt.length == 0) fetched.coverArt = l.coverArt;
        if (fetched.created.length == 0) fetched.created = l.created;
        if (fetched.genre.length == 0) fetched.genre = l.genre;
        if (fetched.rawTitle.length == 0) fetched.rawTitle = l.rawTitle;
        if (fetched.rawArtist.length == 0) fetched.rawArtist = l.rawArtist;
        // The label is kept while the album is fetched again.
        fetched = [BCResponseParser albumWithDisplayNames:fetched label:working[l.albumId].labelName
                                                  pageURL:working[l.albumId].pageURL];
        working[l.albumId] = fetched;
        [newSongs addObjectsFromArray:fetched.songs];
        if (++sinceSave >= kSaveEvery) {
            sinceSave = 0;
            if (!publish()) return;
        }
    }

    // Albums fetched so far show at once; the lookups below can be slow.
    if (!publish()) return;
    sinceSave = 0;

    // 3. Seller name and public page of every album that has no page link yet, one at a time,
    // each tried once per session. A failure changes nothing; Offline stops the loop.
    for (BCAlbum *l in listed) {
        BCAlbum *a = working[l.albumId];
        if (!a || a.pageURL.length > 0 || [_labelTried containsObject:a.albumId]) continue;
        NSData *body = nil;
        const BCResult r = [BCClient.shared publicAlbumDetails:a.albumId data:&body isCancelled:^BOOL {
            return [self currentStamp] != stamp;
        }];
        if ([self currentStamp] != stamp) return;
        if (r == BCResultOffline || r == BCResultRateLimited) break;   // rate limited: not tried, so asked again later
        [_labelTried addObject:a.albumId];
        BCSellerInfo *info = body ? [BCResponseParser sellerInfoFromData:body] : nil;
        if (!info) continue;
        NSString *label = info.name.length ? info.name : a.labelName;
        BCAlbum *c = [BCResponseParser albumWithDisplayNames:a label:label pageURL:info.pageURL];
        working[l.albumId] = c;
        if (NamesDiffer(a, c)) [newSongs addObjectsFromArray:c.songs];  // hint only real changes
        if (++sinceSave >= kSaveEvery) {
            sinceSave = 0;
            if (!publish()) return;
        }
    }

    if (!publish()) return;
    // Albums that failed are retried on the next page open; with nothing to show, say why
    // (even for HTTP 500: the list call just accepted the same login).
    const bcrefresh::Outcome end = bcrefresh::outcomeForFinish(skipped, self.albums.count);
    [self finishWithStamp:stamp error:end.showError ? kTextOffline : nil recordSuccess:end.recordSuccess];
}

@end

#pragma mark - Startup hook

namespace {
class bc_catalogue_initquit : public initquit {
public:
    void on_init() override {
        @autoreleasepool { [[BCCatalogue shared] startup]; }
    }
    void on_quit() override {
        @autoreleasepool { [[BCCatalogue shared] shutdown]; }
    }
};
FB2K_SERVICE_FACTORY(bc_catalogue_initquit);
}
