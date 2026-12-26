//
//  AlbumArtCacheTests.mm
//  foo_simplaylist_mac
//
//  The art cache from a panel's wish to the image it draws, with its real queues, a store in a temporary directory and a
//  foobar2000 of the test's own (Tests/FakeSdkArt): what is read, fetched, kept, announced and asked again, what a clear, a
//  mount and a change of tags do, and what's left of it all when foobar2000 quits. The cases of a quit close the process's
//  gate, so each runs in a process of its own: this binary again, with the case's name.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkArt
// TEST_DEPS: src/Core/ArtPlatform.mm src/Core/ArtImage.mm ../../core/simplaylist/fb2k/ArtHostTracks.cpp src/Core/SimPlaylistNotifications.mm src/UI/AlbumArtPlaceholder.mm
// TEST_FRAMEWORKS: AppKit CoreGraphics

#import <Cocoa/Cocoa.h>
#import "../src/Core/AlbumArtCache.h"
#import "../src/Core/ArtImage.h"
#import "../src/Core/ArtPlatform.h"
#import "../src/Core/ArtWashImage.h"
#import "../src/Core/SimPlaylistNotifications.h"
#import "../src/Core/ArtStorePlatform.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/LayoutCache.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/PanelCovers.h"
#include "simplaylist/fb2k/ArtHostTracks.h"
#import "../src/UI/AlbumArtPlaceholder.h"
#import "Bridge.h"
#import "TestHarness.h"

#include <algorithm>
#include <condition_variable>
#include <functional>
#include <map>
#include <mutex>
#include <optional>
#include <set>
#include <string>
#include <vector>

using namespace simplaylist::art;

// What a panel asks of the cache, as these cases put it.
struct ArtWant {
    std::string key;
    metadb_handle_ptr payload;
};
@interface AlbumArtCache (Asking)
@property (nonatomic, readonly) uint64_t generation;
@end
@implementation AlbumArtCache (Asking)
- (uint64_t)newPanel { return simplaylist::coverSource().newPanel(); }
- (void)setWantedVisible:(std::vector<ArtWant>)visible overscan:(std::vector<ArtWant>)overscan forPanel:(uint64_t)panel {
    const auto wants = [](const std::vector<ArtWant> &list) {
        std::vector<CoverSource::Want> out;
        for (const ArtWant &want : list) out.push_back({want.key, makeArtJob(want.payload, simplaylist::hostQuitGate())});
        return out;
    };
    simplaylist::coverSource().setWanted(panel, wants(visible), wants(overscan));
}
- (BOOL)isKey:(const std::string &)key wantedByPanel:(uint64_t)panel { return simplaylist::coverSource().isWanted(panel, key); }
- (NSImage *)cachedImageForKey:(const std::string &)key { return imageOf(simplaylist::coverSource().cached(key)); }
- (BOOL)isKeyOutOfDate:(const std::string &)key { return simplaylist::coverSource().isOutOfDate(key); }
- (NSImage *)standInImageForCover:(const std::string &)cover pixels:(int)pixels {
    return imageOf(simplaylist::coverSource().standIn(cover, pixels));
}
- (BOOL)hasNoImageForCover:(const std::string &)cover { return simplaylist::coverSource().hasNoImage(cover); }
- (BOOL)hasConfirmedNoArtForCover:(const std::string &)cover { return simplaylist::coverSource().hasConfirmedNoArt(cover); }
- (uint64_t)generation { return simplaylist::coverSource().generation(); }
@end

// --- foobar2000 ---

namespace {

enum class Says { Image, NotFound, UnsupportedEntry, UnsupportedFormat, IoError, Empty, Aborts };

struct HostTrack {
    Says says = Says::NotFound;
    std::vector<uint8_t> bytes;
    std::vector<std::string> paths;
    bool pathsFail = false;
    bool exists = true;
    bool existsFails = false;
    bool noHandler = false;
    bool held = false;  // the host call waits, until it's let go or aborted
};

std::mutex g_mutex;
std::condition_variable g_changed;
std::map<std::string, HostTrack> g_host;
std::vector<std::string> g_asked;  // every call, in order
std::vector<std::string> g_console;
int g_inside = 0, g_mostInside = 0, g_aborted = 0;
bool g_albumColors = false;
std::string g_root;
std::vector<std::string> g_announced;  // on main; "*" for all covers

}  // namespace

namespace fake_art {

Art art(const std::string &track, abort_callback &abort) {
    std::unique_lock<std::mutex> lock(g_mutex);
    g_asked.push_back(track);
    g_inside++;
    g_mostInside = std::max(g_mostInside, g_inside);
    g_changed.notify_all();
    while (g_host[track].held && !abort.is_aborting()) g_changed.wait_for(lock, std::chrono::milliseconds(2));
    g_inside--;
    g_changed.notify_all();
    if (abort.is_aborting()) {
        g_aborted++;
        throw foobar2000_io::exception_aborted();
    }
    const HostTrack answer = g_host[track];
    switch (answer.says) {
        case Says::Image: return {answer.bytes, answer.paths, answer.pathsFail};
        case Says::Empty: return {{}, answer.paths, answer.pathsFail};
        case Says::NotFound: throw exception_album_art_not_found();
        case Says::UnsupportedEntry: throw exception_album_art_unsupported_entry();
        case Says::UnsupportedFormat: throw exception_album_art_unsupported_format();
        case Says::IoError: throw foobar2000_io::exception_io();
        case Says::Aborts: throw foobar2000_io::exception_aborted();
    }
    return {};
}

bool exists(const std::string &track, abort_callback &) {
    std::lock_guard<std::mutex> lock(g_mutex);
    const HostTrack answer = g_host[track];
    if (answer.noHandler) throw foobar2000_io::exception_io_no_handler_for_path();
    if (answer.existsFails) throw foobar2000_io::exception_io();
    return answer.exists;
}

void console(const std::string &line) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_console.push_back(line);
}

