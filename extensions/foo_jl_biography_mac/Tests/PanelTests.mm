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
#import "../src/UI/ArtistChooser.h"
#import "../src/UI/ArtistGalleryView.h"
#import "../src/UI/BiographyContentView.h"
#import "../src/UI/LightboxWindowController.h"
#import "FakeServer.h"
#import "../src/Core/BiographyServices.h"
#import "../src/UI/BiographyPreferences.h"
#include "biography/BiographySettings.h"
#include "biography/fb2k/ArtistWatch.h"
#include "fb2k/SdkServices.h"

extern "C" void JLSuiteAddButton(NSView *, NSButton *) {}
extern "C" NSButton *JLSuiteGuideButton(NSButton *) { return nil; }

#pragma mark - Pictures and lightbox

static NSMutableArray<NSString *> *g_boxes;                        // "images from index", for each lightbox opened
static void (^g_dismiss)(void);
static std::atomic<unsigned long long> g_saved = 51ull << 20;       // of the pictures

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation ArtistImageCache
+ (instancetype)shared {
    static ArtistImageCache *cache = [[ArtistImageCache alloc] init];
    return cache;
}
- (void)loadImageFromURL:(NSURL *)url size:(ArtistImageCacheSize)size completion:(void (^)(NSImage *, ArtistImageOutcome))completion {
    if (size != ArtistImageCacheSizeFull) return;
    completion([NSImage imageWithSize:NSMakeSize(8, 8) flipped:NO drawingHandler:^BOOL(NSRect rect) { NSRectFill(rect); return YES; }], ArtistImageOutcomeThere);
}
- (void)clear { g_saved = 0; }
- (unsigned long long)bytesOnDisk { return g_saved; }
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

std::shared_ptr<jl::SettingsStore> jl::fb2kx::makeSettingsStore() { return jl::makeMemorySettings(); }

/// A track that lives as long as the program.
static metadb_handle *track(const std::map<std::string, std::string> &tags) {
    auto *made = new metadb_handle;
    for (const auto &[name, value] : tags) made->known.tags.tags[name] = {value};
    return made;
}
static metadb_handle *by(const char *artist) { return track({{"ARTIST", artist}}); }

static play_callback_static *player() { return fake::services<play_callback_static>().at(0); }

/// foobar2000 reports these selected tracks, from whichever window.
static void select(const metadb_handle_list &tracks) {
    ui_selection_manager_v2::fake().selection = tracks;
    for (ui_selection_callback *callback : fake::services<ui_selection_callback>()) callback->on_selection_changed(tracks);
}
static void changed(const metadb_handle_list &tracks, bool fromHook = false) {
    metadb_handle_list sorted = tracks;
    sorted.sort_by_pointer();
    for (auto *callback : fake::services<metadb_io_callback_dynamic_impl_base>()) callback->on_changed_sorted(sorted, fromHook);
}
static void streamSays(const std::map<std::string, std::string> &tags) { player()->on_playback_dynamic_info_track(track(tags)->known.tags); }
static void stop() { player()->on_playback_stop(play_control::stop_reason_user); }

static NSViewController *newPanel(NSDictionary *parameters = @{@"mode": @"full"}) {
    ui_element_mac *element = fake::services<ui_element_mac>().at(0);
    NSViewController *panel = fb2k::unwrapNSObject(element->instantiate(fb2k::wrapNSObject(parameters)));
    // A window that is never on the screen, and lives as long as the panel.
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 320, 400) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    window.contentView = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 320, 400)];
    panel.view.frame = window.contentView.bounds;
    [window.contentView addSubview:panel.view];
    objc_setAssociatedObject(panel, "window", window, OBJC_ASSOCIATION_RETAIN);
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
        if ([view isKindOfClass:NSButton.class]) [all addObject:[(NSButton *)view title]];
        else if ([kind isEqual:@"BiographyEmptyView"]) [all addObject:[@"empty: " stringByAppendingString:text(view, @"messageLabel")]];
        else if ([kind isEqual:@"BiographyLoadingView"]) [all addObject:[@"loading: " stringByAppendingString:text(view, @"messageLabel")]];
        else if ([kind isEqual:@"BiographyErrorView"]) [all addObject:[@"error: " stringByAppendingString:text(view, @"messageLabel")]];
        else if ([kind isEqual:@"BiographyContentView"]) {
            NSString *article = [[[view valueForKey:@"textView"] string] stringByReplacingOccurrencesOfString:@"\n\n" withString:@" | "];
            [all addObject:[NSString stringWithFormat:@"%@ | %@ | %@", article, [[view valueForKey:@"creditView"] isHidden] ? @"" : [[view valueForKey:@"creditView"] string], stripOf(view)]];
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
static NSString *const kNoArtist = @"empty: This track has no artist tag.";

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
    using P = play_callback_static;
    check(player()->get_flags() == (P::flag_on_playback_new_track | P::flag_on_playback_stop | P::flag_on_playback_edited | P::flag_on_playback_dynamic_info_track),
          @"what is heard of the player");
    check(fake::services<initquit>().size() == 1 && fake::services<play_callback_static>().size() == 1, @"each is registered once");
    fake::console.clear();
    fake::services<initquit>()[0]->on_init();
    check(fake::console == std::vector<std::string>{"info [Biography] Artist Biography component initialized"}, @"the line at the start");
    check(fake::services<ui_selection_callback>().size() == 1 && fake::services<metadb_io_callback_dynamic_impl_base>().size() == 1, @"the selection and the tags");
    check(fake::versions.size() == 3 && fake::versions[0] == "Artist Biography", @"the component's name");
    check(fake::versions[2].starts_with("Artist biography viewer for foobar2000 macOS\n\nLayout element: biography\nPreferences: Display > Biography\n\n"),
          @"the component's text");
}

