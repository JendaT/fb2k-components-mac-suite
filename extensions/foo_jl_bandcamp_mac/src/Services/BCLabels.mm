//
//  BCLabels.mm
//

#import "BCLabels.h"
#import "BCCatalogue.h"
#import "BCWishlist.h"
#import "../Core/BCLabelParser.h"
#include "../Core/LabelCore.h"
#include "../Core/WishlistCore.h"
#import "../API/BCClient.h"
#include "../fb2k_sdk.h"

NSNotificationName const BCLabelsDidChangeNotification = @"BCLabelsDidChangeNotification";

static const NSTimeInterval kStartupDelay = 12;
static const NSTimeInterval kSettle = 3;           // both loads must have been idle this long
static const NSUInteger kMaxHosts = 20000;

static NSURL *LabelsFileURL(void) {
    NSURL *base = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory
                                                       inDomains:NSUserDomainMask].firstObject;
    return [[base URLByAppendingPathComponent:@"foo_jl_bandcamp" isDirectory:YES]
            URLByAppendingPathComponent:@"labels.json"];
}

// Waits `seconds`, in short steps; NO as soon as `current` says the run is over.
static BOOL Pause(NSTimeInterval seconds, BOOL (^current)(void)) {
    const NSTimeInterval end = [NSDate timeIntervalSinceReferenceDate] + seconds;
    while ([NSDate timeIntervalSinceReferenceDate] < end) {
        if (!current()) return NO;
        [NSThread sleepForTimeInterval:0.05];
    }
    return current();
}

static NSString *HostOfPage(NSString *page) {
    const std::string h = bclabel::hostOf(page.UTF8String ?: "");
    return h.empty() ? nil : [NSString stringWithUTF8String:h.c_str()];
}

static BOOL Flag(id v) { return [v isKindOfClass:NSNumber.class] && [v boolValue]; }

// One answer: @{ @"f": found, @"l": label, @"t": seconds since 1970 }.
static NSDictionary *Entry(BOOL found, BOOL label, NSTimeInterval at) {
    return @{ @"f": @(found), @"l": @(found && label), @"t": @(at) };
}

@implementation BCLabels {
    NSLock *_lock;                                   // guards the fields below
    NSMutableDictionary<NSString *, NSDictionary *> *_map;
    BOOL _running, _rescan, _quit, _dirty;
    uint64_t _epoch;                                 // bumped by shutdown
    NSLock *_fileLock;
    dispatch_queue_t _work;
    BOOL _started;
}

+ (instancetype)shared {
    static BCLabels *l;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ l = [[BCLabels alloc] init]; });
    return l;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [[NSLock alloc] init];
        _fileLock = [[NSLock alloc] init];
        _map = [NSMutableDictionary dictionary];
        _work = dispatch_queue_create("foo_jl_bandcamp.labels", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (BOOL)isLabelHost:(NSString *)host {
    if (host.length == 0) return NO;
    [_lock lock]; NSDictionary *e = _map[host]; [_lock unlock];
    return Flag(e[@"l"]);
}

#pragma mark Disk

- (void)load {
    NSData *data = [NSData dataWithContentsOfURL:LabelsFileURL()];
    if (!data) return;
    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![root isKindOfClass:NSDictionary.class] || ![root[@"version"] isEqual:@1]) return;
    id hosts = root[@"hosts"];
    if (![hosts isKindOfClass:NSDictionary.class]) return;
    NSMutableDictionary *loaded = [NSMutableDictionary dictionary];
    for (id key in (NSDictionary *)hosts) {
        if (loaded.count >= kMaxHosts) break;
        NSDictionary *e = ((NSDictionary *)hosts)[key];
        if (![key isKindOfClass:NSString.class] || ![e isKindOfClass:NSDictionary.class]) continue;
        if (![HostOfPage([@"https://" stringByAppendingString:key]) isEqualToString:key]) continue;
        id f = e[@"f"], l = e[@"l"], t = e[@"t"];
        if (![f isKindOfClass:NSNumber.class] || ![l isKindOfClass:NSNumber.class] || ![t isKindOfClass:NSNumber.class]) continue;
        loaded[key] = Entry([f boolValue], [l boolValue], [t doubleValue]);
    }
    [_lock lock]; [_map addEntriesFromDictionary:loaded]; [_lock unlock];
}

// Atomic write, only while `stamp` is current.
- (void)saveWithStamp:(uint64_t)stamp {
    [_lock lock]; NSDictionary *copy = [_map copy]; [_lock unlock];
    NSData *json = [NSJSONSerialization dataWithJSONObject:@{ @"version": @1, @"hosts": copy } options:0 error:nil];
    if (!json) return;
    NSURL *url = LabelsFileURL();
    [_fileLock lock];
    [_lock lock]; const BOOL ok = _epoch == stamp; [_lock unlock];
    if (ok) {
        [NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
                               withIntermediateDirectories:YES attributes:nil error:nil];
        [json writeToURL:url options:NSDataWritingAtomic error:nil];
    }
    [_fileLock unlock];
}

#pragma mark Hooks

- (void)startup {
    if (_started) return;
    _started = YES;
    [self load];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(listsChanged:)
                                               name:BCCatalogueDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(listsChanged:)
                                               name:BCWishlistDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter postNotificationName:BCLabelsDidChangeNotification object:self];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kStartupDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ [self requestRun]; });
}

