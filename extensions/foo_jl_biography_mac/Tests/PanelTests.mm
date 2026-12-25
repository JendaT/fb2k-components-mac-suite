//
//  PanelTests.mm
//  foo_jl_biography_mac
//
//  The whole panel as foobar2000 has it: made by the layout element, moved by the callbacks of a player in memory, with the
//  Mac's views and network and a server in the test. The pictures and the lightbox only note what they are asked.
//

#import <Cocoa/Cocoa.h>
#include <foobar2000/SDK/foobar2000.h>
#import "../src/Core/ArtistImage.h"
#import "../src/Core/ArtistImageCache.h"
#import "../src/UI/ArtistGalleryView.h"
#import "../src/UI/LightboxWindowController.h"
#import "FakeServer.h"
#include "fb2k/SdkServices.h"

#pragma mark - Pictures and lightbox

static NSMutableArray<NSString *> *g_boxes;                        // "images from index", for each lightbox opened
static void (^g_dismiss)(void);

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation ArtistImageCache
+ (instancetype)shared {
    static ArtistImageCache *cache = [[ArtistImageCache alloc] init];
    return cache;
}
- (void)loadImageFromURL:(NSURL *)url size:(ArtistImageCacheSize)size completion:(void (^)(NSImage *, ArtistImageOutcome))completion {}
@end

@implementation LightboxWindowController
- (instancetype)initWithImages:(NSArray<ArtistImage *> *)images initialIndex:(NSUInteger)index {
    self = [super initWithWindow:nil];
    [g_boxes addObject:[NSString stringWithFormat:@"%@ from %lu", [[images valueForKeyPath:@"url.lastPathComponent"] componentsJoinedByString:@","],
                                                  (unsigned long)index]];
    return self;
}
- (void)showRelativeToWindow:(NSWindow *)window { g_dismiss = self.onDismiss; }
@end
#pragma clang diagnostic pop

#pragma mark - foobar2000

// core/fb2k needs all of the SDK, so its boundary is a short one here.
bool jl::fb2kx::guarded(const char *where, const std::function<void()> &f) noexcept {
    try { f(); return true; }
    catch (const std::exception &) { fake::console.push_back(where); return false; }
}

/// A track that lives as long as the program.
static metadb_handle *track(std::map<std::string, std::string> tags) {
    auto *made = new metadb_handle;
    made->known.tags.tags = std::move(tags);
    return made;
}
static metadb_handle *by(const char *artist) { return track({{"ARTIST", artist}}); }

static playlist_manager &lists() { return playlist_manager::fake(); }
static play_callback_static *player() { return fake::services<play_callback_static>().at(0); }
static playlist_callback_static *playlists() { return fake::services<playlist_callback_static>().at(0); }

static void selectionChanged(t_size list) {
    const pfc::bit_array_bittable none(0);
    playlists()->on_items_selection_change(list, none, none);
}
/// The only playlist, with this track selected, or none.
static void select(metadb_handle *track) {
    lists().playlists = {{}};
    if (track) lists().playlists[0] = {{{track, true}}, 0};
    lists().active = 0;
    selectionChanged(0);
}
static void stop() { player()->on_playback_stop(play_control::stop_reason_user); }

static NSViewController *newPanel() {
    ui_element_mac *element = fake::services<ui_element_mac>().at(0);
    NSViewController *panel = fb2k::unwrapNSObject(element->instantiate(fb2k::wrapNSObject(@{@"mode": @"full"})));
    panel.view.frame = NSMakeRect(0, 0, 320, 400);
    return panel;
}

#pragma mark - What the panel shows

static NSString *text(NSView *view, NSString *label) { return [[view valueForKey:label] stringValue]; }

static NSString *stripOf(NSView *content) {
    ArtistGalleryView *strip = [content valueForKey:@"galleryView"];
    if (strip.hidden) return @"no strip";
    if (strip.isLoading) return @"strip loads";
    return [@"strip " stringByAppendingString:[[strip.images valueForKeyPath:@"url.lastPathComponent"] componentsJoinedByString:@","] ?: @""];
}