/// Nothing that is thrown gets out to foobar2000.
static void testExceptions() {
    fake::console.clear();
    metadb_handle *a = by("A"), *b = by("B");
    const metadb_handle_list unsorted = a < b ? metadb_handle_list{b, a} : metadb_handle_list{a, b};
    player()->on_playback_new_track(by("Quiet Harbour"));
    fake::services<metadb_io_callback_dynamic_impl_base>().at(0)->on_changed_sorted(unsorted, false);
    check(fake::console == std::vector<std::string>{"[Biography] Exception in on_changed_sorted"}, @"a callback stops it");
    pause_(0.05);
    fake::console.clear();
    ui_selection_manager_v2::fake().fails = true;
    NSViewController *panel = newPanel();
    staysAt(panel, kNothing, @"a selection that can't be read");
    ui_selection_manager_v2::fake().fails = false;
    check(fake::console == std::vector<std::string>{"[Biography] Exception while reading a track"}, @"is said once");
    stop();
    pause_(0.05);
}

/// From the start to the pictures, and back.
static void testOneArtist() {
    serve(services(@"Quiet Harbour", @"Slow songs."));
    metadb_handle *playing = by("Quiet Harbour");
    NSViewController *panel = newPanel();
    pause_(0.05);
    player()->on_playback_new_track(playing);
    same(shown(panel), kNothing, @"nothing changes inside the callback");
    pause_(0.05);
    same(shown(panel), kNothing, @"nor for a moment after it");
    NSString *whole = @"Quiet Harbour | Slow songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip Quiet Harbour.jpg";
    shows(panel, whole, @"text and pictures");
    NSString *everybody = @"audiodb audiodb deezer fanarttv id lastfm links";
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

/// Another source's text, from the menu of the credit.
static void testTexts() {
    NSViewController *panel = newPanel();
    NSMutableDictionary *all = [services(@"Two Texts", @"Slow songs.") mutableCopy];
    all[@"audiodb"] = @{@"body": @R"({"artists": [{"idArtist": "7", "strArtist": "Two Texts", "strBiographyEN": "Other words."}]})"};
    serve(all);
    player()->on_playback_new_track(by("Two Texts"));
    NSString *first = @"Two Texts | Slow songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip Two Texts.jpg";
    shows(panel, first, @"Last.fm's text");
    BiographyContentView *content = (BiographyContentView *)viewOf(panel, @"BiographyContentView");
    [content.delegate contentView:content didPickTextOf:jl::biography::BiographySource::AudioDb];
    shows(panel, @"Two Texts | Other words. | Text: TheAudioDB | strip Two Texts.jpg", @"the other one");
    [content.delegate contentView:content didPickTextOf:jl::biography::BiographySource::LastFm];
    same(shown(panel), first, @"and back");
    stop();
    shows(panel, kNothing, @"stopped");
}

static NSDictionary *twoOf(NSString *name) {
    return @{@"body": [NSString stringWithFormat:@R"({"artists": [{"id": "c0000000-0000-0000-0000-000000000000", "name": "%@", "disambiguation": "UK band"}, {"id": "b0000000-0000-0000-0000-000000000000", "name": "%@"}]})", name, name]};
}

/// The texts and buttons, from top to bottom; "*": it is on.
static NSString *said(NSView *view) {
    NSMutableArray<NSString *> *all = [NSMutableArray array];
    for (NSView *one in view.subviews) {
        if ([one isKindOfClass:NSScrollView.class]) [all addObject:said([(NSScrollView *)one documentView])];
        else if ([one isKindOfClass:NSButton.class]) [all addObject:[[(NSButton *)one title] stringByAppendingString:[(NSButton *)one state] == NSControlStateValueOn ? @"*" : @""]];
        else if ([one isKindOfClass:NSTextField.class]) [all addObject:[(NSTextField *)one stringValue]];
        else if ([one isKindOfClass:NSProgressIndicator.class]) [all addObject:@"(busy)"];
        check(one.frame.size.width > 0 && NSMaxX(one.frame) <= view.bounds.size.width && NSMaxY(one.frame) <= view.bounds.size.height, [@"inside: " stringByAppendingString:all.lastObject ?: @""]);
    }
    return [all componentsJoinedByString:@" | "];
}
static NSButton *buttonIn(NSView *view, NSString *title) {
    for (NSView *one in view.subviews) {
        if ([one isKindOfClass:NSButton.class] && [[(NSButton *)one title] isEqual:title]) return (NSButton *)one;
        NSButton *inside = [one isKindOfClass:NSScrollView.class] ? buttonIn([(NSScrollView *)one documentView], title) : nil;
        if (inside) return inside;
    }
    return nil;
}

/// "Choose..." under the name, and the popover it opens.
static void testChooser() {
    jl::SettingsStore &store = jl::biography::settings();
    NSViewController *panel = newPanel();
    serve(@{@"id": twoOf(@"Two Names"), @"lastfm": lastFm(@"Two Names", @"", @"Slow songs.")});
    player()->on_playback_new_track(track({{"ARTIST", "Two Names"}, {"ALBUM", "Floods"}}));
    NSString *credit = @" | Slow songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | no strip", *mixed = @"This text may mix several artists called Two Names.";
    shows(panel, [NSString stringWithFormat:@"Two Names\nSeveral artists are called Two Names. This may be the wrong one. Choose...\n%@%@", mixed, credit], @"a guess");

    NSTextView *article = [viewOf(panel, @"BiographyContentView") valueForKey:@"textView"];
    ArtistChooserView *(^open)(void) = ^ArtistChooserView *{
        const NSUInteger at = [article.string rangeOfString:@"Choose..."].location;
        [article clickedOnLink:[article.textStorage attribute:NSLinkAttributeName atIndex:at effectiveRange:nil] atIndex:at];
        return [(ArtistChooser *)[panel valueForKey:@"chooser"] view];
    };
    ArtistChooserView *chooser = open();
    NSString *rows = @"Two Names* | UK band | Two Names | No description at MusicBrainz | None of these (search by name only)";
    same(said(chooser), ([NSString stringWithFormat:@"Who is Two Names? | %@ | Only for the album Floods", rows]), @"who there is");
    [[panel valueForKey:@"chooser"] close];
    check([panel valueForKey:@"chooser"] == nil && store.getString(jl::biography::kKeyChoices, "").empty(), @"closed without a choice");

    chooser = open();
    [buttonIn(chooser, @"Only for the album Floods") performClick:nil];
    [buttonIn(chooser, @"None of these (search by name only)") performClick:nil];
    check([panel valueForKey:@"chooser"] == nil, @"a choice closes it");
    shows(panel, [@"Two Names" stringByAppendingString:credit], @"by the name only");
    check(jl::biography::artistChoices()->hasForAlbum("twonames", "floods"), @"for this album");

    // Forgotten on the page.
    BiographyPreferences *page = [[BiographyPreferences alloc] init];
    struct Yes final : jl::Prompts { void ask(jl::Prompt, std::function<void(int)> onMain) override { onMain(0); } };
    [page setPrompts:std::make_shared<Yes>()];
    (void)page.view;
    [buttonIn(page.view, @"Forget My Corrections...") performClick:nil];
    shows(panel, [NSString stringWithFormat:@"Two Names\nSeveral artists are called Two Names. This may be the wrong one. Choose...\n%@%@", mixed, credit], @"a guess again");
    stop();
    shows(panel, kNothing, @"stopped");

    // What else it says.
    ArtistChooserView *view = [[ArtistChooserView alloc] initWithFrame:NSZeroRect];
    __block int retried = 0;
    view.onRetry = ^{ retried++; };
    [view showPage:{.title = "Who is it?", .message = "Looking...", .loading = true}];
    same(said(view), @"Who is it? | Looking... | (busy)", @"while it looks");
    [view showPage:{.title = "Who is it?", .message = "No answer.", .retry = true, .rows = {{.title = "None"}}}];
    same(said(view), @"Who is it? | No answer. | Try Again | None", @"without an answer");
    [buttonIn(view, @"Try Again") performClick:nil];
    check(retried == 1, @"once more");
    std::vector<jl::biography::ChooserRow> many(40, {.title = std::string(200, 'x'), .note = std::string(300, 'y')});
    [view showPage:{.title = "Who is it?", .rows = many}];
    check(view.frame.size.height < 350 && view.frame.size.width == 300, @"a long list scrolls");
}

static NSString *titles(NSMenu *menu) { return [[menu.itemArray valueForKey:@"title"] componentsJoinedByString:@", "]; }
static void pick(NSMenu *menu, NSString *title) {
    const NSInteger at = [menu indexOfItemWithTitle:title];
    check(at >= 0 && menu.itemArray[(NSUInteger)MAX(at, 0)].enabled, title);
    if (at >= 0) [menu performActionForItemAtIndex:at];
}

/// The context menus, and the way to a similar artist and back.
static void testMenus() {
    static NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    static NSMutableArray<NSString *> *opened = [NSMutableArray array];
    method_setImplementation(class_getClassMethod(NSPasteboard.class, @selector(generalPasteboard)), imp_implementationWithBlock(^(id) { return board; }));   // never the user's
    method_setImplementation(class_getInstanceMethod(NSWorkspace.class, @selector(openURL:)), imp_implementationWithBlock(^BOOL(id, NSURL *url) { [opened addObject:url.absoluteString]; return YES; }));

    NSViewController *panel = newPanel();
    NSEvent *click = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown location:NSMakePoint(5, 5) modifierFlags:0 timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:1 pressure:1];
    check([[panel.view menuForEvent:click].itemArray.firstObject isEnabled] == NO, @"nothing to refresh yet");
    pick([panel.view menuForEvent:click], @"Biography Preferences...");
    check(fake::openedPreferences.size() == 1 && fake::openedPreferences[0].Data1 == 0x9226d907, @"the page");

    NSMutableDictionary *all = [services(@"Menu One", @"Slow songs.") mutableCopy];
    all[@"lastfm"] = @{@"body": @R"({"artist": {"name": "Menu One", "similar": {"artist": [{"name": "Menu Two"}]}, "bio": {"content": "Slow songs."}}})"};
    serve(all);
    metadb_handle *playing = track({{"ARTIST", "Menu One"}, {"TITLE", "One"}});
    player()->on_playback_new_track(playing);
    NSString *credit = @"Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm", *whole = [NSString stringWithFormat:@"Menu One | Slow songs. | Similar artists: Menu Two | %@ | strip Menu One.jpg", credit];
    shows(panel, whole, @"with a similar artist");
    BiographyContentView *content = (BiographyContentView *)viewOf(panel, @"BiographyContentView");
    NSTextView *article = [content valueForKey:@"textView"];
    NSMenu *menu = [article.delegate textView:article menu:[[NSMenu alloc] init] forEvent:click atIndex:0];
    same(titles(menu), @"Refresh, Stay on This Artist, Choose Artist..., , Text From, Open, Copy Text, , Biography Preferences...", @"the panel's menu over the text");
    pick(menu, @"Copy Text");
    same([board stringForType:NSPasteboardTypeString], @"Slow songs.", @"copied");
    pick([menu itemWithTitle:@"Open"].submenu, @"MusicBrainz");
    check([opened.lastObject hasPrefix:@"https://musicbrainz.org/artist/"], @"opened");
    article.selectedRange = NSMakeRange(0, 4);
    menu = [article.delegate textView:article menu:[[NSMenu alloc] init] forEvent:click atIndex:0];
    pick(menu, @"Copy");
    same([board stringForType:NSPasteboardTypeString], @"Menu", @"what is selected");

    // A picture.
    ArtistGalleryView *strip = [content valueForKey:@"galleryView"];
    NSMenu *(^ofTile)(void) = ^{ return [[strip valueForKey:@"itemViews"][0] menuForEvent:click]; };
    same(titles(ofTile()), @"View Full Screen, , Use as Main Picture, Hide This Picture, Show Hidden Pictures, , Copy Picture, Open Source Page", @"a picture's menu");
    pick(ofTile(), @"Copy Picture");
    check([board canReadObjectForClasses:@[NSImage.class] options:nil], @"the picture is copied");
    pick(ofTile(), @"Hide This Picture");
    shows(panel, [whole stringByReplacingOccurrencesOfString:@"strip Menu One.jpg" withString:@"no strip"], @"hidden");
    pick([panel.view menuForEvent:click], @"Show Hidden Pictures");
    shows(panel, whole, @"and back");

    // To the similar artist.
    serve(@{});
    const NSUInteger at = [article.string rangeOfString:@"Menu Two"].location;
    [article clickedOnLink:[article.textStorage attribute:NSLinkAttributeName atIndex:at effectiveRange:nil] atIndex:at];
    shows(panel, @"empty: Nothing found for Menu Two + Back to Menu One", @"nothing about that one");
    NSButton *back = [panel valueForKey:@"backButton"];
    NSView *empty = viewOf(panel, @"BiographyEmptyView");
    check(NSMinY(back.frame) == 376 && NSMaxY(empty.frame) == 376 && NSMaxY(back.frame) == 400, @"the way back stands above it");
    player()->on_playback_edited(playing);
    staysAt(panel, @"empty: Nothing found for Menu Two + Back to Menu One", @"the same track reported again");
    [back performClick:nil];
    shows(panel, whole, @"back");
    check(back.hidden && content.frame.size.height == 400, @"all of the panel again");
    pick([panel.view menuForEvent:click], @"Stay on This Artist");
    player()->on_playback_new_track(by("Menu Two"));
    staysAt(panel, whole, @"it stays");
    check([[panel.view menuForEvent:click] itemWithTitle:@"Stay on This Artist"].state == NSControlStateValueOn, @"and the menu says so");
    NSViewController *other = newPanel();
    shows(other, @"empty: Nothing found for Menu Two", @"only this panel");
    pick([panel.view menuForEvent:click], @"Stay on This Artist");
    shows(panel, @"empty: Nothing found for Menu Two", @"no longer");
    stop();
    shows(panel, kNothing, @"stopped");
    [board releaseGlobally];
}