int64_t configInt(const std::string &key, int64_t value) {
    return key.find("album_colors") != std::string::npos ? (g_albumColors ? 1 : 0) : value;
}

}  // namespace fake_art

namespace {
struct Console final : jl::Log {
    std::string prefix;
    void line(std::string_view text) override { fake_art::console(prefix + " " + std::string(text)); }
};
}  // namespace
std::shared_ptr<jl::Log> jl::fb2kx::makeConsoleLog(const char *prefix) {
    auto log = std::make_shared<Console>();
    log->prefix = prefix;
    return log;
}

namespace simplaylist::art {
ArtStore &artStoreForTest() {
    static ArtStore *store = [] {
        ArtStore::Limits limits;
        limits.minFreeBytes = 0;
        return new ArtStore(g_root + "/art", limits, hostQuitGate(), artStorePlatform(nullptr));
    }();
    return *store;
}
}  // namespace simplaylist::art
simplaylist::art::ArtStore &simplaylist::artStore() { return simplaylist::art::artStoreForTest(); }

namespace {

// --- Rows of the store, from the test's thread while the lane has nothing to do ---

void writeRow(const std::string &cover, NSData *payload, uint64_t hash, ArtKind kind, bool seen = false) {
    ArtEntry entry;
    entry.kind = kind;
    entry.noArtSeen = seen;
    entry.sourceHash = hash;
    if (payload) entry.payload = std::make_shared<const jl::Bytes>(jl::bytes(payload));
    CHECK(simplaylist::artStore().write(cover, entry), "the fixture: a row");
}
std::optional<ArtStore::Header> row(const std::string &cover) { return simplaylist::artStore().header(cover); }

// --- Pictures ---

struct Colour {
    int r, g, b;
};
constexpr Colour kRed{200, 30, 30}, kGreen{30, 180, 40}, kBlue{30, 40, 200};

NSData *picture(Colour c, int side = 300) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:side pixelsHigh:side
                                                                 bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO
                                                                colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    for (int y = 0; y < side; y++) {
        for (int x = 0; x < side; x++) {
            unsigned char *p = rep.bitmapData + y * rep.bytesPerRow + x * 3;
            p[0] = (unsigned char)c.r;
            p[1] = (unsigned char)c.g;
            p[2] = (unsigned char)c.b;
        }
    }
    return [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}
std::vector<uint8_t> bytesOf(NSData *data) {
    const uint8_t *at = (const uint8_t *)data.bytes;
    return std::vector<uint8_t>(at, at + data.length);
}
uint64_t hashOf(NSData *data) { return artSourceHash(data.bytes, data.length); }
// What the store holds of a source.
NSData *stored(NSData *source, ArtKind *kind) { return artEncode(artForStore(artFromBytes(source)), kind); }

NSBitmapImageRep *bitmapOf(NSImage *image) {
    for (NSImageRep *rep in image.representations) {
        if ([rep isKindOfClass:[NSBitmapImageRep class]]) return (NSBitmapImageRep *)rep;
    }
    return nil;
}
bool shows(NSImage *image, Colour c, int side) {
    NSBitmapImageRep *rep = bitmapOf(image);
    if (!rep || rep.pixelsWide != side || rep.pixelsHigh != side) return false;
    // The strongest channel says which of the three it is, whatever the colour spaces did to it.
    const unsigned char *p = rep.bitmapData + (side / 2) * rep.bytesPerRow + (side / 2) * 4;
    const int strongest = p[0] > p[1] && p[0] > p[2] ? 0 : (p[1] > p[2] ? 1 : 2);
    const int want = c.r > c.g && c.r > c.b ? 0 : (c.g > c.b ? 1 : 2);
    return strongest == want;
}

// --- Driving it ---

AlbumArtCache *cache() { return [AlbumArtCache sharedCache]; }

bool waitFor(const std::function<bool()> &done, double seconds = 20) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (!done()) {
        if (limit.timeIntervalSinceNow < 0) return false;
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.002]];
        }
    }
    return true;
}
// The lane has done what it was given before this, and main what the lane sent it.
void throughTheLane() {
    __block bool back = false;
    [cache() artStoreBytesWithCompletion:^(uint64_t) { back = true; }];
    CHECK(waitFor(^{ return (bool)(back); }), "the lane answers");
}
// Time for something that mustn't happen: the lane and main twice over, and a while for a worker.
void settle() {
    throughTheLane();
    waitFor([] { return false; }, 0.12);
    throughTheLane();
}

metadb_handle_ptr trackAt(const std::string &path, uint32_t subsong = 0, const std::string &album = "", const std::string &artist = "") {
    auto handle = std::make_shared<metadb_handle>();
    handle->track = {path, subsong, album, artist};
    return handle;
}
std::string coverOf(const std::string &path, uint32_t subsong = 0) { return artStoreKey(path.c_str(), subsong); }
std::string pathOf(const std::string &name) { return "mac-volume://A1/music/" + name + ".flac"; }
ArtWant want(const std::string &path, int pixels) { return ArtWant{artSizeKey(coverOf(path), pixels), trackAt(path)}; }
std::string keyOf(const std::string &path, int pixels) { return artSizeKey(coverOf(path), pixels); }

void hostSays(const std::string &path, HostTrack answer) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_host[path] = std::move(answer);
    g_changed.notify_all();
}
HostTrack image(NSData *data) {
    HostTrack t;
    t.says = Says::Image;
    t.bytes = bytesOf(data);
    return t;
}
HostTrack says(Says what) {
    HostTrack t;
    t.says = what;
    return t;
}
HostTrack held(HostTrack t) {
    t.held = true;
    return t;
}
void letGo(const std::string &path) {
    std::lock_guard<std::mutex> lock(g_mutex);
    g_host[path].held = false;
    g_changed.notify_all();
}
int asked(const std::string &path) {
    std::lock_guard<std::mutex> lock(g_mutex);
    return (int)std::count(g_asked.begin(), g_asked.end(), path);
}
int inside() {
    std::lock_guard<std::mutex> lock(g_mutex);
    return g_inside;
}
int announced(const std::string &cover) { return (int)std::count(g_announced.begin(), g_announced.end(), cover); }
size_t consoleLines(const std::string &part) {
    std::lock_guard<std::mutex> lock(g_mutex);
    return (size_t)std::count_if(g_console.begin(), g_console.end(), [&](const std::string &l) { return l.find(part) != std::string::npos; });
}

