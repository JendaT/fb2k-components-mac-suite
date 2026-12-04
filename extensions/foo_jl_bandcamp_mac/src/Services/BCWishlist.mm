//
//  BCWishlist.mm
//

#import "BCWishlist.h"
#import "BCCatalogue.h"
#import "../Core/BCCatalogueStore.h"
#import "../Core/BCWishlistParser.h"
#include "../Core/WishlistCore.h"
#include "../Core/BCRefreshCore.h"
#import "../API/BCClient.h"
#include "../fb2k_sdk.h"

NSNotificationName const BCWishlistDidChangeNotification = @"BCWishlistDidChangeNotification";

static NSString *const kTextNoProfile = @"Add your Bandcamp profile in Preferences > Tools > Bandcamp";
static NSString *const kTextNotFound = @"Can't find that Bandcamp profile";
static NSString *const kTextPrivate = @"Your Bandcamp wishlist is private";
static NSString *const kTextLoading = @"Loading your Bandcamp wishlist…";
static NSString *const kTextOffline = @"Can't reach Bandcamp";
static NSString *const kTextLimited = @"Bandcamp is limiting requests, try again in a minute";
static const char *const kProfileKey = "foo_jl_bandcamp.wishlist_profile";
static const NSUInteger kMaxListPages = 40;          // 4000 items
static const NSUInteger kPublishEvery = 10;
static const NSTimeInterval kPause = 1.0;            // between two public calls (Bandcamp limits them)
static const NSTimeInterval kStartupDelay = 7;

#pragma mark - Helpers

static NSURL *WishlistFileURL(void) {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                       inDomains:NSUserDomainMask].firstObject;
    return [[base URLByAppendingPathComponent:@"foo_jl_bandcamp" isDirectory:YES]
            URLByAppendingPathComponent:@"wishlist.json"];
}

static NSString *NS(const std::string &s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

// A plain setting, as other components keep theirs; the profile name is not a secret.
static NSString *StoredProfile(void) {
    try {
        fb2k::stringRef v = fb2k::configStore::get()->getConfigString(kProfileKey, "");
        const std::string raw = v.is_valid() ? std::string(v->c_str()) : std::string();
        return NS(bcwish::profileName(raw) == raw ? raw : std::string());
    } catch (...) {
        return @"";
    }
}

static void StoreProfile(NSString *name) {
    try {
        fb2k::configStore::get()->setConfigString(kProfileKey, name.UTF8String ?: "");
    } catch (...) {
    }
}

// Waits `seconds`, in short steps; NO as soon as `current` says the refresh is over.
static BOOL Pause(NSTimeInterval seconds, BOOL (^current)(void)) {
    const NSTimeInterval end = [NSDate timeIntervalSinceReferenceDate] + seconds;
    while ([NSDate timeIntervalSinceReferenceDate] < end) {
        if (!current()) return NO;
        [NSThread sleepForTimeInterval:0.05];
    }
    return current();
}

BCSong *BCSongForPath(NSString *path) {
    BCSong *s = [BCCatalogue.shared songForPath:path];
    return s ?: [BCWishlist.shared songForPath:path];
}

#pragma mark - Wishlist

@implementation BCWishlist {
    NSLock *_lock;                       // guards the fields below
    NSArray<BCAlbum *> *_all;            // everything held, in Bandcamp's order
    NSArray<BCAlbum *> *_albums;         // `_all` without the purchases
    NSDictionary<NSString *, BCSong *> *_byPath;   // songs of `_all`
    NSDictionary<NSString *, NSString *> *_albumBySong;   // song id -> album id, songs of `_all`
    NSString *_profile;
    NSString *_error;                    // status text of the last failed refresh, or nil
    BOOL _refreshing;
    BOOL _quit;
    uint64_t _runningStamp;
    NSDate *_lastRefresh;
    uint64_t _epoch;                     // bumped by a profile change and by shutdown

    NSLock *_fileLock;                   // serialises file writes against a profile change
    dispatch_queue_t _work;
    BOOL _started;
    NSMutableSet<NSString *> *_noSongs;  // work queue only: items without a streamable song, not asked again this session
    NSMutableSet<NSString *> *_refetched;  // work queue only: held albums fetched again this session (a pre-order that grew)
}

+ (instancetype)shared {
    static BCWishlist *w;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ w = [[BCWishlist alloc] init]; });
    return w;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [[NSLock alloc] init];
        _fileLock = [[NSLock alloc] init];
        _all = @[];
        _albums = @[];
        _byPath = @{};
        _albumBySong = @{};
        _profile = @"";
        _noSongs = [NSMutableSet set];
        _refetched = [NSMutableSet set];
        _work = dispatch_queue_create("foo_jl_bandcamp.wishlist", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

#pragma mark Reads

- (NSArray<BCAlbum *> *)albums {
    [_lock lock]; NSArray *a = _albums; [_lock unlock];
    return a;
}

- (NSString *)profile {
    [_lock lock]; NSString *p = _profile; [_lock unlock];
    return p;
}

- (NSString *)statusText {
    [_lock lock];
    NSString *text = @"";
    if (_profile.length == 0) text = kTextNoProfile;
    else if (_error) text = _error;
    else if (_refreshing && _albums.count == 0) text = kTextLoading;
    [_lock unlock];
    return text;
}

- (BOOL)refreshing {
    [_lock lock]; const BOOL r = _refreshing; [_lock unlock];
    return r;
}

- (NSString *)albumIdForSongId:(NSString *)songId {
    [_lock lock]; NSString *a = _albumBySong[songId]; [_lock unlock];
    return a;
}

- (BCSong *)songForPath:(NSString *)path {
    [_lock lock]; BCSong *s = _byPath[path]; [_lock unlock];
    return s;
}

#pragma mark State

- (uint64_t)currentStamp {
    [_lock lock]; const uint64_t s = _epoch; [_lock unlock];
    return s;
}

- (void)postChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:BCWishlistDidChangeNotification object:self];
    });
}