/// Which track counts, and what of it.
static void testTracks() {
    NSViewController *panel = newPanel();
    NSString *(^page)(NSString *) = ^(NSString *artist) { return [NSString stringWithFormat:@"empty: Nothing found for %@", artist]; };
    void (^expect)(NSString *, NSString *) = ^(NSString *artist, NSString *what) {
        serve(@{@"lastfm": lastFm(artist, @"", @"")});
        shows(panel, artist ? page(artist) : kNothing, what);
    };
    metadb_handle *player1 = by("Player"), *selected = by("Selected");
    player()->on_playback_new_track(player1);
    expect(@"Player", @"the playing track");
    select({selected});
    expect(@"Selected", @"the selected track is newer");
    player()->on_playback_new_track(by("Next"));
    expect(@"Next", @"the next track is, too");
    select({selected});
    staysAt(panel, page(@"Next"), @"the same selection reported again is no change");
    select({});
    staysAt(panel, page(@"Next"), @"without a selection the playing track");
    select({selected});
    expect(@"Selected", @"selected again");
    select({});
    expect(@"Next", @"a selection that is emptied hands over");

    metadb_handle *one = by("One"), *two = by("Two"), *three = by("Three");
    playlist_manager::fake().focused = three;
    select({two, three});
    expect(@"Three", @"of several the one with the focus");
    playlist_manager::fake().focused = one;
    select({three, two});
    staysAt(panel, page(@"Three"), @"another order is no change");
    select({two, three, selected});
    expect(@"Two", @"else the first");
    playlist_manager::fake().focused = nullptr;
    select({three, two});
    expect(@"Three", @"also without a focus");
    player()->on_playback_stop(play_control::stop_reason_starting_another);
    player()->on_playback_new_track(player1);
    expect(@"Player", @"the next track again");
    stop();
    expect(@"Three", @"a stop leaves the selected track");
    select({});
    expect(nil, @"neither a selection nor a playing track");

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
    shows(panel, kNoArtist, @"no artist");
    player()->on_playback_new_track(by(" "));
    staysAt(panel, kNoArtist, @"a blank is no name");
    player()->on_playback_new_track(track({{"ARTIST", "Various Artists"}, {"PERFORMER", "Somebody"}}));
    expect(@"Somebody", @"Various Artists is nobody");
    metadb_handle *unread = by("Unread");
    unread->hasInfo = false;
    player()->on_playback_new_track(unread);
    expect(nil, @"a track whose tags aren't known");

    // Bytes that are no text, and marks.
    player()->on_playback_new_track(by("\xEF\xBB\xBFMarked"));
    expect(@"Marked", @"a byte order mark isn't part of the name");
    player()->on_playback_new_track(by("Broken \xFF"));
    shows(panel, kNoArtist, @"no UTF-8");
    player()->on_playback_new_track(by("Sign \xA9"));
    expect(@"Sign \uFFFD", @"a lone copyright sign");
    stop();
    expect(nil, @"stopped");

    // A stream, whose first track has no artist.
    player()->on_playback_new_track(track({{"TITLE", "Radio Harbour"}}));
    shows(panel, kNoArtist, @"a station");
    streamSays({{"TITLE", "First Singer - A Song"}});
    expect(@"First Singer", @"what it plays");
    select({selected});
    expect(@"Selected", @"a selection meanwhile");
    streamSays({{"TITLE", "First Singer - A Song"}});
    staysAt(panel, page(@"Selected"), @"the same said again");
    streamSays({{"TITLE", "Song"}, {"ARTIST", "Second Singer"}});
    expect(@"Second Singer", @"its next track");
    stop();
    expect(@"Selected", @"the stream ends");
    select({});

    // Tags that are changed.
    metadb_handle *wrong = by("Wrong");
    player()->on_playback_new_track(wrong);
    expect(@"Wrong", @"as it was");
    wrong->known.tags.tags["ARTIST"] = {"Right"};
    changed({one, two}, false);
    changed({one, wrong}, true);
    staysAt(panel, page(@"Wrong"), @"other tracks, and a change of titles only");
    changed({one, wrong, two});
    expect(@"Right", @"the playing track's");
    wrong->known.tags.tags["ARTIST"] = {"Better"};
    player()->on_playback_edited(wrong);
    expect(@"Better", @"as the player says it");
    select({selected});
    expect(@"Selected", @"selected");
    selected->known.tags.tags["ARTIST"] = {"Chosen"};
    changed({selected});
    expect(@"Chosen", @"the selected track's");

    // A panel that is made in the middle of a track.
    serve(@{});
    NSViewController *late = newPanel();
    same(shown(late), kNothing, @"nothing is looked up while it is made");
    shows(late, page(@"Chosen"), @"but right after");
    select({});
    stop();
    shows(panel, kNothing, @"the end");
}