uint64_t g_panel = 0;
void wish(std::vector<ArtWant> visible, std::vector<ArtWant> overscan = {}, uint64_t panel = 0) {
    [cache() setWantedVisible:std::move(visible) overscan:std::move(overscan) forPanel:panel ? panel : g_panel];
}
bool answered(const std::string &path) { return announced(coverOf(path)) > 0; }

void quiet() {
    wish({});
    CHECK(waitFor([] { return inside() == 0; }), "nobody's in the host");
    settle();
    g_announced.clear();
}

// --- The cases ---

void testHit() {
    g_context = "a cover the store has";
    const std::string path = pathOf("hit");
    NSData *source = picture(kRed);
    ArtKind kind = ArtKind::NoArt;
    NSData *payload = stored(source, &kind);
    writeRow(coverOf(path), payload, hashOf(source), kind);
    hostSays(path, image(source));

    CHECK([cache() cachedImageForKey:keyOf(path, 64)] == nil, "nothing in memory yet");
    wish({want(path, 64)});
    CHECK([cache() isKey:keyOf(path, 64) wantedByPanel:g_panel], "it's on the panel's list");
    CHECK([cache() isWaitingForArtInView], "and in view with no answer");
    CHECK(waitFor([&] { return answered(path); }), "an answer");
    CHECK(shows([cache() cachedImageForKey:keyOf(path, 64)], kRed, 64), "the cover, at that size");
    CHECK(![cache() isKey:keyOf(path, 64) wantedByPanel:g_panel] && ![cache() isWaitingForArtInView], "off the list");
    CHECK(![cache() isKeyOutOfDate:keyOf(path, 64)], "up to date");
    CHECK(waitFor([&] { return asked(path) == 1; }), "it's fetched once a session, in case it has changed");
    settle();
    CHECK_EQ(announced(coverOf(path)), 1, "the same bytes change nothing");

    NSImage *held = [cache() cachedImageForKey:keyOf(path, 64)];
    CHECK([cache() cachedImageForKey:keyOf(path, 64)] == held, "the same object each time");
    CHECK([cache() cachedImageForKey:keyOf(path, 100)] == nil, "not at another size");
    CHECK([cache() standInImageForCover:coverOf(path) pixels:100] == held, "but it stands in there");
    wish({want(path, 100)});
    CHECK(waitFor([&] { return [cache() cachedImageForKey:keyOf(path, 100)] != nil; }), "read again at the other size");
    settle();
    CHECK_EQ(asked(path), 1, "with no second fetch");
    CHECK(shows([cache() standInImageForCover:coverOf(path) pixels:80], kRed, 100), "a larger one stands in first");
    quiet();
}

void testMiss() {
    g_context = "a cover the store hasn't got";
    const std::string path = pathOf("miss");
    NSData *source = picture(kGreen);
    hostSays(path, image(source));
    wish({want(path, 64), want(path, 128)});
    CHECK(waitFor([&] { return [cache() cachedImageForKey:keyOf(path, 64)] && [cache() cachedImageForKey:keyOf(path, 128)]; }),
          "both sizes come");
    CHECK(shows([cache() cachedImageForKey:keyOf(path, 128)], kGreen, 128), "the cover");
    settle();
    CHECK_EQ(asked(path), 1, "from one fetch");
    const auto kept = row(coverOf(path));
    CHECK(kept && kept->kind == ArtKind::Jpeg && kept->sourceHash == hashOf(source) && !kept->noArtSeen, "and it's in the store");
    quiet();
}

void testNoArt() {
    g_context = "no art";
    const std::string none = pathOf("none"), entry = pathOf("no-entry"), format = pathOf("no-format"), empty = pathOf("empty");
    const std::string stream = "tidal://track/1", away = pathOf("away"), unsure = pathOf("unsure"), broken = pathOf("broken");
    const std::string junk = pathOf("junk"), aborts = pathOf("aborts"), damaged = pathOf("damaged");
    hostSays(none, says(Says::NotFound));
    hostSays(entry, says(Says::UnsupportedEntry));
    hostSays(format, says(Says::UnsupportedFormat));
    hostSays(empty, says(Says::Empty));
    HostTrack t = says(Says::NotFound);
    t.noHandler = true;
    hostSays(stream, t);
    t = says(Says::NotFound);
    t.exists = false;
    hostSays(away, t);
    t.existsFails = true;
    hostSays(unsure, t);
    hostSays(broken, says(Says::IoError));
    t = says(Says::Image);
    t.bytes = {'n', 'o', ' ', 'i', 'm', 'a', 'g', 'e'};
    hostSays(junk, t);
    hostSays(aborts, says(Says::Aborts));
    NSData *png = picture(kRed);
    const NSRange data = [png rangeOfData:[@"IDAT" dataUsingEncoding:NSASCIIStringEncoding] options:0 range:NSMakeRange(0, png.length)];
    hostSays(damaged, image([png subdataWithRange:NSMakeRange(0, data.location + data.length + 16)]));

    const struct {
        std::string path;
        bool confirmed;
        const char *what;
    } kRows[] = {
        {none, true, "not found"},
        {entry, true, "an entry the format can't have"},
        {format, true, "a format with no art"},
        {empty, true, "art of no bytes"},
        {stream, true, "a scheme with no filesystem, whose answer stands"},
        {junk, true, "bytes that are no image"},
        {away, false, "not found, and the track isn't there either"},
        {unsure, false, "not found, and the track can't be asked for"},
        {broken, false, "a read error"},
        {aborts, false, "an abort nobody here sent"},
        {damaged, false, "an image that won't render"},
    };
    for (const auto &r : kRows) {
        wish({want(r.path, 64)});
        CHECK(waitFor([&] { return answered(r.path); }), r.what);
        CHECK([cache() hasNoImageForCover:coverOf(r.path)], r.what);
        CHECK([cache() hasConfirmedNoArtForCover:coverOf(r.path)] == r.confirmed, r.what);
        const auto kept = row(coverOf(r.path));
        CHECK(kept.has_value() == r.confirmed && (!kept || kept->kind == ArtKind::NoArt), r.what);
        CHECK([cache() cachedImageForKey:keyOf(r.path, 64)] == nil, r.what);
    }
    CHECK([AlbumArtCache placeholderImage] == [AlbumArtPlaceholder placeholderImage], "the view's own placeholder");
    quiet();
}