/// Of each view that isn't hidden, its kind and its texts.
static NSString *shown(NSViewController *panel) {
    NSMutableArray<NSString *> *all = [NSMutableArray array];
    for (NSView *view in panel.view.subviews) {
        if (view.hidden) continue;
        NSString *kind = view.className;
        if ([kind isEqual:@"BiographyEmptyView"]) [all addObject:[@"empty: " stringByAppendingString:text(view, @"messageLabel")]];
        else if ([kind isEqual:@"BiographyLoadingView"]) [all addObject:[@"loading: " stringByAppendingString:text(view, @"messageLabel")]];
        else if ([kind isEqual:@"BiographyErrorView"]) [all addObject:[@"error: " stringByAppendingString:text(view, @"messageLabel")]];
        else if ([kind isEqual:@"BiographyContentView"]) {
            NSString *article = [[[view valueForKey:@"textView"] string] stringByReplacingOccurrencesOfString:@"\n\n" withString:@" | "];
            [all addObject:[NSString stringWithFormat:@"%@ | %@ | %@", article, text(view, @"sourceLabel"), stripOf(view)]];
        } else [all addObject:kind];
    }
    return [all componentsJoinedByString:@" + "];
}

static NSView *viewOf(NSViewController *panel, NSString *kind) {
    for (NSView *view in panel.view.subviews) if ([view.className isEqual:kind]) return view;
    return nil;
}

static void shows(NSViewController *panel, NSString *expected, NSString *what) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:30];
    while (![shown(panel) isEqual:expected] && limit.timeIntervalSinceNow > 0) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    same(shown(panel), expected, what);
}
/// Also after a while, longer than the panel waits for the next change.
static void staysAt(NSViewController *panel, NSString *expected, NSString *what) {
    pause_(0.6);
    same(shown(panel), expected, what);
}

static NSString *const kNothing = @"empty: No track playing";

/// Everything that an artist's lookup asks for, with this text and one picture.
static NSDictionary *services(NSString *artist, NSString *text) {
    return @{@"id": onlyOne(artist), @"lastfm": lastFm(artist, kId, text), @"fanarttv": fanart([artist stringByAppendingString:@".jpg"])};
}

#pragma mark - Tests

static void testServices() {
    ui_element_mac *element = fake::services<ui_element_mac>().at(0);
    for (const char *name : {"biography", "Artist Biography", "Biography", "artist_biography", "foo_jl_biography", "jl_biography"}) {
        check(element->match_name(name), @(name));
    }
    check(!element->match_name("BIOGRAPHY") && !element->match_name("") && !element->match_name("biograph"), @"no other name");
    check(element->get_name() == "Artist Biography", @"the element's name");
    const GUID id = element->get_guid(), known = {0x7A3E5B2D, 0x4C6F, 0x8E1A, {0x9B, 0xDE, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD}};
    check(memcmp(&id, &known, sizeof id) == 0, @"the element's GUID");
    check(player()->get_flags() == (play_callback_static::flag_on_playback_new_track | play_callback_static::flag_on_playback_stop), @"what is heard of the player");
    check(playlists()->get_flags() == (playlist_callback_static::flag_on_items_selection_change | playlist_callback_static::flag_on_playlist_activate),
          @"what is heard of the playlists");
    check(fake::services<initquit>().size() == 1 && fake::services<play_callback_static>().size() == 1, @"each is registered once");
    fake::console.clear();
    fake::services<initquit>()[0]->on_init();
    check(fake::console == std::vector<std::string>{"info [Biography] Artist Biography component initialized"}, @"the line at the start");
    fake::services<initquit>()[0]->on_quit();
    check(fake::console.size() == 1, @"none at the end");
    check(fake::versions.size() == 3 && fake::versions[0] == "Artist Biography", @"the component's name");
    check(fake::versions[2].starts_with("Artist biography viewer for foobar2000 macOS\n\nLayout element: biography\nPreferences: Display > Biography\n\n"),
          @"the component's text");
}