/// The ID in the tags goes to the services.
static void testArtistId() {
    NSViewController *panel = newPanel();
    serve(@{@"fanarttv": fanart(@"tagged.jpg")});
    player()->on_playback_new_track(track({{"ARTIST", "Tagged"}, {"MusicBrainz Artist Id", kId.UTF8String}}));
    shows(panel, @"Tagged | No biography available. |  | strip tagged.jpg", @"MusicBrainz knows nobody of that name");
    stop();
    shows(panel, kNothing, @"stopped");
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
    NSString *whole = @"Loud Mountain | Loud songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip Loud Mountain.jpg";
    shows(panel, whole, @"after Try Again");
    waitUntil(^BOOL { return [asked() isEqual:@"audiodb audiodb deezer fanarttv id lastfm links"]; }, @"everybody is asked again");
    pause_(0.3);

    // What is old, without a network.
    stop();
    shows(panel, kNothing, @"stopped");
    execute(@"UPDATE facts SET checked_at = checked_at - 8 * 24 * 3600");
    serve(@{@"lastfm": kFailed, @"fanarttv": kFailed});
    player()->on_playback_new_track(by("Loud Mountain"));
    waitUntil(^BOOL { return [shown(panel) hasPrefix:@"Loud Mountain\nSaved on "]; }, @"says that it is old");
    // The pictures are looked for once it is known who the artist is.
    waitUntil(^BOOL { return [shown(panel) hasSuffix:@" | Loud songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip Loud Mountain.jpg"]; }, @"but shows");

    // It returns.
    serve(services(@"Loud Mountain", @"New songs."));
    setOnline(YES);
    shows(panel, @"Loud Mountain | New songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip Loud Mountain.jpg", @"without a click");

    NSDictionary *allFail = @{@"lastfm": kFailed, @"id": kFailed, @"audiodb": kFailed, @"deezer": kFailed};
    serve(allFail);
    player()->on_playback_new_track(by("Busy One"));
    shows(panel, @"empty: The services are busy. Trying again soon.", @"with a network");

    // No pictures.
    NSMutableDictionary *some = [allFail mutableCopy];
    some[@"lastfm"] = lastFm(@"Plain One", @"", @"Plain songs.");
    serve(some);
    player()->on_playback_new_track(by("Plain One"));
    shows(panel, @"Plain One\nMatched by name only | Plain songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | no strip", @"the strip goes if no source answers");
    serve(@{@"lastfm": lastFm(@"Bare One", kId, @"Bare songs."), @"id": onlyOne(@"Bare One")});
    player()->on_playback_new_track(by("Bare One"));
    shows(panel, @"Bare One | Bare songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | no strip", @"and if they have none");
    serve(@{@"lastfm": lastFm(@"Slow One", kId, @"Slow songs."), @"id": onlyOne(@"Slow One"), @"fanarttv": @{@"hold": @YES}});
    player()->on_playback_new_track(by("Slow One"));
    shows(panel, @"Slow One | Slow songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip loads", @"while the pictures load");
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
        NSString *both = @"Both | x | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip Both.jpg";
        shows(second, both, @"one panel");
        shows(panel, both, @"and the other");
        waitUntil(^BOOL { return [asked() isEqual:@"audiodb audiodb deezer fanarttv id lastfm links"]; }, @"everybody is asked once");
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
    shows(panel, @"Closing | y | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | no strip", @"one that is closed leaves the other's lookup");
    stop();
    shows(panel, kNothing, @"stopped");

    // A stop ends the lookup of the pictures too.
    serve(@{@"lastfm": lastFm(@"Outlived", kId, @"x"), @"id": onlyOne(@"Outlived"), @"fanarttv": @{@"hold": @YES}});
    player()->on_playback_new_track(by("Outlived"));
    shows(panel, @"Outlived | x | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip loads", @"the pictures load");
    stop();
    shows(panel, kNothing, @"stopped");
    waitUntil(^BOOL { @synchronized (LocalProtocol.class) { return g_held.count == 0; } }, @"their request is stopped");
}