void testStoredNoArt() {
    g_context = "a stored word that there's none";
    const std::string path = pathOf("stored-none");
    writeRow(coverOf(path), nil, 0, ArtKind::NoArt);
    hostSays(path, held(image(picture(kBlue))));
    wish({want(path, 64)});
    CHECK(waitFor([&] { return answered(path); }), "an answer with nothing from the host");
    CHECK([cache() hasConfirmedNoArtForCover:coverOf(path)], "none");
    CHECK(waitFor([&] { return asked(path) == 1; }), "and it's asked about");
    letGo(path);
    CHECK(waitFor([&] { return announced(coverOf(path)) == 2; }), "there's one now");
    CHECK(![cache() hasNoImageForCover:coverOf(path)], "so it's no longer known to have none");
    wish({want(path, 64)});
    CHECK(waitFor([&] { return shows([cache() cachedImageForKey:keyOf(path, 64)], kBlue, 64); }), "and the next ask shows it");
    quiet();
}

void testGuard() {
    g_context = "art from another folder";
    NSData *source = picture(kRed);
    const std::string stub = pathOf("a/stub"), own = pathOf("b/own"), scans = pathOf("c/scans"), fails = pathOf("d/fails");
    HostTrack t = image(source);
    t.paths = {"mac-volume://A1/stubs/none.jpg"};
    hostSays(stub, t);
    t.paths = {"mac-volume://A1/stubs/none.jpg", "mac-volume://A1/music/b/cover.jpg"};
    hostSays(own, t);
    t.paths = {"mac-volume://A1/music/c/scans/front.jpg"};
    hostSays(scans, t);
    t.paths = {"mac-volume://A1/stubs/none.jpg"};
    t.pathsFail = true;
    hostSays(fails, t);
    wish({want(stub, 64), want(own, 64), want(scans, 64), want(fails, 64)});
    CHECK(waitFor([&] { return answered(stub) && answered(own) && answered(scans) && answered(fails); }), "answers");
    CHECK([cache() hasConfirmedNoArtForCover:coverOf(stub)], "a library-wide stub isn't the track's");
    CHECK([cache() cachedImageForKey:keyOf(own, 64)] != nil, "one source of its own is enough");
    CHECK([cache() cachedImageForKey:keyOf(scans, 64)] != nil, "a folder in it counts");
    CHECK([cache() cachedImageForKey:keyOf(fails, 64)] != nil, "and so does art that can't say where it's from");
    quiet();
}