// The albums of `all` that are not in the purchases. Any thread; asks the purchases, not the lock.
static NSArray<BCAlbum *> *WithoutPurchases(NSArray<BCAlbum *> *all) {
    if (all.count == 0) return all;
    NSMutableSet<NSString *> *bought = [NSMutableSet set];
    for (BCAlbum *a in BCCatalogue.shared.albums) [bought addObject:a.albumId];
    NSMutableArray<BCAlbum *> *out = [NSMutableArray arrayWithCapacity:all.count];
    for (BCAlbum *a in all) if (![bought containsObject:a.albumId]) [out addObject:a];
    return out;
}

// Sets everything held while `stamp` is current; returns whether it was. Posts when `post`.
- (BOOL)setAll:(NSArray<BCAlbum *> *)all stamp:(uint64_t)stamp {
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    NSMutableDictionary *albumOf = [NSMutableDictionary dictionary];
    for (BCAlbum *a in all) for (BCSong *s in a.songs) { map[s.path] = s; albumOf[s.songId] = a.albumId; }
    [_lock lock];
    if (_epoch != stamp) { [_lock unlock]; return NO; }
    _all = [all copy];
    _albums = WithoutPurchases(all);   // inside the lock: a newer batch can't be overwritten by an older one
    _byPath = map;
    _albumBySong = albumOf;
    [_lock unlock];
    return YES;
}

// Main thread. The purchases changed: albums bought since leave the list.
- (void)purchasesChanged:(NSNotification *)note {
    // Inside the lock, so a batch set meanwhile is not overwritten (the purchases never take this lock).
    [_lock lock];
    NSArray<BCAlbum *> *visible = WithoutPurchases(_all);
    BOOL changed = NO;
    if (![visible isEqualToArray:_albums]) { _albums = visible; changed = YES; }
    [_lock unlock];
    if (changed) [self postChange];
}

// Writes the file only while `stamp` is still current.
- (void)saveAll:(NSArray<BCAlbum *> *)all profile:(NSString *)profile stamp:(uint64_t)stamp {
    NSData *json = [BCCatalogueStore dataForAlbums:all profile:profile];
    if (!json) return;
    NSURL *url = WishlistFileURL();
    [_fileLock lock];
    if ([self currentStamp] == stamp) {
        [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                               withIntermediateDirectories:YES attributes:nil error:nil];
        [json writeToURL:url options:NSDataWritingAtomic error:nil];
    }
    [_fileLock unlock];
}