/// Nothing that is thrown gets out to foobar2000.
static void testExceptions() {
    fake::console.clear();
    lists().active = 5;                                            // there is no such playlist
    player()->on_playback_new_track(by("Quiet Harbour"));
    player()->on_playback_stop(play_control::stop_reason_user);
    selectionChanged(5);
    playlists()->on_playlist_activate(0, 5);
    lists().active = pfc::infinite_size;
    check(fake::console == std::vector<std::string>{"[Biography] Exception in on_playback_new_track", "[Biography] Exception in on_playback_stop",
                                                    "[Biography] Exception in on_items_selection_change", "[Biography] Exception in on_playlist_activate"},
          @"each callback stops it");
}

/// From the start to the pictures, and back.
static void testOneArtist() {
    serve(services(@"Quiet Harbour", @"Slow songs."));
    metadb_handle *playing = by("Quiet Harbour");
    player()->on_playback_new_track(playing);
    pause_(0.1);
    NSViewController *panel = newPanel();
    staysAt(panel, kNothing, @"a new panel waits for the next event");
    same(asked(), @"", @"and asks nobody");

    player()->on_playback_new_track(playing);
    same(shown(panel), kNothing, @"nothing changes inside the callback");
    pause_(0.05);
    same(shown(panel), kNothing, @"nor for a moment after it");
    NSString *whole = @"Quiet Harbour | Slow songs. | Source: Last.fm | strip Quiet Harbour.jpg";
    shows(panel, whole, @"text and pictures");
    NSString *everybody = @"audiodb deezer fanarttv id lastfm links";
    waitUntil(^BOOL { return [asked() isEqual:everybody]; }, @"what is asked");
    player()->on_playback_new_track(by("Quiet Harbour"));
    staysAt(panel, whole, @"the next track of the artist");
    same(asked(), everybody, @"asks nothing");

    stop();
    shows(panel, kNothing, @"stopped");
    serve(@{});
    player()->on_playback_new_track(playing);
    shows(panel, whole, @"played again");
    player()->on_playback_stop(play_control::stop_reason_starting_another);
    staysAt(panel, whole, @"between two tracks");
    player()->on_playback_stop(play_control::stop_reason_shutting_down);
    staysAt(panel, whole, @"when the program ends");
    same(asked(), @"", @"from what is kept");

    // A click on a picture.
    g_boxes = [NSMutableArray array];
    NSView *content = viewOf(panel, @"BiographyContentView");
    ArtistGalleryView *strip = [content valueForKey:@"galleryView"];
    [strip.delegate galleryView:strip didSelectImageAtIndex:1];
    same(g_boxes, @[], @"there is no second picture");
    [strip.delegate galleryView:strip didSelectImageAtIndex:0];
    same(g_boxes, @[@"Quiet Harbour.jpg from 0"], @"the lightbox");
    g_dismiss();
    [strip.delegate galleryView:strip didSelectImageAtIndex:0];
    same(g_boxes, (@[@"Quiet Harbour.jpg from 0", @"Quiet Harbour.jpg from 0"]), @"once more after it was closed");
    stop();
    shows(panel, kNothing, @"stopped again");
}