void testCoverFiles() {
    g_context = "cover files beside the track";
    NSFileManager *fm = [NSFileManager defaultManager];
    const auto folder = [&](const char *name) {
        NSString *path = [@(g_root.c_str()) stringByAppendingPathComponent:@(name)];
        [fm createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
        return path;
    };
    const auto put = [](NSString *folder, NSString *name, NSData *data) {
        CHECK([data writeToFile:[folder stringByAppendingPathComponent:name] atomically:NO], "the fixture: a file");
    };
    const auto trackIn = [](NSString *folder) { return std::string("file://") + folder.UTF8String + "/01.flac"; };
    NSData *red = picture(kRed), *green = picture(kGreen), *blue = picture(kBlue);
    NSData *cut = [red subdataWithRange:NSMakeRange(0, 60)];

    NSString *plain = folder("plain");
    put(plain, @"cover.jpg", red);
    put(plain, @"folder.jpg", green);
    NSString *named = folder("named");
    put(named, @"cover.jpg", red);
    put(named, @"Blue Album.png", blue);
    NSString *second = folder("second");
    put(second, @"cover.jpg", cut);
    put(second, @"folder.jpg", green);
    NSString *onlyBad = folder("only bad");
    put(onlyBad, @"cover.jpg", cut);
    NSString *thenHost = folder("then host");
    put(thenHost, @"cover.jpg", cut);
    NSString *text = folder("text");
    put(text, @"cover.jpg", [@"no image" dataUsingEncoding:NSUTF8StringEncoding]);
    NSString *nested = folder("nested");
    folder("nested/cover.jpg");
    NSString *percent = folder("a%20b");
    put(percent, @"cover.jpg", red);
    folder("a b");
    put(folder("a b"), @"cover.jpg", green);
    NSString *large = folder("large");
    put(large, @"cover.jpg", red);
    NSFileHandle *grow = [NSFileHandle fileHandleForWritingAtPath:[large stringByAppendingPathComponent:@"cover.jpg"]];
    [grow truncateFileAtOffset:128 * 1024 * 1024 + 1];
    [grow closeFile];
    NSString *linked = [@(g_root.c_str()) stringByAppendingPathComponent:@"linked"];
    [fm createSymbolicLinkAtPath:linked withDestinationPath:plain error:nil];

    hostSays(trackIn(thenHost), image(blue));
    const auto ask = [&](NSString *in, const char *album = "", const char *artist = "") {
        wish({ArtWant{keyOf(trackIn(in), 64), trackAt(trackIn(in), 0, album, artist)}});
        CHECK(waitFor([&] { return answered(trackIn(in)); }), in.lastPathComponent.UTF8String);
        return [cache() cachedImageForKey:keyOf(trackIn(in), 64)];
    };
    CHECK(shows(ask(plain), kRed, 64), "cover.jpg before folder.jpg");
    CHECK_EQ(asked(trackIn(plain)), 0, "and the host isn't asked");
    CHECK(shows(ask(named, "Blue Album", "Someone"), kBlue, 64), "the album's own name first");
    CHECK(shows(ask(second), kGreen, 64), "one cut short gives way to the next name");
    CHECK(shows(ask(thenHost), kBlue, 64), "and then to the host");
    CHECK(ask(onlyBad) == nil && [cache() hasNoImageForCover:coverOf(trackIn(onlyBad))] &&
              ![cache() hasConfirmedNoArtForCover:coverOf(trackIn(onlyBad))],
          "alone, it's no word that there's none");
    CHECK(ask(text) == nil && [cache() hasNoImageForCover:coverOf(trackIn(text))], "a text file in a cover's name");
    CHECK(ask(nested) == nil && [cache() hasConfirmedNoArtForCover:coverOf(trackIn(nested))], "a folder in that name is no cover");
    CHECK(shows(ask(percent), kRed, 64), "a folder really called a%20b");
    CHECK(shows(ask(linked), kRed, 64), "through a link");
    CHECK(ask(large) == nil && ![cache() hasConfirmedNoArtForCover:coverOf(trackIn(large))], "one over 128 MiB isn't read");
    CHECK_EQ(consoleLines("[SimPlaylist] Cover file over 128 MiB, not read: "), 1, "said once, for its names in both cases");
    quiet();
}

void testRecheck() {
    g_context = "a cover that has changed";
    const std::string path = pathOf("changed");
    NSData *before = picture(kRed), *after = picture(kBlue);
    ArtKind kind = ArtKind::NoArt;
    NSData *payload = stored(before, &kind);
    writeRow(coverOf(path), payload, hashOf(before), kind, true);
    hostSays(path, held(image(after)));
    wish({want(path, 64)});
    CHECK(waitFor([&] { return answered(path); }), "the old one shows first");
    CHECK(shows([cache() cachedImageForKey:keyOf(path, 64)], kRed, 64), "from the store");
    letGo(path);
    CHECK(waitFor([&] { return announced(coverOf(path)) == 2; }), "other bytes are announced");
    CHECK([cache() isKeyOutOfDate:keyOf(path, 64)], "what's held is out of date");
    CHECK(shows([cache() cachedImageForKey:keyOf(path, 64)], kRed, 64), "and still drawn");
    const auto kept = row(coverOf(path));
    CHECK(kept && kept->sourceHash == hashOf(after) && !kept->noArtSeen, "the row is the new one's");
    wish({want(path, 64)});
    CHECK(waitFor([&] { return shows([cache() cachedImageForKey:keyOf(path, 64)], kBlue, 64); }), "the new one comes");
    CHECK(![cache() isKeyOutOfDate:keyOf(path, 64)], "up to date");
    CHECK_EQ(asked(path), 1, "from the store");
    quiet();
}

void testNotFoundTwice() {
    g_context = "an image the host no longer finds";
    const std::string first = pathOf("gone-once"), second = pathOf("gone-twice");
    NSData *source = picture(kRed);
    ArtKind kind = ArtKind::NoArt;
    NSData *payload = stored(source, &kind);
    writeRow(coverOf(first), payload, hashOf(source), kind);
    writeRow(coverOf(second), payload, hashOf(source), kind, true);
    hostSays(first, says(Says::NotFound));
    hostSays(second, held(says(Says::NotFound)));

    wish({want(first, 64)});
    CHECK(waitFor([&] { return asked(first) == 1; }), "asked");
    settle();
    CHECK([cache() cachedImageForKey:keyOf(first, 64)] != nil && announced(coverOf(first)) == 1, "the first time it stays");
    CHECK(row(coverOf(first)) && row(coverOf(first))->kind == ArtKind::Jpeg && row(coverOf(first))->noArtSeen, "with a note in its row");
    metadb_handle_list changed;
    changed.add_item(trackAt(first));
    [AlbumArtCache tracksDidChange:changed];
    CHECK(waitFor([&] { return asked(first) == 2; }), "asked again after a change");
    settle();
    CHECK([cache() cachedImageForKey:keyOf(first, 64)] != nil && row(coverOf(first))->kind == ArtKind::Jpeg,
          "twice in one launch isn't enough");

    wish({want(second, 64)});
    CHECK(waitFor([&] { return [cache() cachedImageForKey:keyOf(second, 64)] != nil; }), "the other shows");
    letGo(second);
    CHECK(waitFor([&] { return announced(coverOf(second)) == 2; }), "noted in an earlier launch, it goes");
    CHECK([cache() cachedImageForKey:keyOf(second, 64)] == nil && [cache() hasConfirmedNoArtForCover:coverOf(second)], "from memory");
    CHECK(row(coverOf(second)) && row(coverOf(second))->kind == ArtKind::NoArt, "and from the store");
    quiet();
}

void testDamagedRow() {
    g_context = "a row that hashes right and is no image";
    const std::string path = pathOf("bad-row");
    writeRow(coverOf(path), [@"nothing to decode" dataUsingEncoding:NSUTF8StringEncoding], 5, ArtKind::Jpeg);
    hostSays(path, image(picture(kGreen)));
    wish({want(path, 64)});
    CHECK(waitFor([&] { return shows([cache() cachedImageForKey:keyOf(path, 64)], kGreen, 64); }), "it's fetched");
    CHECK(row(coverOf(path)) && row(coverOf(path))->sourceHash == hashOf(picture(kGreen)), "and written anew");
    quiet();
}

void testSlots() {
    g_context = "how many at once";
    std::vector<ArtWant> near, view;
    std::vector<std::string> paths;
    for (int i = 0; i < 10; i++) {
        const std::string n = pathOf("near" + std::to_string(i)), v = pathOf("view" + std::to_string(i));
        hostSays(n, held(says(Says::NotFound)));
        hostSays(v, held(says(Says::NotFound)));
        near.push_back(want(n, 64));
        view.push_back(want(v, 64));
        paths.push_back(n);
        paths.push_back(v);
    }
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        g_mostInside = 0;
    }
    wish({}, near);
    CHECK(waitFor([] { return inside() == 4; }), "near the view, four");
    settle();
    CHECK_EQ(inside(), 4, "and no more");
    wish(view, near);
    CHECK(waitFor([] { return inside() == 8; }), "a view gets the other four");
    settle();
    CHECK_EQ(inside(), 8, "eight in all");
    CHECK_EQ(asked(pathOf("view3")), 1, "in the view's order");
    CHECK_EQ(asked(pathOf("view4")), 0, "the fifth waits");
    letGo(pathOf("near0"));
    CHECK(waitFor([] { return asked(pathOf("view4")) == 1; }), "until a place is free");
    for (const std::string &path : paths) letGo(path);
    CHECK(waitFor([&] { return std::all_of(paths.begin(), paths.end(), [](const std::string &p) { return answered(p); }); }), "all answered");
    CHECK_EQ(g_mostInside, 8, "never more than eight");
    quiet();
}