/// A page of JL Shell's that is behind another one, or a panel without a window.
static void testHiddenPanel() {
    NSViewController *panel = newPanel();
    pause_(0.1);
    NSView *around = panel.view.superview;
    around.hidden = YES;
    pause_(0.1);
    serve(services(@"Behind", @"x"));
    player()->on_playback_new_track(by("Before"));
    player()->on_playback_new_track(by("Behind"));
    staysAt(panel, kNothing, @"nothing changes");
    same(asked(), @"", @"and nobody is asked");
    around.hidden = NO;
    NSString *whole = @"Behind | x | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip Behind.jpg";
    shows(panel, whole, @"in front");
    waitUntil(^BOOL { return [asked() isEqual:@"audiodb audiodb deezer fanarttv id lastfm links"]; }, @"each is asked once");
    [panel.view removeFromSuperview];
    pause_(0.1);
    player()->on_playback_new_track(by("Nowhere"));
    staysAt(panel, whole, @"taken out");
    serve(@{});
    [around addSubview:panel.view];
    shows(panel, @"empty: Nothing found for Nowhere", @"and put back");
    stop();
    shows(panel, kNothing, @"stopped");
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

#pragma mark - Preferences

struct Answers final : jl::Prompts {
    int button = 1;
    std::vector<std::string> asked;
    void ask(jl::Prompt p, std::function<void(int)> onMain) override { asked.push_back(p.title); onMain(button); }
};

static BiographyPreferences *newPage() {
    BiographyPreferences *page = fb2k::unwrapNSObject(fake::services<preferences_page>().at(0)->instantiate());
    (void)page.view;
    [page viewWillAppear];
    return page;
}

/// The control of this name for VoiceOver.
static NSControl *control(BiographyPreferences *page, NSString *name) {
    for (NSView *view in page.view.subviews) if ([view isKindOfClass:NSControl.class] && [view.accessibilityLabel isEqual:name] && [(NSControl *)view action]) return (NSControl *)view;
    check(NO, [@"no control: " stringByAppendingString:name]);
    return nil;
}
static void click(BiographyPreferences *page, NSString *name) {
    NSButton *button = (NSButton *)control(page, name);
    if (!button.enabled) { check(NO, [@"disabled: " stringByAppendingString:name]); return; }
    [button performClick:nil];
}
static void choose(BiographyPreferences *page, NSString *name, NSString *choice) {
    NSPopUpButton *popup = (NSPopUpButton *)control(page, name);
    [popup selectItemWithTitle:choice];
    [popup sendAction:popup.action to:popup.target];
}

static void testPage() {
    preferences_page *service = fake::services<preferences_page>().at(0);
    const GUID id = service->get_guid(), known = {0x9226d907, 0x5c35, 0x4388, {0xa1, 0x31, 0xdd, 0x22, 0x54, 0x1f, 0xf7, 0xbb}}, parent = service->get_parent_guid();
    check(memcmp(&id, &known, sizeof id) == 0 && memcmp(&parent, &preferences_page::guid_display, sizeof parent) == 0, @"the page is where it was");
    same(@(service->get_name()), @"Biography", @"its name");

    BiographyPreferences *page = newPage();
    [page.view layoutSubtreeIfNeeded];
    NSArray<NSView *> *all = page.view.subviews;
    check(all.count > 35 && page.view.frame.size.width == 460, @"the page");
    const NSRect inside = NSInsetRect(page.view.bounds, 15, 15);
    for (NSUInteger i = 0; i < all.count; i++) {
        const NSRect frame = [all[i] alignmentRectForFrame:all[i].frame];
        check(NSContainsRect(inside, frame), [NSString stringWithFormat:@"inside the page: %@ %@", all[i].accessibilityLabel ?: all[i], NSStringFromRect(frame)]);
        for (NSUInteger j = 0; j < i; j++) {
            const NSRect other = [all[j] alignmentRectForFrame:all[j].frame];
            check(!NSIntersectsRect(frame, other), [NSString stringWithFormat:@"%@ over %@", all[i], all[j]]);
        }
        if (NSTextField *text = [all[i] isKindOfClass:NSTextField.class] ? (NSTextField *)all[i] : nil) {
            const NSSize needed = [text.cell cellSizeForBounds:NSMakeRect(0, 0, text.frame.size.width, CGFLOAT_MAX)];
            check(needed.width <= text.frame.size.width + 1 && needed.height <= text.frame.size.height + 1, [@"not cut: " stringByAppendingString:text.stringValue]);
        }
    }
    check(control(page, @"Show pictures").enabled && !control(page, @"Forget My Corrections...").enabled, @"nothing to forget");
}

/// What is changed on the page shows in the panels at once.
static void testSettings() {
    jl::SettingsStore &store = jl::biography::settings();
    BiographyPreferences *page = newPage();
    NSViewController *panel = newPanel(), *fixed = newPanel(@{@"follow": @"playing"}), *odd = newPanel(@{@"follow": @"sideways"});
    NSString *nothing = @"empty: Nothing found for ";
    serve(@{});
    player()->on_playback_new_track(by("Played"));
    select({by("Clicked")});
    shows(panel, [nothing stringByAppendingString:@"Clicked"], @"the newer one");
    shows(odd, [nothing stringByAppendingString:@"Clicked"], @"a word that nobody knows counts as none");
    shows(fixed, [nothing stringByAppendingString:@"Played"], @"what the layout says");
    choose(page, @"Follow:", @"Playing track");
    shows(panel, [nothing stringByAppendingString:@"Played"], @"the playing track");
    choose(page, @"Follow:", @"Selected track, else playing");
    shows(panel, [nothing stringByAppendingString:@"Clicked"], @"the selection");
    player()->on_playback_new_track(by("Played next"));
    staysAt(panel, [nothing stringByAppendingString:@"Clicked"], @"also while the next one plays");
    shows(fixed, [nothing stringByAppendingString:@"Played next"], @"the layout still counts");
    choose(page, @"Follow:", @"Whichever changed last");
    shows(panel, [nothing stringByAppendingString:@"Played next"], @"as at first");
    select({});

    serve(services(@"Quiet Setting", @"Slow songs."));
    player()->on_playback_new_track(by("Quiet Setting"));
    NSString *whole = @"Quiet Setting | Slow songs. | Text: Last.fm \u00B7 powered by AudioScrobbler and Last.fm | strip Quiet Setting.jpg";
    shows(panel, whole, @"text and pictures");
    NSTextView *article = [viewOf(panel, @"BiographyContentView") valueForKey:@"textView"];
    const auto size = [&] { return [[article.textStorage attribute:NSFontAttributeName atIndex:article.string.length - 1 effectiveRange:nil] pointSize]; };
    check(size() == 13, @"normal text");
    choose(page, @"Size:", @"Very large");
    check(size() == 17, @"larger at once");
    NSViewController *later = newPanel();
    shows(later, whole, @"a panel made later");
    article = [viewOf(later, @"BiographyContentView") valueForKey:@"textView"];
    check(size() == 17, @"has that size, too");
    choose(page, @"Size:", @"Normal");
    click(page, @"Show pictures");
    shows(panel, [whole stringByReplacingOccurrencesOfString:@"strip Quiet Setting.jpg" withString:@"no strip"], @"no pictures");
    check(!control(page, @"Pictures from Deezer").enabled && !control(page, @"Include logos and banners").enabled, @"the rest of the section is off");
    click(page, @"Text from Last.fm");
    shows(panel, @"empty: Nothing found for Quiet Setting", @"nor Last.fm");
    check(!control(page, @"Show tags").enabled, @"which has the tags");
    check(!store.getBool(jl::biography::kKeyPictures, true) && !store.getBool(jl::biography::kKeyTextLastFm, true), @"both are stored");
    BiographyPreferences *next = newPage();
    check([(NSButton *)control(next, @"Show pictures") state] == NSControlStateValueOff && [(NSButton *)control(next, @"Text from Wikipedia") state] == NSControlStateValueOn,
          @"another page shows them");
    click(page, @"Text from Last.fm");
    click(page, @"Show pictures");
    shows(panel, whole, @"all of it again");

    // The buttons ask first.
    const auto answers = std::make_shared<Answers>();
    [page setPrompts:answers];
    NSTextField *used = [page valueForKey:@"_used"];
    waitUntil(^BOOL { return [used.stringValue isEqual:@"51 MB used"]; }, @"how much is used");
    const auto kept = jl::biography::artistStore();
    check(!kept->facts("name:quietsetting").empty(), @"the texts are kept");
    click(page, @"Clear Saved Texts and Pictures...");
    pause_(0.1);
    check(g_saved > 0 && !kept->facts("name:quietsetting").empty(), @"Cancel");
    answers->button = 0;
    store.setString(jl::biography::kKeyChoices, "{}");
    click(page, @"Clear Saved Texts and Pictures...");
    waitUntil(^BOOL { return [used.stringValue isEqual:@"Less than 1 MB used"]; }, @"the size after it");
    check(g_saved == 0 && kept->facts("name:quietsetting").empty(), @"all is cleared");
    same(shown(panel), whole, @"what shows stays");
    [page viewWillAppear];
    check(store.getString(jl::biography::kKeyChoices, "") == "{}", @"the corrections stay");
    click(page, @"Forget My Corrections...");
    check(store.getString(jl::biography::kKeyChoices, "").empty() && !control(page, @"Forget My Corrections...").enabled, @"until they are forgotten");
    check(answers->asked == std::vector<std::string>({"Clear the saved texts and pictures?", "Clear the saved texts and pictures?", "Forget your corrections?"}), @"each question");
    stop();
    shows(panel, kNothing, @"stopped");
}

/// foobar2000's objects are let go of while it can still take them back.
static void testQuit() {
    player()->on_playback_new_track(by("Last One"));
    select({by("Chosen One")});
    using jl::biography::artistWatch;
    using jl::biography::Follow;
    check(artistWatch().artist(Follow::Playing) && artistWatch().artist(Follow::SelectionFirst), @"a track plays, another is selected");
    fake::console.clear();
    fake::services<initquit>()[0]->on_quit();
    check(!artistWatch().artist(Follow::Playing) && !artistWatch().artist(Follow::SelectionFirst), @"neither is kept");
    check(fake::console.empty(), @"and nothing is said");
    check(fake::services<ui_selection_callback>().empty() && fake::services<metadb_io_callback_dynamic_impl_base>().empty(), @"nor heard any more");
    player()->on_playback_new_track(by("Later One"));
    select({by("Chosen Later")});
    check(!artistWatch().artist(Follow::Playing) && !artistWatch().artist(Follow::SelectionFirst), @"nor is one that comes later");
}

int main() {
    @autoreleasepool {
        [NSApplication sharedApplication];
        startServer();
        @autoreleasepool { testServices(); }
        @autoreleasepool { testExceptions(); }
        @autoreleasepool { testOneArtist(); }
        @autoreleasepool { testTexts(); }
        @autoreleasepool { testChooser(); }
        @autoreleasepool { testMenus(); }
        @autoreleasepool { testTracks(); }
        @autoreleasepool { testArtistId(); }
        @autoreleasepool { testFailures(); }
        @autoreleasepool { testChanges(); }
        @autoreleasepool { testTwoPanels(); }
        @autoreleasepool { testHiddenPanel(); }
        @autoreleasepool { testClosedPanel(); }
        @autoreleasepool { testPage(); }
        @autoreleasepool { testSettings(); }
        @autoreleasepool { testQuit(); }
        [NSFileManager.defaultManager removeItemAtPath:g_folder error:nil];
        printf("%s: %d checks, %d failures\n", g_failures == 0 ? "TESTS PASSED" : "TESTS FAILED", g_checks, g_failures);
        return g_failures == 0 ? 0 : 1;
    }
}