// Drops everything held and starts over with `profile`.
- (void)resetForProfile:(NSString *)profile {
    [_fileLock lock];
    [_lock lock];
    _epoch++;
    _profile = profile;
    _all = @[]; _albums = @[]; _byPath = @{}; _albumBySong = @{};
    _error = nil;
    _refreshing = NO;
    _lastRefresh = nil;
    [_lock unlock];
    [NSFileManager.defaultManager removeItemAtURL:WishlistFileURL() error:nil];
    [_fileLock unlock];
    [self postChange];
}

#pragma mark Profile and startup

- (NSString *)applyProfileInput:(NSString *)typed {
    const std::string text = typed.UTF8String ?: "";
    // A typo changes nothing: only a truly empty field clears the profile.
    if (bcwish::classifyProfileInput(text) == bcwish::ProfileInput::Invalid) return self.profile;
    NSString *name = NS(bcwish::profileName(text));
    if ([name isEqualToString:self.profile]) return name;
    StoreProfile(name);
    [self resetForProfile:name];
    if (name.length) [self refresh];
    return name;
}

- (void)startup {
    if (_started) return;
    _started = YES;
    NSString *profile = StoredProfile();
    [_lock lock]; _profile = profile; [_lock unlock];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(purchasesChanged:)
                                               name:BCCatalogueDidChangeNotification object:nil];
    if (profile.length == 0) return;
    NSData *data = [NSData dataWithContentsOfURL:WishlistFileURL()];
    NSArray<BCAlbum *> *saved = data ? [BCCatalogueStore albumsFromData:data profile:profile] : nil;
    if (saved.count) {
        [self setAll:saved stamp:[self currentStamp]];
        NSMutableArray<BCSong *> *songs = [NSMutableArray array];
        for (BCAlbum *a in saved) [songs addObjectsFromArray:a.songs];
        BCHintWishlistSongsOnMain(songs);
        [self postChange];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStartupDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self refresh]; });
}

- (void)shutdown {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_lock lock];
    _quit = YES;
    _epoch++;   // the running refresh stops at its next step
    [_lock unlock];
}

#pragma mark Refresh

- (void)refreshIfOlderThan:(NSTimeInterval)seconds {
    [_lock lock];
    const BOOL stale = !_lastRefresh || -[_lastRefresh timeIntervalSinceNow] > seconds;
    [_lock unlock];
    if (stale) [self refresh];
}

- (void)refresh {
    [_lock lock];
    NSString *profile = _profile;
    const uint64_t stamp = _epoch;
    if (profile.length == 0 || _quit || (_refreshing && _runningStamp == stamp)) { [_lock unlock]; return; }
    _refreshing = YES;
    _runningStamp = stamp;
    _error = nil;
    [_lock unlock];
    [self postChange];
    dispatch_async(_work, ^{ @autoreleasepool { [self runRefreshWithStamp:stamp profile:profile]; } });
}

// Ends a refresh. Only the current refresh may change state.
- (void)finishWithStamp:(uint64_t)stamp error:(NSString *)error recordSuccess:(BOOL)recordSuccess {
    [_lock lock];
    if (_epoch != stamp) { [_lock unlock]; return; }
    _refreshing = NO;
    _error = error;
    _lastRefresh = (!error && recordSuccess) ? [NSDate date] : nil;
    [_lock unlock];
    [self postChange];
}

