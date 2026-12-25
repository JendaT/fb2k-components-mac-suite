//
//  AlbumArtControllerTests.mm
//  foo_jl_album_art_mac
//
//  A panel from the outside: tracks, fetches, decodes, steps, the slideshow,
//  views, settings, the menu and the thumbnails of a search. PanelFakes.h
//  stands in for everything around the controller and writes down what it is
//  told; the whole must be Reference/panel.txt, which was recorded from the
//  controller as it was before its logic moved to core.
//
//  Threads are the real ones. The test goes on only when nothing is under way.
//

#include "PanelFakes.h"
#include "PanelUnderTest.h"

#pragma clang diagnostic ignored "-Wnonnull"   // the controller doesn't look at who calls

extern "C" void *objc_autoreleasePoolPush(void);
extern "C" void objc_autoreleasePoolPop(void *);

using namespace fakes;
using jl::album_art::hostShutdownGate;

namespace {

enum { kFront = 0, kBack = 1, kDisc = 2, kIcon = 3, kArtist = 4 };

std::string aborted(size_t n = 0) { return fetchAt(n)->abort->is_aborting() ? "aborted" : "goes on"; }

// The nth of the waiting fetches: a Hero fetch gives a picture to the panel.
void give(std::vector<int> available, int type, jl::SharedBytes bytes, bool first = false, jl::SharedBytes palette = nullptr, size_t n = 0) {
    const auto fetch = fetchAt(n);
    fetch->run([&] { (*fetch->onImage)(available, type, bytes, first, palette); });
    settle();
}
void answer(std::vector<int> types, jl::SharedBytes bytes, size_t n = 0) {
    fetchAt(n)->types = std::move(types);
    fetchAt(n)->bytes = std::move(bytes);
    end(n);
}

class Panel {
public:
    explicit Panel(NSDictionary *parameters = nil) {
        @autoreleasepool {
            _controller = [[AlbumArtController alloc] initWithParameters:parameters];
            [controllers() addObject:_controller];
            (void)_controller.view;
            settle();
        }
        _pool = objc_autoreleasePoolPush();
    }
    ~Panel() {
        act("the panel goes");
        objc_autoreleasePoolPop(_pool);                            // what the test autoreleased may hold the controller
        _controller = nil;
        settle();
        while (!inside.empty()) {
            note("its fetch " + aborted());
            end();
        }
        settle();
        note(std::to_string(panels.size()) + " panels left");
    }
    AlbumArtController *operator*() const { return _controller; }
    id<AlbumArtHeroViewDelegate> hero() const { return (id<AlbumArtHeroViewDelegate>)_controller; }
    id<AlbumArtViewDelegate> view() const { return (id<AlbumArtViewDelegate>)_controller; }

    NSMenu *menu() const { return [(id<HasMenu>)_controller contextMenu]; }
    void choose(NSString *title) const {
        act("menu: " + jl::str(title));
        NSMenuItem *item = find(menu(), title);
        if (!item) printf("FAIL no item %s\n", title.UTF8String), exit(1);
        [NSApp sendAction:item.action to:item.target from:item];
        settle();
    }
    void showMenu() const { write(menu(), "  "); }