void testPanels() {
    g_context = "two panels";
    const std::string mine = pathOf("mine"), theirs = pathOf("theirs");
    std::vector<ArtWant> busy;
    for (int i = 0; i < 8; i++) {
        hostSays(pathOf("busy" + std::to_string(i)), held(says(Says::NotFound)));
        busy.push_back(want(pathOf("busy" + std::to_string(i)), 64));
    }
    hostSays(mine, says(Says::NotFound));
    hostSays(theirs, says(Says::NotFound));
    wish(busy);
    CHECK(waitFor([] { return inside() == 8; }), "every place taken");
    const uint64_t other = [cache() newPanel];
    CHECK(other != g_panel && other != 0, "a number of its own");
    wish({want(mine, 64)});
    wish({want(theirs, 64)}, {}, other);
    CHECK([cache() isKey:keyOf(theirs, 64) wantedByPanel:other] && ![cache() isKey:keyOf(theirs, 64) wantedByPanel:g_panel], "each its own list");
    simplaylist::coverSource().removePanel(other);
    CHECK(![cache() isKey:keyOf(theirs, 64) wantedByPanel:other], "its keys are gone");
    CHECK([cache() isKey:keyOf(mine, 64) wantedByPanel:g_panel], "and the other's are as they were");
    for (int i = 0; i < 8; i++) letGo(pathOf("busy" + std::to_string(i)));
    CHECK(waitFor([&] { return answered(mine); }), "answered");
    settle();
    CHECK_EQ(asked(theirs), 0, "nobody asked for the closed panel's");
    quiet();
}

void testChangedTracks() {
    g_context = "a change of tags";
    const std::string seen = pathOf("tagged"), unseen = pathOf("never-seen");
    NSData *before = picture(kRed), *after = picture(kGreen);
    hostSays(seen, image(before));
    wish({want(seen, 64)});
    CHECK(waitFor([&] { return answered(seen); }), "seen");
    settle();
    CHECK_EQ(asked(seen), 1, "its fetch was its check");

    metadb_handle_list many;
    for (int i = 0; i < 2001; i++) many.add_item(trackAt(seen));
    [AlbumArtCache tracksDidChange:many];
    settle();
    CHECK_EQ(asked(seen), 1, "over 2,000 tracks wait for the next launch");

    hostSays(seen, image(after));
    metadb_handle_list changed;
    changed.add_item(trackAt(unseen));
    changed.add_item(trackAt(seen));
    [AlbumArtCache tracksDidChange:changed];
    CHECK(waitFor([&] { return announced(coverOf(seen)) == 2; }), "a cover that was seen is asked about again");
    CHECK([cache() isKeyOutOfDate:keyOf(seen, 64)], "and is out of date");
    CHECK_EQ(asked(unseen), 0, "one that wasn't, isn't");
    quiet();
}

void testClear() {
    g_context = "a clear";
    const std::string held1 = pathOf("clear-held"), out = pathOf("clear-out"), none = pathOf("clear-none");
    hostSays(held1, image(picture(kRed)));
    hostSays(none, says(Says::NotFound));
    wish({want(held1, 64), want(none, 64)});
    CHECK(waitFor([&] { return answered(held1) && answered(none); }), "one held, one known to have none");
    hostSays(out, held(image(picture(kBlue))));
    wish({want(out, 64)});
    CHECK(waitFor([&] { return asked(out) == 1; }), "one out");
    const uint64_t generation = [cache() generation];
    g_announced.clear();
    int abortedBefore;
    {
        std::lock_guard<std::mutex> lock(g_mutex);
        abortedBefore = g_aborted;
    }
    [cache() clearCache];
    CHECK([cache() generation] != generation, "the generation moves");
    CHECK_EQ(announced("*"), 1, "every panel hears of it, at once");
    CHECK([cache() cachedImageForKey:keyOf(held1, 64)] == nil && [cache() standInImageForCover:coverOf(held1) pixels:64] == nil, "memory is empty");
    CHECK(![cache() hasNoImageForCover:coverOf(none)], "nothing is known to be missing");
    CHECK(![cache() isKey:keyOf(out, 64) wantedByPanel:g_panel], "nothing is wanted");
    CHECK(waitFor([&] { std::lock_guard<std::mutex> lock(g_mutex); return g_aborted == abortedBefore + 1; }), "the one out is aborted");
    settle();
    CHECK(announced(coverOf(out)) == 0 && !row(coverOf(out)), "and delivers and writes nothing");
    wish({want(held1, 64)});
    CHECK(waitFor([&] { return [cache() cachedImageForKey:keyOf(held1, 64)] != nil; }), "the store still has the rest");
    CHECK(waitFor([&] { return asked(held1) == 2; }), "and what it has is checked again");

    __block bool done = false;
    [cache() clearArtStoreWithCompletion:^{ done = NSThread.isMainThread; }];
    CHECK([cache() cachedImageForKey:keyOf(held1, 64)] == nil, "clearing the store clears memory");
    CHECK(waitFor(^{ return (bool)(done); }), "the word comes on main");
    CHECK(!row(coverOf(held1)) && !row(coverOf(none)), "the rows are gone");
    __block uint64_t bytes = 1;
    [cache() artStoreBytesWithCompletion:^(uint64_t b) { bytes = b; }];
    CHECK(waitFor(^{ return (bool)(bytes == 0); }), "and take up nothing");
    wish({want(held1, 64)});
    CHECK(waitFor([&] { return [cache() cachedImageForKey:keyOf(held1, 64)] != nil; }), "it comes again");
    CHECK_EQ(asked(held1), 3, "from the host");
    quiet();
}