- (void)runRefreshWithStamp:(uint64_t)stamp profile:(NSString *)profile {
    BOOL (^current)(void) = ^BOOL { return [self currentStamp] == stamp; };
    if (!current()) return;
    BCClient *client = BCClient.shared;

    // Runs `call` again while Bandcamp answers 429 (the client holds each try back until the shared gate opens).
    // The same call is repeated, so the same item is retried. `gaveUp` is set after ten minutes of refusal.
    __block BOOL gaveUp = NO;
    BCResult (^whileLimited)(BCResult (^)(void)) = ^BCResult(BCResult (^call)(void)) {
        BOOL refused = NO;
        NSTimeInterval since = 0;
        for (;;) {
            const BCResult res = call();
            if (res != BCResultRateLimited || !current()) return res;
            const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
            if (!refused) { refused = YES; since = now; }
            if (bcwish::refusalExpired(since, now)) { gaveUp = YES; return res; }
        }
    };

    // 1. The profile page: the fan id, and whether the wishlist is there and public. A failure from here
    // on keeps the albums already held.
    __block NSData *html = nil;
    __block NSInteger httpStatus = 0;
    BCResult r = whileLimited(^BCResult { return [client publicProfilePage:profile data:&html status:&httpStatus
                                                                isCancelled:^BOOL { return !current(); }]; });
    if (!current()) return;
    if (gaveUp) { [self finishWithStamp:stamp error:kTextLimited recordSuccess:NO]; return; }
    if (httpStatus == 404) { [self finishWithStamp:stamp error:kTextNotFound recordSuccess:NO]; return; }
    BCWishlistPage *page = r == BCResultOK ? [BCWishlistParser pageFromHTML:html] : nil;
    if (!page || page.fanId.length == 0) { [self finishWithStamp:stamp error:kTextOffline recordSuccess:NO]; return; }
    if (page.hidden) { [self finishWithStamp:stamp error:kTextPrivate recordSuccess:NO]; return; }

    // 2. The list, 100 items per call, in the order Bandcamp gives.
    NSMutableArray<BCWishlistItem *> *listed = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSString *token = NS(bcwish::firstToken((long long)time(NULL)));
    BOOL complete = NO;
    for (NSUInteger pageNo = 0; pageNo < kMaxListPages; pageNo++) {
        __block NSData *body = nil;
        r = whileLimited(^BCResult { return [client publicWishlistItems:page.fanId token:token data:&body
                                                            isCancelled:^BOOL { return !current(); }]; });
        if (!current()) return;
        if (gaveUp) { [self finishWithStamp:stamp error:kTextLimited recordSuccess:NO]; return; }
        BCWishlistList *got = r == BCResultOK ? [BCWishlistParser listFromData:body] : nil;
        if (!got) { [self finishWithStamp:stamp error:kTextOffline recordSuccess:NO]; return; }
        for (BCWishlistItem *it in got.items) {
            if ([seen containsObject:it.key]) continue;
            [seen addObject:it.key];
            [listed addObject:it];
        }
        const bcwish::ListStep step = bcwish::afterListPage(got.more, got.items.count, listed.count, page.itemCount);
        if (step == bcwish::ListStep::Done) { complete = YES; break; }
        if (step == bcwish::ListStep::Failed) break;   // cut short: what we hold must stay
        // More to come, but no way to ask for it: the list is cut short, which must not drop what we hold.
        if (!bcwish::tokenValid(got.lastToken.UTF8String ?: "") || [got.lastToken isEqualToString:token]) break;
        token = got.lastToken;
        if (!Pause(kPause, current)) return;
    }
    if (!complete || !bcwish::listMayReplace(listed.count, page.itemCount)) {
        [self finishWithStamp:stamp error:kTextOffline recordSuccess:NO];
        return;
    }

    // 3. Keep what we hold of the items still listed; fetch the details of the others, one at a time.
    NSMutableDictionary<NSString *, BCAlbum *> *held = [NSMutableDictionary dictionary];
    [_lock lock]; NSArray<BCAlbum *> *old = _all; [_lock unlock];
    for (BCAlbum *a in old) held[a.albumId] = a;
    NSMutableDictionary<NSString *, BCAlbum *> *working = [NSMutableDictionary dictionary];
    NSMutableArray<BCWishlistItem *> *pending = [NSMutableArray array];
    for (BCWishlistItem *it in listed) {
        BCAlbum *o = held[it.key];
        if (o) {
            working[it.key] = o;   // kept; a pre-order that grew is fetched again, once per session
            if (bcwish::needsRefetch(it.streamable, o.songs.count, [_refetched containsObject:it.key])) [pending addObject:it];
        } else if (it.streamable != 0 && ![_noSongs containsObject:it.key]) [pending addObject:it];
    }

    NSMutableArray<BCSong *> *newSongs = [NSMutableArray array];
    NSUInteger sinceSave = 0;
    __block size_t skipped = 0;   // read by `finish`
    int failedInRow = 0;
    // Publishes `working` in list order; saves and hints. Returns NO when no longer current.
    BOOL (^publish)(void) = ^BOOL {
        NSMutableArray<BCAlbum *> *ordered = [NSMutableArray array];
        for (BCWishlistItem *it in listed) { BCAlbum *a = working[it.key]; if (a) [ordered addObject:a]; }
        if (![self setAll:ordered stamp:stamp]) return NO;
        [self saveAll:ordered profile:profile stamp:stamp];
        BCHintWishlistSongsOnMain([newSongs copy]);
        [newSongs removeAllObjects];
        [self postChange];
        return YES;
    };

    // Items that left the list disappear at once.
    if (!publish()) return;

    // Ends the run the way the purchases do: with nothing to show, say why.
    void (^finish)(void) = ^{
        const bcrefresh::Outcome end = bcrefresh::outcomeForFinish(skipped, self.albums.count);
        [self finishWithStamp:stamp error:end.showError ? kTextOffline : nil recordSuccess:end.recordSuccess];
    };

    for (BCWishlistItem *it in pending) {
        BCAlbum *old = working[it.key];   // a held copy being fetched again, or nil
        __block NSData *body = nil;
        r = whileLimited(^BCResult { return [client publicAlbumDetails:it.key data:&body
                                                           isCancelled:^BOOL { return !current(); }]; });
        if (!current()) return;
        if (gaveUp) {   // keep everything held; the next page open continues with the missing items
            if (!publish()) return;
            [self finishWithStamp:stamp error:self.albums.count == 0 ? kTextLimited : nil recordSuccess:NO];
            return;
        }
        if (r == BCResultOK) [client rememberPublicDetails:body];   // the songs play without another details call
        if (r == BCResultOffline) {
            if (!publish()) return;
            [self finishWithStamp:stamp error:kTextOffline recordSuccess:NO];
            return;
        }
        if (old) [_refetched addObject:it.key];
        failedInRow = bcwish::nextFailureRun(failedInRow, r != BCResultOK);
        BCAlbum *album = r == BCResultOK ? [BCWishlistParser albumFromDetailsData:body key:it.key] : nil;
        if (r != BCResultOK) {
            skipped++;   // refused or failed on its own: tried again at the next refresh
        } else if (!album || album.songs.count == 0) {
            if (!old) [_noSongs addObject:it.key];   // answered, but nothing to play: not asked again this session
        } else if (old && album.songs.count <= old.songs.count) {
            // nothing new: the held copy stays
        } else {
            if (album.rawTitle.length == 0 || album.rawArtist.length == 0) {
                if (album.rawTitle.length == 0) album.rawTitle = it.title;
                if (album.rawArtist.length == 0) album.rawArtist = it.artist;
                album = [BCResponseParser albumWithDisplayNames:album label:album.labelName pageURL:album.pageURL];
            }
            working[it.key] = album;
            [newSongs addObjectsFromArray:album.songs];
            if (++sinceSave >= kPublishEvery) {
                sinceSave = 0;
                if (!publish()) return;
            }
        }
        if (bcwish::tooManyFailures(failedInRow)) {   // Bandcamp keeps refusing: stop asking
            if (!publish()) return;
            finish();
            return;
        }
        if (!Pause(kPause, current)) return;
    }

    if (!publish()) return;
    finish();
}

@end

#pragma mark - Startup hook

namespace {
class bc_wishlist_initquit : public initquit {
public:
    void on_init() override {
        @autoreleasepool { [[BCWishlist shared] startup]; }
    }
    void on_quit() override {
        @autoreleasepool { [[BCWishlist shared] shutdown]; }
    }
};
FB2K_SERVICE_FACTORY(bc_wishlist_initquit);
}