    void step(int by) const {
        act("step " + std::to_string(by));
        [hero() heroViewStep:by];
        settle();
    }
    void tick() const {
        act("the slideshow's time");
        [hero() heroViewSlideshowTick];
        settle();
    }

private:
    static NSMenuItem *find(NSMenu *menu, NSString *title) {
        for (NSMenuItem *item in menu.itemArray) {
            if ([item.title isEqualToString:title] && !item.submenu) return item;
            if (item.submenu) if (NSMenuItem *inner = find(item.submenu, title)) return inner;
        }
        return nil;
    }
    static void write(NSMenu *menu, const std::string &indent) {
        for (NSMenuItem *item in menu.itemArray) {
            if (item.isSeparatorItem) {
                note(indent + "---");
                continue;
            }
            note(indent + (item.state == NSControlStateValueOn ? "[x] " : "[ ] ") + jl::str(item.title) + (item.enabled ? "" : " (off)"));
            if (item.submenu) write(item.submenu, indent + "    ");
        }
    }
    AlbumArtController *_controller;
    void *_pool;
};

void changed() {
    for (const auto &weak : std::vector(panels)) if (const auto panel = weak.lock()) panel->trackSourceChanged();
    settle();
}
void play(const metadb_handle_ptr &t) {
    act(t.is_valid() ? "plays " + t->title : "stops");
    playing = t;
    changed();
}

void reset(const char *name) {
    section(name);
    playing.release();
    selected.release();
    online = confirmation = searchable = showable = gateOpen = true;
    for (const std::string &key : settings->keys("foo_jl_album_art.")) settings->erase(key);
}
void stored() {
    for (const std::string &key : settings->keys("foo_jl_album_art.")) {
        const std::string text = settings->getString(key, "");
        note("stored " + key + " = " + (text.empty() ? std::to_string(settings->getInt(key, -1)) : text));
    }
}

#pragma mark - Hero

// A playing track with a front, a back and a disc, of which the first is shown.
void startWithThree(const metadb_handle_ptr &t, int width = 31) {
    play(t);
    act("three pictures arrive");
    give({kFront, kBack, kDisc}, kFront, picture(width), true);
    give({kFront, kBack, kDisc}, kBack, picture(width + 1));
    give({kFront, kBack, kDisc}, kDisc, picture(width + 2));
    end();
}

void testHeroSteps() {
    reset("steps");
    Panel panel;
    startWithThree(track("A"));
    panel.step(1);
    panel.step(1);
    panel.step(1);
    panel.step(-1);
    panel.step(-1);
    act("the third dot, the same again, and one too far");
    [panel.hero() heroViewShowIndex:2];
    settle();
    [panel.hero() heroViewShowIndex:2];
    settle();
    [panel.hero() heroViewShowIndex:3];
    settle();
    act("three quick steps");
    [panel.hero() heroViewStep:1];
    [panel.hero() heroViewStep:1];
    [panel.hero() heroViewStep:-1];
    settle();
    act("two quick steps back from the first");
    [panel.hero() heroViewStep:-1];
    [panel.hero() heroViewStep:-1];
    settle();
    panel.step(-7);
}

void testHeroArrival() {
    reset("the others arrive first");
    Panel panel;
    play(track("A"));
    act("a back, then the front");
    fetchAt(0)->run([&] {
        (*fetchAt(0)->onImage)({kFront, kBack}, kBack, picture(32), false, nullptr);
    });
    settle();
    give({kFront, kBack}, kFront, picture(31), true);
    end();
    panel.step(1);

    reset("steps to a picture whose bytes haven't come");
    playing.release();
    play(track("B"));
    give({kFront, kBack, kDisc}, kFront, picture(41), true);
    panel.step(1);
    panel.step(1);
    act("the back comes, then the disc");
    give({kFront, kBack, kDisc}, kBack, picture(42));
    give({kFront, kBack, kDisc}, kDisc, picture(43));
    end();

    reset("a picture waited for is missing");
    play(track("C"));
    give({kFront, kBack, kDisc}, kFront, picture(51), true);
    panel.step(1);
    act("the back is missing");
    give({kFront, kDisc}, kBack, nullptr);
    give({kFront, kDisc}, kDisc, picture(53));
    end();
    panel.step(1);

    reset("missing before the first picture");
    play(track("D"));
    give({kFront, kBack}, kDisc, nullptr);
    give({kBack}, kFront, nullptr);
    give({kBack}, kBack, picture(62), true);
    end();
    panel.step(1);
}

void testHeroUndecodable() {
    reset("the start doesn't decode");
    Panel panel;
    play(track("A"));
    give({kFront, kBack}, kFront, rubbish(), true);
    give({kFront, kBack}, kBack, picture(32));
    end();
    panel.step(1);
    panel.tick();

    reset("no art");
    play(track("B"));
    give({}, kFront, nullptr, true);
    end();

    reset("another doesn't decode");
    play(track("C"));
    give({kFront, kBack, kDisc}, kFront, picture(51), true);
    give({kFront, kBack, kDisc}, kBack, rubbish());
    give({kFront, kBack, kDisc}, kDisc, picture(53));
    end();
    panel.step(1);

    reset("one waited for doesn't decode");
    play(track("D"));
    give({kFront, kBack, kDisc}, kFront, picture(61), true);
    give({kFront, kBack, kDisc}, kBack, picture(62));
    act("two steps, then the disc");
    [panel.hero() heroViewStep:1];
    [panel.hero() heroViewStep:1];
    settle();
    give({kFront, kBack, kDisc}, kDisc, rubbish());
    end();
    panel.step(1);
}

void testHeroSlideshow() {
    reset("slideshow");
    Panel panel;
    startWithThree(track("A"));
    panel.tick();
    panel.tick();
    panel.tick();

    play(track("B"));
    give({kFront, kBack, kDisc}, kFront, picture(41), true);
    panel.tick();
    panel.tick();
    act("a step while the slideshow waits: from the shown one");
    [panel.hero() heroViewStep:-1];
    settle();
    give({kFront, kBack, kDisc}, kBack, picture(42));
    give({kFront, kBack, kDisc}, kDisc, picture(43));
    end();

    play(track("C"));
    give({kFront, kBack, kDisc}, kFront, picture(51), true);
    panel.tick();
    act("the gate closes before the picture is there");
    gateOpen = false;
    give({kFront, kBack, kDisc}, kBack, picture(52));
    gateOpen = true;
    give({kFront, kBack, kDisc}, kDisc, picture(53));
    end();
    panel.tick();

    act("one picture");
    play(track("D"));
    give({kDisc}, kDisc, picture(61), true);
    end();
    panel.tick();
    panel.step(1);
}

void testHeroTracks() {
    reset("tracks");
    Panel panel;
    const metadb_handle_ptr a = track("A"), b = track("B");
    startWithThree(a);
    act("the same track again");
    changed();
    panel.step(1);
    play(b);
    act("a step in A's pictures while B is fetched");
    [panel.hero() heroViewStep:1];
    settle();
    [panel.hero() heroViewStep:1];
    settle();
    give({kFront, kBack}, kFront, picture(41), true);
    give({kFront, kBack}, kBack, picture(42));
    end();

    act("two changes of track before an answer");
    play(a);
    give({kFront, kBack}, kFront, picture(31), true);
    end();
    play(b);
    play(a);
    note("the first " + aborted(0) + ", the second " + aborted(1));
    act("the first answers after all");
    give({kFront}, kFront, picture(41), true);
    end();
    give({kBack}, kBack, picture(32), true);
    end();

    act("the text changes before and after the art");
    a->title = "A2";
    for (const auto &weak : panels) weak.lock()->playingTrackInfoChanged();
    metadb_handle_list tags;
    tags.add_item(b);
    for (const auto &weak : panels) weak.lock()->tracksChanged(tags);
    tags.add_item(a);
    for (const auto &weak : panels) weak.lock()->tracksChanged(tags);
    play(b);
    for (const auto &weak : panels) weak.lock()->playingTrackInfoChanged();
    for (const auto &weak : panels) weak.lock()->tracksChanged(tags);
    end();

    play({});
    act("a selection, then playback");
    selected = a;
    changed();
    give({}, kFront, nullptr, true);
    end();
    play(b);
}

void testHeroRefresh() {
    reset("refresh keeps the picture");
    Panel panel;
    const metadb_handle_ptr a = track("A");
    startWithThree(a);
    panel.choose(@"Refresh");
    act("a step meanwhile");
    [panel.hero() heroViewStep:1];
    settle();
    act("the answer to the refresh");
    give({kFront, kBack, kDisc}, kFront, picture(31), true);
    end();
    panel.step(1);
    panel.choose(@"Refresh");
    give({kFront, kBack}, kFront, picture(31), true, nullptr);
    give({kFront, kBack}, kBack, picture(32));
    end();
    panel.step(1);
    [*panel refreshArtwork];
    settle();
    act("the back is kept, the colours are the front's");
    give({kFront, kBack}, kBack, picture(32), true, picture(31));
    give({kFront, kBack}, kFront, picture(31));
    end();
    act("the front doesn't decode as a sample");
    [*panel refreshArtwork];
    settle();
    give({kFront, kBack}, kBack, picture(32), true, rubbish());
    end();
    act("no track");
    play({});
    [*panel refreshArtwork];
    settle();
}

void testHeroHidden() {
    reset("hidden");
    showable = false;
    const metadb_handle_ptr a = track("A"), b = track("B");
    playing = a;
    Panel panel;
    act("shown");
    showable = true;
    [panel.hero() heroViewVisibilityChanged];
    settle();
    give({kFront, kBack}, kFront, picture(31), true);
    give({kFront, kBack}, kBack, picture(32));
    end();
    [panel.hero() heroViewVisibilityChanged];
    panel.step(1);

    act("hidden, refreshed, shown: keeps the picture");
    showable = false;
    [panel.hero() heroViewVisibilityChanged];
    [*panel refreshArtwork];
    settle();
    showable = true;
    [panel.hero() heroViewVisibilityChanged];
    settle();
    act("hidden while it fetches, and refreshed");
    showable = false;
    [*panel refreshArtwork];
    settle();
    note("the fetch " + aborted());
    give({kFront}, kFront, picture(33), true);
    end();
    act("another track, refreshed: starts at the front");
    play(b);
    [*panel refreshArtwork];
    settle();
    showable = true;
    [panel.hero() heroViewVisibilityChanged];
    settle();
    end();
    act("hidden, another track, a stop, shown");
    showable = false;
    play(a);
    play({});
    showable = true;
    [panel.hero() heroViewVisibilityChanged];
    settle();
}

#pragma mark - Views and settings

void testViews() {
    reset("views");
    playing = track("A");
    Panel panel;
    give({kFront, kBack}, kFront, picture(31), true);
    panel.choose(@"Classic View");
    stored();
    note("the hero's fetch " + aborted());
    end();
    answer({kFront, kBack}, picture(31));
    panel.choose(@"Classic View");
    panel.choose(@"Hero View");
    stored();
    give({kFront, kBack}, kFront, picture(31), true);
    end();
    act("without a track");
    play({});
    panel.choose(@"Classic View");
    panel.choose(@"Hero View");
}

void testTwoPanels() {
    reset("two panels, and one whose layout decides");
    Panel first, second(@{@"view" : @"HERO", @"square" : @"", @"zoomable" : @"no"}), page(@{@"jl_host" : @"shell", @"jl_slot" : @"page"});
    first.choose(@"Classic View");
    second.choose(@"Classic View");
    first.choose(@"Hero View");
    page.choose(@"20 Seconds");
    page.choose(@"Slideshow");
    page.choose(@"Classic View");
    stored();
    act("the menus");
    first.showMenu();
}

void testParameters() {
    reset("a type makes it Classic");
    playing = track("A");
    selected = track("S");
    {
        Panel panel(@{@"type" : @"back"});
        answer({kFront, kBack}, picture(32));
        panel.choose(@"Hero View");
        stored();
        act("the start is the layout's type");
    }
    reset("an unknown type counts too");
    playing = track("A");
    { Panel panel(@{@"type" : @"poster"}); }
    reset("an empty one doesn't, and other values than text");
    playing = track("A");
    { Panel panel(@{@"type" : @"", @"view" : @7, @"square" : @1}); }
    reset("view goes before type");
    playing = track("A");
    { Panel panel(@{@"type" : @"disc", @"view" : @"Hero"}); }
    reset("the shell's page follows the playing track, but not in Classic");
    playing = track("A");
    selected = track("S");
    {
        Panel panel(@{@"jl_host" : @"shell", @"jl_slot" : @"page"});
        end();
        panel.choose(@"Classic View");
    }
    reset("the shell's sidebar follows the selection");
    playing = track("A");
    selected = track("S");
    { Panel panel(@{@"jl_host" : @"shell", @"jl_slot" : @"sidebar"}); }
}

#pragma mark - Classic

void testClassic() {
    reset("classic");
    settings->setString("foo_jl_album_art.view.layout", "classic");
    const metadb_handle_ptr a = track("A"), b = track("B");
    playing = a;
    Panel panel;
    answer({kFront, kDisc, kArtist}, picture(31));
    act("arrows");
    [panel.view() albumArtViewNavigateNext:nil];
    settle();
    answer({kFront, kDisc, kArtist}, picture(33));
    [panel.view() albumArtViewNavigateNext:nil];
    settle();
    answer({kFront, kDisc, kArtist}, picture(35));
    [panel.view() albumArtViewNavigateNext:nil];
    settle();
    answer({kFront, kDisc, kArtist}, picture(31));
    [panel.view() albumArtViewNavigatePrevious:nil];
    settle();
    answer({kFront, kDisc, kArtist}, picture(35));
    [panel.view() albumArtViewNavigatePrevious:nil];
    settle();
    answer({kFront, kDisc, kArtist}, picture(33));
    panel.choose(@"Icon");
    answer({kFront, kDisc, kArtist}, nullptr);
    act("back from a type it hasn't");
    [panel.view() albumArtViewNavigatePrevious:nil];
    settle();
    answer({kFront, kDisc, kArtist}, picture(35));
    panel.choose(@"Icon");
    answer({kFront, kDisc, kArtist}, rubbish());
    act("on from a type it hasn't");
    [panel.view() albumArtViewNavigateNext:nil];
    settle();
    answer({kFront}, picture(31));
    act("the same track again");
    changed();
    act("another one meanwhile");
    play(b);
    note("the first " + aborted(0));
    answer({kFront, kBack}, picture(31), 0);
    act("two steps on, with the types of before");
    [panel.view() albumArtViewNavigateNext:nil];
    settle();                                                      // else the second may overtake it before it asks the host
    [panel.view() albumArtViewNavigateNext:nil];
    settle();
    note("the others " + aborted(0) + " and " + aborted(1) + ", the last " + aborted(2));
    end();
    end();
    answer({}, nullptr);
    [panel.view() albumArtViewNavigateNext:nil];
    [panel.view() albumArtViewNavigatePrevious:nil];
    settle();
    panel.choose(@"Refresh");
    play({});
    end();
    panel.choose(@"Disc");
    panel.choose(@"Refresh");
    play(a);
}

#pragma mark - Menu

void testMenus() {
    reset("menus");
    Panel panel;
    act("no track");
    panel.showMenu();
    startWithThree(track("A"));
    panel.step(1);
    act("offline, with a remembered choice");
    online = confirmation = false;
    panel.showMenu();
    panel.choose(@"Reset Artwork Save Options");
    online = confirmation = true;
    panel.choose(@"Disc");
    panel.choose(@"Disc");
    panel.choose(@"Front Cover");
    panel.choose(@"Slideshow");
    panel.choose(@"30 Seconds");
    stored();
    panel.showMenu();
    panel.choose(@"Slideshow");
    stored();
    act("classic");
    panel.choose(@"Classic View");
    answer({kFront, kBack}, picture(31));
    panel.choose(@"Back Cover");
    answer({kFront, kBack}, picture(32));
    panel.showMenu();
    panel.choose(@"Fetch Missing...");
}

#pragma mark - Thumbnails

jl::album_art::RemoteArtwork result(const std::string &name, std::optional<std::string> thumbnail) {
    return {.sourceId = "s", .sourceName = "S", .thumbnailUrl = std::move(thumbnail), .fullUrl = "https://a.example/full/" + name};
}
std::string thumb(const std::string &name) { return "https://a.example/small/" + name; }

void writeRequests() {
    settle();
    for (const std::string &line : newRequests()) note("asks " + line);
}
// The oldest of the thumbnails asked for.
void deliver(jl::SharedBytes bytes) {
    act(bytes ? "a thumbnail comes" : "a thumbnail fails");
    answerRequest(bytes);
    writeRequests();
}

void testThumbnails() {
    reset("thumbnails");
    Panel panel;
    act("without a track");
    [*panel fetchMissingArtwork];
    playing = track("A");
    changed();
    end();
    searchable = false;
    [*panel fetchMissingArtwork];
    searchable = true;
    act("a search");
    [*panel fetchMissingArtwork];
    search.started();
    search.progress("Searching S");
    const auto one = result("one", thumb("1")), two = result("two", thumb("2")), three = result("three", std::nullopt), four = result("four", ""), same = result("same", thumb("1"));
    search.found({one, two});
    writeRequests();
    deliver(picture(71));
    act("more results, in another order");
    search.found({two, three, same, one, four});
    writeRequests();
    deliver(nullptr);
    deliver(picture(73));
    deliver(rubbish());
    act("clicks");
    [panel.view() albumArtView:(id)[NSNull null] didSelectThumbnailAtIndex:1];
    [panel.view() albumArtView:(id)[NSNull null] didSelectThumbnailAtIndex:5];
    [panel.view() albumArtView:(id)[NSNull null] didSelectThumbnailAtIndex:-1];

    act("twelve results");
    [*panel fetchMissingArtwork];
    std::vector<jl::album_art::RemoteArtwork> many;
    for (int i = 0; i < 12; i++) many.push_back(result("r" + std::to_string(i), thumb("t" + std::to_string(i))));
    search.found(many);
    writeRequests();
    deliver(picture(80));
    deliver(picture(81));
    act("a click on the second");
    [panel.view() albumArtView:(id)[NSNull null] didSelectThumbnailAtIndex:1];
    act("cancelled by the user: what was asked for ends, and fails");
    [panel.view() albumArtViewDidRequestCancelSearch:nil];
    deliver(picture(82));
    note(std::to_string(cancelledRequests()) + " cancelled");
    act("found nothing more");
    search.found({});
    writeRequests();
    act("another track");
    playing = track("B");
    changed();
    end();
    while (cancelledRequests() > 0) deliver(picture(83));
    [panel.view() albumArtView:(id)[NSNull null] didSelectThumbnailAtIndex:0];
}

#pragma mark - The end

// The next three have their own checks: the story was recorded before what they look at.

bool told(size_t from, const char *line) {
    return std::find(story.begin() + (ptrdiff_t)from, story.end(), std::string("  ") + line) != story.end();
}

void testDriveComesBack() {
    TEST_CONTEXT("the drive comes back");
    for (NSString *layout in @[ @"hero", @"classic" ]) for (NSNotificationName event in @[ NSWorkspaceDidMountNotification, NSWorkspaceDidWakeNotification ]) {
        reset("the drive comes back");
        driveThere = false;
        playing = track("A");
        Panel panel(@{@"view" : layout});
        const auto noPicture = [&] {
            if ([layout isEqual:@"hero"]) give({}, kFront, nullptr, true);
            end();
        };
        size_t before = story.size();
        noPicture();
        CHECK_TRUE(told(before, "view: drive missing"), "it is said");
        [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:event object:NSWorkspace.sharedWorkspace];
        settle();
        CHECK_EQ(inside.size(), 1u, "fetched again");
        driveThere = true;
        before = story.size();
        if (!inside.empty()) noPicture();
        CHECK_TRUE(told(before, "view: drive there"), "no longer said");
        [NSWorkspace.sharedWorkspace.notificationCenter postNotificationName:event object:NSWorkspace.sharedWorkspace];
        settle();
        CHECK_EQ(inside.size(), 0u, "not without a reason");
    }
    driveThere = true;
}

void testHiddenClassic() {
    TEST_CONTEXT("Classic hidden");
    reset("Classic hidden");
    playing = track("A");
    showable = false;
    {
        Panel panel(@{@"view" : @"classic"});
        CHECK_EQ(inside.size(), 0u, "nothing is fetched");
        showable = true;
        [panel.view() albumArtViewVisibilityDidChange:(AlbumArtView *)[*panel view]];
        settle();
        CHECK_EQ(inside.size(), 1u, "fetched once shown");
        answer({kFront}, picture(31));
    }
    showable = true;
}

// What is left for the main thread is a fraction of the decoding.
void testDecodedOnTheWorker() {
    TEST_CONTEXT("decoding");
    CHECK_TRUE(Pictures().whole(rubbish()) == nullptr, "no picture");
    constexpr int kSide = 3000;
    NSBitmapImageRep *noise = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:kSide pixelsHigh:kSide bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO
                                                                  colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    arc4random_buf(noise.bitmapData, (size_t)(noise.bytesPerRow * kSide));
    const auto bytes = std::make_shared<const jl::Bytes>(jl::bytes([noise representationUsingType:NSBitmapImageFileTypeJPEG properties:@{}]));
    const auto seconds = [](NSImage *image) {
        NSBitmapImageRep *into = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:64 pixelsHigh:64 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
                                                                     colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:into];
        const double start = clock();                              // the process's own time, so that a busy machine doesn't count
        [image drawInRect:NSMakeRect(0, 0, 64, 64)];
        const double taken = (clock() - start) / CLOCKS_PER_SEC;
        [NSGraphicsContext restoreGraphicsState];
        return taken;
    };
    const AnyPicture made = Pictures().whole(bytes);
    const double ready = seconds(shown<NSImage>(made)), raw = seconds([[NSImage alloc] initWithData:jl::data(bytes)]);
    CHECK_TRUE(ready * 3 < raw, "decoded before it is drawn");
}