/// Which track counts, and what of it.
static void testTracks() {
    NSViewController *panel = newPanel();
    NSString *(^page)(NSString *) = ^(NSString *artist) { return [NSString stringWithFormat:@"empty: Nothing found for %@", artist]; };
    void (^expect)(NSString *, NSString *) = ^(NSString *artist, NSString *what) {
        serve(@{@"lastfm": lastFm(artist, @"", @"")});
        shows(panel, artist ? page(artist) : kNothing, what);
    };
    serve(@{@"lastfm": lastFm(@"x", @"", @"")});
    player()->on_playback_new_track(by("Player"));
    expect(@"Player", @"the playing track, without a playlist");
    select(by("Selected"));
    expect(@"Selected", @"the selected track goes first");
    player()->on_playback_new_track(by("Next"));
    staysAt(panel, page(@"Selected"), @"whatever is played");
    select(nullptr);
    expect(@"Next", @"without a selection the playing track again");

    playlist_manager::Playlist &list = lists().playlists[0];
    list = {{{by("One"), false}, {by("Two"), true}, {by("Three"), true}}, 2};
    selectionChanged(0);
    expect(@"Three", @"of several the one with the focus");
    list.focus = 0;
    selectionChanged(0);
    expect(@"Two", @"else the first");
    list.focus = pfc::infinite_size;
    selectionChanged(0);
    expect(@"Next", @"without a focus the selection isn't looked at");
    list.focus = 1;
    selectionChanged(1);
    staysAt(panel, page(@"Next"), @"another playlist's selection doesn't count");
    lists().playlists.push_back({{{by("Other list"), true}}, 0});
    playlists()->on_playlist_activate(0, 0);
    expect(@"Two", @"the list becomes active");
    lists().active = 1;
    playlists()->on_playlist_activate(0, 1);
    expect(@"Other list", @"another one does");
    stop();
    staysAt(panel, page(@"Other list"), @"a stop leaves the selected track");
    lists().active = pfc::infinite_size;
    playlists()->on_playlist_activate(1, pfc::infinite_size);
    expect(nil, @"neither a list nor a playing track");

    // The tags, in the order they are tried.
    std::map<std::string, std::string> tags{{"ARTIST", "A"}, {"ALBUM ARTIST", "B"}, {"ALBUMARTIST", "C"}, {"PERFORMER", "D"}};
    player()->on_playback_new_track(track(tags));
    expect(@"A", @"ARTIST");
    tags["ARTIST"] = "";
    player()->on_playback_new_track(track(tags));
    expect(@"B", @"ALBUM ARTIST if that is empty");
    tags.erase("ALBUM ARTIST");
    player()->on_playback_new_track(track(tags));
    expect(@"C", @"ALBUMARTIST");
    tags.erase("ALBUMARTIST");
    player()->on_playback_new_track(track(tags));
    expect(@"D", @"PERFORMER");
    player()->on_playback_new_track(track({{"TITLE", "t"}}));
    expect(nil, @"no artist is as if nothing played");
    player()->on_playback_new_track(by(" "));
    expect(@" ", @"a blank is a name");
    metadb_handle *unread = by("Unread");
    unread->hasInfo = false;
    player()->on_playback_new_track(unread);
    expect(nil, @"a track whose tags aren't known");

    // Bytes that are no text, and marks.
    player()->on_playback_new_track(by("\xEF\xBB\xBFMarked"));
    expect(@"Marked", @"a byte order mark isn't part of the name");
    player()->on_playback_new_track(by("Broken \xFF"));
    expect(nil, @"no UTF-8");
    player()->on_playback_new_track(by("Sign \xA9"));
    expect(@"Sign \uFFFD", @"a lone copyright sign");
    select(by("Broken \xFF"));
    expect(nil, @"no UTF-8 in the selection");
    select(by("\xEF\xBB\xBF"));
    staysAt(panel, kNothing, @"nothing but a mark");
    select(nullptr);
    stop();
}