void testMount() {
    g_context = "a volume mounts";
    const std::string missing = pathOf("mount-missing"), shown = pathOf("mount-shown"), out = pathOf("mount-out");
    HostTrack t = says(Says::NotFound);
    t.exists = false;
    hostSays(missing, t);
    hostSays(shown, image(picture(kRed)));
    wish({want(missing, 64), want(shown, 64)});
    CHECK(waitFor([&] { return answered(missing) && answered(shown); }), "answers");
    hostSays(out, held(image(picture(kGreen))));
    wish({want(out, 64)});
    CHECK(waitFor([&] { return asked(out) == 1; }), "one out");
    const uint64_t generation = [cache() generation];
    g_announced.clear();
    [[[NSWorkspace sharedWorkspace] notificationCenter] postNotificationName:NSWorkspaceDidMountNotification object:nil];
    CHECK([cache() generation] != generation, "the generation moves");
    CHECK_EQ(announced("*"), 1, "every panel hears of it");
    CHECK(![cache() hasNoImageForCover:coverOf(missing)], "what's missing may be asked for again");
    CHECK([cache() cachedImageForKey:keyOf(shown, 64)] != nil, "what's held stays");
    CHECK_EQ(consoleLines("[SimPlaylist] A volume mounted: cleared 1 missing art key(s); cover art will be retried."), 1, "and it says so");
    letGo(out);
    CHECK(waitFor([&] { return answered(out); }), "a load from before it delivers");
    CHECK([cache() cachedImageForKey:keyOf(out, 64)] != nil && !row(coverOf(out)), "and doesn't write");
    wish({want(shown, 100)});
    CHECK(waitFor([&] { return asked(shown) == 2; }), "a cover read again is checked again");
    quiet();

    // A recheck in the host as it mounts asks again, as a held cover isn't read again.
    const std::string rechecked = pathOf("mount-recheck");
    NSData *source = picture(kRed);
    ArtKind kind = ArtKind::NoArt;
    NSData *payload = stored(source, &kind);
    writeRow(coverOf(rechecked), payload, hashOf(source), kind);
    hostSays(rechecked, held(image(picture(kBlue))));
    wish({want(rechecked, 64)});
    CHECK(waitFor([&] { return asked(rechecked) == 1; }), "its recheck is out");
    [[[NSWorkspace sharedWorkspace] notificationCenter] postNotificationName:NSWorkspaceDidMountNotification object:nil];
    letGo(rechecked);
    CHECK(waitFor([&] { return asked(rechecked) == 2; }), "asked again");
    CHECK(waitFor([&] { return [cache() isKeyOutOfDate:keyOf(rechecked, 64)]; }), "and the change is found");
    quiet();
}

void testAlbumColors() {
    g_context = "album colours";
    const std::string path = pathOf("wash");
    hostSays(path, image(picture(kRed)));
    wish({want(path, 64)});
    CHECK(waitFor([&] { return answered(path); }), "shown");
    CHECK(!washOf([cache() cachedImageForKey:keyOf(path, 64)], nullptr), "with none while they're off");
    const uint64_t generation = [cache() generation];
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    CHECK_EQ([cache() generation], generation, "another setting clears nothing");
    g_albumColors = true;
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    CHECK([cache() generation] != generation && [cache() cachedImageForKey:keyOf(path, 64)] == nil, "turned on, memory is cleared");
    const uint64_t on = [cache() generation];
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    CHECK_EQ([cache() generation], on, "once");
    wish({want(path, 64)});
    CHECK(waitFor([&] { return [cache() cachedImageForKey:keyOf(path, 64)] != nil; }), "it comes back");
    CHECK(washOf([cache() cachedImageForKey:keyOf(path, 64)], nullptr), "with its colours");
    CHECK(waitFor([&] { return asked(path) == 2; }), "from the store, and checked again");
    g_albumColors = false;
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    CHECK_EQ([cache() generation], on, "off clears nothing");
    quiet();
}

void testSweep() {
    g_context = "the sweep";
    const std::string temp = g_root + "/art/left.tmp";
    [[NSData data] writeToFile:@(temp.c_str()) atomically:NO];
    [AlbumArtCache sweepArtStore];
    CHECK(waitFor([&] { return ![[NSFileManager defaultManager] fileExistsAtPath:@(temp.c_str())]; }), "on the lane, what a crash left goes");
    quiet();
}

// --- A quit, in a process of its own ---

std::vector<std::string> filesOf(const std::string &folder) {
    std::vector<std::string> names;
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(folder.c_str()) error:nil]) names.push_back(name.UTF8String);
    std::sort(names.begin(), names.end());
    return names;
}

// As on_quit does it: the gate, then the cache, then the wait on main with nothing running there.
size_t quitNow() {
    simplaylist::hostShutdownGate().beginShutdown();
    [AlbumArtCache stopLoadsForHostShutdown];
    return simplaylist::hostShutdownGate().waitForDrain(std::chrono::seconds(10));
}