void testQuit() {
    reset("quit");
    const metadb_handle_ptr a = track("A");
    {
        Panel hero;
        startWithThree(a);
        hero.step(1);
        play(track("B"));
        play(a);
        act("the gate closes");
        hostShutdownGate().beginShutdown();
        for (const auto &weak : panels) weak.lock()->releaseTracksForQuit();
        for (const auto &fetch : std::vector(inside)) fetch->run([&] { (*fetch->onImage)({kFront}, kFront, picture(31), true, nullptr); });
        for (const auto &fetch : std::exchange(inside, {})) fetch->finish();
        note(std::to_string(hostShutdownGate().waitForDrain(jl::Millis(60000))) + " fetches left");
        settle();
        playing.release();
        note(std::to_string(a->holders() - 1) + " hold the track");
        playing = a;
        changed();
        [*hero refreshArtwork];
        [hero.hero() heroViewVisibilityChanged];
        settle();
        note(std::to_string(a->holders() - 2) + " hold the track");
    }
    playing.release();
}

}  // namespace

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        void (*const tests[])() = {testHeroSteps, testHeroArrival, testHeroUndecodable, testHeroSlideshow, testHeroTracks, testHeroRefresh, testHeroHidden,
                                   testViews, testTwoPanels, testParameters, testClassic, testMenus, testThumbnails};
        for (const auto test : {testDriveComesBack, testHiddenClassic, testDecodedOnTheWorker}) @autoreleasepool { test(); }
        story.clear();
        for (const auto test : tests) @autoreleasepool { test(); }
        @autoreleasepool { testQuit(); }                           // no fetch starts after it

        NSString *path = [[@__FILE__ stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Reference/panel.txt"];
        NSString *made = [[jl::ns(story) componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"];
        if (NSString *record = NSProcessInfo.processInfo.environment[@"JL_PANEL_LOG"]) [made writeToFile:record atomically:YES encoding:NSUTF8StringEncoding error:nil];
        NSArray<NSString *> *expected = [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] componentsSeparatedByString:@"\n"];
        NSArray<NSString *> *lines = [made componentsSeparatedByString:@"\n"];
        std::string where;
        for (NSUInteger i = 0; i < MAX(lines.count, expected.count); i++) {
            NSString *line = i < lines.count ? lines[i] : nil, *wanted = i < expected.count ? expected[i] : nil;
            if ([wanted hasPrefix:@"== "]) where = wanted.UTF8String;
            TEST_CONTEXT(where.c_str());
            const std::string number = "line " + std::to_string(i + 1);
            CHECK_STR_EQ(line, wanted, number.c_str());
            if (g_failures > 20) break;
        }
    }
    return test_summary("AlbumArtControllerTests");
}