static void testFailures() {
    NSViewController *panel = newPanel();
    serve(@{@"lastfm": @{@"hold": @YES}});
    player()->on_playback_new_track(by("Loud Mountain"));
    shows(panel, @"loading: Loading biography for Loud Mountain...", @"while it loads");
    waitUntil(^BOOL { return [asked() isEqual:@"audiodb deezer id lastfm"]; }, @"the requests");
    serve(@{@"lastfm": kFailed});
    setOnline(NO);
    answerHeld();
    NSString *offline = @"error: You're offline. Nothing is saved for Loud Mountain yet.";
    shows(panel, offline, @"no answer");
    player()->on_playback_new_track(by("Loud Mountain"));
    staysAt(panel, offline, @"the same artist isn't looked up again");
    same(asked(), @"lastfm", @"asked once");

    serve(services(@"Loud Mountain", @"Loud songs."));
    [[viewOf(panel, @"BiographyErrorView") valueForKey:@"retryButton"] performClick:nil];
    same(shown(panel), @"loading: Loading biography for Loud Mountain...", @"Try Again loads at once");
    NSString *whole = @"Loud Mountain | Loud songs. | Source: Last.fm | strip Loud Mountain.jpg";
    shows(panel, whole, @"after Try Again");
    waitUntil(^BOOL { return [asked() isEqual:@"audiodb deezer fanarttv id lastfm links"]; }, @"everybody is asked again");
    pause_(0.3);

    // What is old, without a network.
    stop();
    shows(panel, kNothing, @"stopped");
    execute(@"UPDATE facts SET checked_at = checked_at - 8 * 24 * 3600");
    serve(@{@"lastfm": kFailed, @"fanarttv": kFailed});
    player()->on_playback_new_track(by("Loud Mountain"));
    waitUntil(^BOOL { return [shown(panel) hasPrefix:@"Loud Mountain\nSaved on "]; }, @"says that it is old");
    // The pictures are looked for once it is known who the artist is.
    waitUntil(^BOOL { return [shown(panel) hasSuffix:@" | Loud songs. | Source: Last.fm | strip Loud Mountain.jpg"]; }, @"but shows");

    // It returns.
    serve(services(@"Loud Mountain", @"New songs."));
    setOnline(YES);
    shows(panel, @"Loud Mountain | New songs. | Source: Last.fm | strip Loud Mountain.jpg", @"without a click");

    NSDictionary *allFail = @{@"lastfm": kFailed, @"id": kFailed, @"audiodb": kFailed, @"deezer": kFailed};
    serve(allFail);
    player()->on_playback_new_track(by("Busy One"));
    shows(panel, @"empty: The services are busy. Trying again soon.", @"with a network");

    // No pictures.
    NSMutableDictionary *some = [allFail mutableCopy];
    some[@"lastfm"] = lastFm(@"Plain One", @"", @"Plain songs.");
    serve(some);
    player()->on_playback_new_track(by("Plain One"));
    shows(panel, @"Plain One\nMatched by name only | Plain songs. | Source: Last.fm | no strip", @"the strip goes if no source answers");
    serve(@{@"lastfm": lastFm(@"Bare One", kId, @"Bare songs."), @"id": onlyOne(@"Bare One")});
    player()->on_playback_new_track(by("Bare One"));
    shows(panel, @"Bare One | Bare songs. | Source: Last.fm | no strip", @"and if they have none");
    serve(@{@"lastfm": lastFm(@"Slow One", kId, @"Slow songs."), @"id": onlyOne(@"Slow One"), @"fanarttv": @{@"hold": @YES}});
    player()->on_playback_new_track(by("Slow One"));
    shows(panel, @"Slow One | Slow songs. | Source: Last.fm | strip loads", @"while the pictures load");
    stop();
    shows(panel, kNothing, @"stopped while they load");
}

static void testChanges() {
    NSViewController *panel = newPanel();
    serve(@{@"lastfm": lastFm(@"Last", @"", @"")});
    for (const char *artist : {"First", "Second", "Third", "Last"}) player()->on_playback_new_track(by(artist));
    shows(panel, @"empty: Nothing found for Last", @"of quick changes only the last");
    same(asked(), @"audiodb deezer id lastfm", @"is looked up");

    // Another artist while the first one's answer is out.
    serve(@{@"lastfm": @{@"hold": @YES}});
    player()->on_playback_new_track(by("Held"));
    shows(panel, @"loading: Loading biography for Held...", @"the first");
    waitUntil(^BOOL { return asked().length > 0; }, @"its request");
    serve(@{@"lastfm": lastFm(@"After", @"", @"")});
    player()->on_playback_new_track(by("After"));
    shows(panel, @"empty: Nothing found for After", @"the second");
    answerHeld();
    staysAt(panel, @"empty: Nothing found for After", @"the first one's answer doesn't come");

    // Stopped while waiting, and while loading.
    player()->on_playback_new_track(by("Never"));
    pause_(0.05);
    serve(@{});
    stop();
    staysAt(panel, kNothing, @"stopped before it was looked up");
    same(asked(), @"", @"so nobody was asked");
    serve(@{@"lastfm": @{@"hold": @YES}});
    player()->on_playback_new_track(by("Held again"));
    shows(panel, @"loading: Loading biography for Held again...", @"loading");
    stop();
    shows(panel, kNothing, @"stopped while it loads");
    serve(services(@"Held again", @"x"));
    answerHeld();
    staysAt(panel, kNothing, @"what comes later isn't shown");
}