void quitWithLoads() {
    g_context = "quit with loads out and queued";
    std::vector<ArtWant> wants;
    std::vector<std::weak_ptr<metadb_handle>> tracks;
    for (int i = 0; i < 12; i++) {
        const std::string path = pathOf("quit" + std::to_string(i));
        hostSays(path, held(image(picture(kRed))));
        wants.push_back(want(path, 64));
        tracks.push_back(wants.back().payload);
    }
    wish(std::move(wants));
    CHECK(waitFor([] { return inside() == 8; }), "eight are in the host");
    const auto before = filesOf(g_root + "/art");
    g_announced.clear();
    CHECK_EQ(quitNow(), 0, "everybody leaves the host");
    CHECK_EQ(g_aborted, 8, "each on its abort");
    CHECK(std::all_of(tracks.begin(), tracks.end(), [](const auto &t) { return t.expired(); }), "and no track is held any more");
    wish({want(pathOf("late"), 64)});
    waitFor([] { return false; }, 0.3);
    CHECK_EQ(g_asked.size(), 8, "nothing starts after it");
    CHECK(g_announced.empty(), "nothing is announced");
    CHECK(filesOf(g_root + "/art") == before, "nothing is written");
}

void quitWithRechecks() {
    g_context = "quit with rechecks out and queued";
    NSData *source = picture(kRed);
    ArtKind kind = ArtKind::NoArt;
    NSData *payload = stored(source, &kind);
    std::vector<ArtWant> wants;
    std::vector<std::weak_ptr<metadb_handle>> tracks;
    for (int i = 0; i < 6; i++) {
        const std::string path = pathOf("quit" + std::to_string(i));
        writeRow(coverOf(path), payload, 1, kind);
        hostSays(path, held(image(source)));
        wants.push_back(want(path, 64));
        tracks.push_back(wants.back().payload);
    }
    wish(std::move(wants));
    CHECK(waitFor([] { return g_announced.size() == 6 && inside() == 1; }), "six shown, one recheck in the host");
    throughTheLane();
    CHECK_EQ(quitNow(), 0, "everybody leaves the host");
    CHECK_EQ(g_aborted, 1, "the one on its abort");
    CHECK(std::all_of(tracks.begin(), tracks.end(), [](const auto &t) { return t.expired(); }), "and no track is held any more");
    waitFor([] { return false; }, 0.3);
    CHECK_EQ(g_asked.size(), 1, "no other starts");
    CHECK_EQ(g_announced.size(), 6, "nothing more is announced");
    CHECK(row(coverOf(pathOf("quit0"))) && row(coverOf(pathOf("quit0")))->sourceHash == 1, "the rows are as they were");
}

// Suspended rechecks: a load is out, so none of them has started, and their places in the gate have to go all the same.
void quitWithBoth() {
    g_context = "quit with rechecks behind a load";
    NSData *source = picture(kRed);
    ArtKind kind = ArtKind::NoArt;
    NSData *payload = stored(source, &kind);
    hostSays(pathOf("load"), held(image(source)));
    wish({want(pathOf("load"), 64)});
    CHECK(waitFor([] { return inside() == 1; }), "a load is in the host");
    std::vector<ArtWant> wants;
    for (int i = 0; i < 4; i++) {
        const std::string path = pathOf("quit" + std::to_string(i));
        writeRow(coverOf(path), payload, 1, kind);
        hostSays(path, image(source));
        wants.push_back(want(path, 64));
    }
    wish(std::move(wants));
    CHECK(waitFor([] { return g_announced.size() == 4; }), "covers from the store");
    settle();
    CHECK_EQ(g_asked.size(), 1, "their rechecks wait for the load");
    metadb_handle_list changed;
    changed.add_item(trackAt(pathOf("quit0")));
    [AlbumArtCache tracksDidChange:changed];
    CHECK_EQ(quitNow(), 0, "everybody leaves the host");
    waitFor([] { return false; }, 0.3);
    CHECK_EQ(g_asked.size(), 1, "and none starts");
}

void quitWithNothing() {
    g_context = "quit before anything asked for art";
    simplaylist::hostShutdownGate().beginShutdown();
    [AlbumArtCache stopLoadsForHostShutdown];
    metadb_handle_list changed;
    changed.add_item(trackAt(pathOf("x")));
    [AlbumArtCache tracksDidChange:changed];
    CHECK_EQ(simplaylist::hostShutdownGate().waitForDrain(std::chrono::seconds(1)), 0, "nobody's there");
    CHECK(filesOf(g_root).empty(), "and nothing is made");
}

const std::map<std::string, void (*)()> kQuits = {
    {"loads", quitWithLoads}, {"rechecks", quitWithRechecks}, {"both", quitWithBoth}, {"nothing", quitWithNothing}};

void begin() {
    char pattern[] = "/tmp/spl_artcache_XXXXXX";
    g_root = mkdtemp(pattern);
    [[NSNotificationCenter defaultCenter] addObserverForName:SimPlaylistArtChangedNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        CHECK(NSThread.isMainThread, "announced on main");
        NSString *cover = note.userInfo[SimPlaylistArtChangedKey];
        g_announced.push_back(cover ? cover.UTF8String : "*");
    }];
}

}  // namespace

int main(int argc, char **argv) {
    @autoreleasepool {
        begin();
        const auto quit = argc > 1 ? kQuits.find(argv[1]) : kQuits.end();
        if (quit != kQuits.end()) {
            if (quit->first != "nothing") g_panel = [cache() newPanel];
            quit->second();
        } else {
            g_panel = [cache() newPanel];
            testHit();
            testMiss();
            testNoArt();
            testStoredNoArt();
            testGuard();
            testCoverFiles();
            testRecheck();
            testNotFoundTwice();
            testDamagedRow();
            testSlots();
            testPanels();
            testChangedTracks();
            testClear();
            testMount();
            testAlbumColors();
            testSweep();
            for (const auto &[name, run] : kQuits) {
                g_context = "a quit's own process: " + name;
                NSTask *task = [[NSTask alloc] init];
                task.executableURL = [NSURL fileURLWithPath:@(argv[0])];
                task.arguments = @[@(name.c_str())];
                CHECK([task launchAndReturnError:nil], "starts");
                [task waitUntilExit];
                CHECK_EQ(task.terminationStatus, 0, "passes");
            }
        }
        [[NSFileManager defaultManager] removeItemAtPath:@(g_root.c_str()) error:nil];
    }
    TEST_MAIN_END();
}