- (void)shutdown {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_lock lock];
    _quit = YES;
    _epoch++;   // the running lookup stops at its next step
    [_lock unlock];
}

- (void)listsChanged:(NSNotification *)note { [self requestRun]; }

#pragma mark Run

- (uint64_t)currentStamp {
    [_lock lock]; const uint64_t s = _epoch; [_lock unlock];
    return s;
}

// One run at a time; a request during a run makes it look again at the end.
- (void)requestRun {
    [_lock lock];
    if (_quit) { [_lock unlock]; return; }
    if (_running) { _rescan = YES; [_lock unlock]; return; }
    _running = YES;
    _rescan = NO;
    const uint64_t stamp = _epoch;
    [_lock unlock];
    dispatch_async(_work, ^{ @autoreleasepool { [self runWithStamp:stamp]; } });
}

// host -> seller name of the hosts in the public lists without a valid answer, purchases first.
- (NSArray<NSArray<NSString *> *> *)pending {
    const NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSMutableArray *lists = [NSMutableArray arrayWithObject:BCCatalogue.shared.albums];
    [lists addObject:BCWishlist.shared.albums];
    for (NSArray<BCAlbum *> *list in lists) {
        for (BCAlbum *a in list) {
            NSString *host = HostOfPage(a.pageURL);
            if (!host || a.labelName.length == 0 || [seen containsObject:host]) continue;
            [seen addObject:host];
            [_lock lock]; NSDictionary *e = _map[host]; [_lock unlock];
            if (e && bclabel::answerValid([e[@"t"] doubleValue], now)) continue;
            [out addObject:@[host, a.labelName]];
        }
    }
    return out;
}

- (BOOL)loadsIdle {
    return !BCCatalogue.shared.refreshing && !BCWishlist.shared.refreshing;
}

// Stores an answer; marks the change when the label value moved.
- (void)store:(bclabel::Answer)answer host:(NSString *)host {
    NSDictionary *e = Entry(answer != bclabel::Answer::NotFound, answer == bclabel::Answer::Label,
                            [NSDate date].timeIntervalSince1970);
    [_lock lock];
    if (Flag(_map[host][@"l"]) != Flag(e[@"l"])) _dirty = YES;
    _map[host] = e;
    [_lock unlock];
}

- (void)publishWithStamp:(uint64_t)stamp {
    [self saveWithStamp:stamp];
    [_lock lock];
    const BOOL changed = _dirty && _epoch == stamp;
    _dirty = NO;
    [_lock unlock];
    if (!changed) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter postNotificationName:BCLabelsDidChangeNotification object:self];
    });
}

- (void)runWithStamp:(uint64_t)stamp {
    BOOL (^current)(void) = ^BOOL { return [self currentStamp] == stamp; };
    BCClient *client = BCClient.shared;
    for (;;) {
        // Never competes with the purchases or the wishlist: waits until both have been idle for a while.
        for (;;) {
            if (!current()) return;
            if ([self loadsIdle]) {
                if (!Pause(kSettle, current)) return;
                if ([self loadsIdle]) break;
            } else if (!Pause(1, current)) return;
        }
        int failedInRow = 0;
        size_t sincePublish = 0;
        BOOL stopped = NO;
        for (NSArray<NSString *> *item in [self pending]) {
            if (!current()) return;
            NSString *host = item[0];
            __block NSData *body = nil;
            BCResult r;
            BOOL refused = NO, gaveUp = NO;
            NSTimeInterval since = 0;
            for (;;) {   // a 429 waits for the gate and repeats this item
                r = [client publicSearchSeller:item[1] data:&body isCancelled:^BOOL { return !current(); }];
                if (r != BCResultRateLimited || !current()) break;
                const NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
                if (!refused) { refused = YES; since = now; }
                if (bcwish::refusalExpired(since, now)) { gaveUp = YES; break; }
            }
            if (!current()) return;
            if (gaveUp) { stopped = YES; break; }
            bclabel::Answer answer = bclabel::Answer::Unreadable;
            if (r == BCResultOK) answer = [BCLabelParser answerFromData:body host:host];
            const BOOL kept = bclabel::keepAnswer(answer);
            failedInRow = bcwish::nextFailureRun(failedInRow, !kept);
            if (kept) {
                [self store:answer host:host];
                if (bclabel::publishDue(++sincePublish)) { sincePublish = 0; [self publishWithStamp:stamp]; }
            }
            if (bcwish::tooManyFailures(failedInRow)) { stopped = YES; break; }
            if (!Pause(bclabel::kPause, current)) return;
        }
        [self publishWithStamp:stamp];
        [_lock lock];
        const BOOL again = !stopped && _rescan && !_quit;
        _rescan = NO;
        if (!again) _running = NO;
        [_lock unlock];
        if (!again) return;
    }
}

@end

#pragma mark - Startup hook

namespace {
class bc_labels_initquit : public initquit {
public:
    void on_init() override { @autoreleasepool { [[BCLabels shared] startup]; } }
    void on_quit() override { @autoreleasepool { [[BCLabels shared] shutdown]; } }
};
FB2K_SERVICE_FACTORY(bc_labels_initquit);
}