static void testTwoPanels() {
    NSViewController *panel = newPanel();
    serve(@{});
    player()->on_playback_new_track(by("Here"));
    shows(panel, @"empty: Nothing found for Here", @"an artist");
    player()->on_playback_new_track(by("There"));
    player()->on_playback_new_track(by("Here"));
    staysAt(panel, @"empty: Nothing found for Here", @"there and back at once");
    same(asked(), @"audiodb deezer id lastfm", @"and nothing more is asked");

    // They share one lookup.
    @autoreleasepool {
        NSViewController *second = newPanel();
        serve(services(@"Both", @"x"));
        player()->on_playback_new_track(by("Both"));
        NSString *both = @"Both | x | Source: Last.fm | strip Both.jpg";
        shows(second, both, @"one panel");
        shows(panel, both, @"and the other");
        waitUntil(^BOOL { return [asked() isEqual:@"audiodb deezer fanarttv id lastfm links"]; }, @"everybody is asked once");
        stop();
        shows(panel, kNothing, @"stopped");

        serve(@{@"lastfm": @{@"hold": @YES}});
        player()->on_playback_new_track(by("Closing"));
        shows(second, @"loading: Loading biography for Closing...", @"both load");
        waitUntil(^BOOL { return [asked() isEqual:@"audiodb deezer id lastfm"]; }, @"the requests");
        second = nil;
    }
    serve(@{@"lastfm": lastFm(@"Closing", @"", @"y")});
    answerHeld();
    shows(panel, @"Closing | y | Source: Last.fm | no strip", @"one that is closed leaves the other's lookup");
    stop();
    shows(panel, kNothing, @"stopped");

    // A stop ends the lookup of the pictures too.
    serve(@{@"lastfm": lastFm(@"Outlived", kId, @"x"), @"id": onlyOne(@"Outlived"), @"fanarttv": @{@"hold": @YES}});
    player()->on_playback_new_track(by("Outlived"));
    shows(panel, @"Outlived | x | Source: Last.fm | strip loads", @"the pictures load");
    stop();
    shows(panel, kNothing, @"stopped");
    waitUntil(^BOOL { @synchronized (LocalProtocol.class) { return g_held.count == 0; } }, @"their request is stopped");
}

static void testClosedPanel() {
    __weak NSViewController *closed = nil;
    serve(@{@"lastfm": @{@"hold": @YES}});
    @autoreleasepool {
        NSViewController *panel = newPanel();
        closed = panel;
        player()->on_playback_new_track(by("Closed"));
        shows(panel, @"loading: Loading biography for Closed...", @"a panel that loads");
        waitUntil(^BOOL { return asked().length > 0; }, @"its request");
        player()->on_playback_new_track(by("Pending"));
        pause_(0.05);
        panel = nil;
    }
    waitUntil(^BOOL { return closed == nil; }, @"the panel goes although it loads");
    waitUntil(^BOOL { @synchronized (LocalProtocol.class) { return g_held.count == 0; } }, @"its request is stopped");
    serve(@{});
    player()->on_playback_new_track(by("Nobody listens"));
    pause_(0.6);
    same(asked(), @"", @"and asks nothing more");
    stop();
    pause_(0.05);
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        startServer();
        @autoreleasepool { testServices(); }
        @autoreleasepool { testExceptions(); }
        @autoreleasepool { testOneArtist(); }
        @autoreleasepool { testTracks(); }
        @autoreleasepool { testFailures(); }
        @autoreleasepool { testChanges(); }
        @autoreleasepool { testTwoPanels(); }
        @autoreleasepool { testClosedPanel(); }
        [NSFileManager.defaultManager removeItemAtPath:g_folder error:nil];
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
