//
//  PanelFixture.h
//  foo_simplaylist_mac
//
//  A whole panel for a suite: core's controller in the Mac's window, with the component's own parts, callbacks, router and
//  stores, against Tests/FakeSdkHost. What surrounds a panel stands in here and writes down what it was asked: the art
//  cache, the search, the status host, the welcome sheet and the preferences pages. No window is ever on the screen, and a
//  menu that would pop up is kept instead. Include it once, with "TEST_LIBS: panel" in the suite.
//

#pragma once

#import "../src/Core/AlbumArtCache.h"
#import "../src/Core/ArtPlatform.h"
#import "../src/Core/ConfigHelper.h"
#import "../src/Core/SimPlaylistNotifications.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/BackgroundLayoutBuilder.h"
#include "../src/Integration/HostServices.h"
#import "../src/Integration/PlaylistCallbacks.h"
#include "../src/Integration/PlaylistPolicies.h"
#include "../src/Integration/PlayRouterService.h"
#include "../src/Integration/SearchPageShortcut.h"
#include "../src/Integration/SimPlaylistSettingsLoader.h"
#include "../src/Integration/SourceHost.h"
#import "../src/Integration/StatusHost.h"
#import "../src/Integration/WelcomeCoordinator.h"
#import "../src/UI/SimPlaylistBehaviorPreferences.h"
#import "../src/UI/SimPlaylistFindBar.h"
#import "../src/UI/SimPlaylistPanelController.h"
#import "../src/UI/SimPlaylistPanelWindow.h"
#import "../src/UI/SimPlaylistPreferences.h"

#import "HostFakes.h"
#include "simplaylist/LocalGroups.h"
#include "simplaylist/PanelCovers.h"
#include "simplaylist/fb2k/ArtHostTracks.h"
#include "simplaylist/fb2k/OpenPanels.h"
#include "simplaylist/fb2k/PanelAccess.h"
#include "../../../shared/mac/Bridge.h"

#import <objc/message.h>
#import <objc/runtime.h>

#include <set>

namespace panel_fixture {

using namespace host_fakes;
using fake_host::state;
using Lines = std::vector<std::string>;

inline Lines g_log;  // main
inline void note(const std::string &line) { g_log.push_back(line); }
inline NSMenu *g_menu = nil;                       // the last one that would have popped up
inline std::function<void(NSMenu *)> g_onMenu;     // while it would be open
inline int g_beeps = 0;
inline NSUInteger g_buttons = 0;                     // the mouse's, whatever the user holds meanwhile
struct Redraw {
    __weak NSView *view = nil;
    bool whole = false;
    NSRect area = NSZeroRect;
};
inline std::vector<Redraw> g_redraws;              // what a list was asked to draw anew
inline std::vector<std::pair<__weak NSView *, NSSize>> g_sizes;   // each size a list was given

inline void expectLines(const Lines &want, const char *what, const char *file, int line) {
    const Lines got = std::exchange(g_log, {});
    g_checks++;
    if (got == want) return;
    FAIL_AT(file, line, "%s", what);
    for (const std::string &one : got) printf("    got  %s\n", one.c_str());
    for (const std::string &one : want) printf("    want %s\n", one.c_str());
}
#define EXPECT(what, ...) panel_fixture::expectLines(panel_fixture::Lines __VA_ARGS__, what, __FILE__, __LINE__)
// What the host was asked to change since the last time.
#define EXPECT_HOST(what, ...) (panel_fixture::g_log = std::exchange(fake_host::state().log, {}), EXPECT(what, __VA_ARGS__))

inline void expectText(const std::string &got, const std::string &want, const char *what, const char *file, int line) {
    g_checks++;
    if (got == want) return;
    FAIL_AT(file, line, "%s: got \"%s\", expected \"%s\"", what, got.c_str(), want.c_str());
}
#define CHECK_STR(got, want, what) panel_fixture::expectText(got, want, what, __FILE__, __LINE__)

const std::string kPrefix = "foo_simplaylist_mac.";
inline void storeText(const char *key, const std::string &value) { state().config[kPrefix + key] = value; }
inline void storeNumber(const char *key, int64_t value) { state().numbers[kPrefix + key] = value; }

// --- The art cache ---

struct Art {
    std::map<std::string, NSImage *> images;       // by key: cover and size
    std::map<std::string, NSImage *> standIns;     // by cover
    std::set<std::string> none, confirmedNone, outOfDate, wanted;
    uint64_t generation = 1, panels = 0;
    NSImage *placeholder = nil;                    // else one that draws nothing
};
inline Art g_art;
inline std::function<NSImage *(const std::string &key)> g_artOf;   // a suite's own images

}  // namespace panel_fixture

@implementation AlbumArtCache
+ (instancetype)sharedCache {
    static AlbumArtCache *cache = [[AlbumArtCache alloc] init];
    return cache;
}
+ (void)stopLoadsForHostShutdown { panel_fixture::note("art: stop"); }
+ (void)tracksDidChange:(metadb_handle_list_cref)tracks {}
- (BOOL)isWaitingForArtInView { return NO; }
- (void)clearCache {}
- (void)clearArtStoreWithCompletion:(dispatch_block_t)completion {}
- (void)artStoreBytesWithCompletion:(void (^)(uint64_t))completion {}
+ (void)sweepArtStore {}
+ (NSImage *)placeholderImage {
    static NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(1, 1)];
    return panel_fixture::g_art.placeholder ?: image;
}
@end

namespace panel_fixture {
struct Cover final : art::ArtPicture {
    NSImage *image;
    explicit Cover(NSImage *i) : image(i) {}
    size_t bytes() const override { return 1; }
};
struct Covers final : art::CoverSource {
    static art::ArtPicturePtr in(const std::map<std::string, NSImage *> &images, const std::string &name) {
        const auto found = images.find(name);
        return found == images.end() ? nullptr : std::make_shared<Cover>(found->second);
    }
    uint64_t newPanel() override { return ++g_art.panels; }
    void setWanted(uint64_t panel, std::vector<Want> visible, std::vector<Want> overscan) override {
        std::string line = "art " + std::to_string(panel) + ":";
        g_art.wanted.clear();
        for (const Want &want : visible) line += " " + want.key, g_art.wanted.insert(want.key);
        if (!overscan.empty()) line += " then";
        for (const Want &want : overscan) line += " " + want.key, g_art.wanted.insert(want.key);
        note(line);
    }
    void removePanel(uint64_t panel) override { note("art " + std::to_string(panel) + " gone"); }
    bool isWanted(uint64_t, const std::string &key) const override { return g_art.wanted.count(key) > 0; }
    art::ArtPicturePtr cached(const std::string &key) override {
        NSImage *image = g_artOf ? g_artOf(key) : nil;
        return image ? std::make_shared<Cover>(image) : in(g_art.images, key);
    }
    bool isOutOfDate(const std::string &key) const override { return g_art.outOfDate.count(key) > 0; }
    art::ArtPicturePtr standIn(const std::string &cover, int) override { return in(g_art.standIns, cover); }
    bool hasNoImage(const std::string &cover) const override { return g_art.none.count(cover) > 0; }
    bool hasConfirmedNoArt(const std::string &cover) const override { return g_art.confirmedNone.count(cover) > 0; }
    uint64_t generation() const override { return g_art.generation; }
};
}  // namespace panel_fixture
art::CoverSource &simplaylist::coverSource() {
    static auto *const covers = new panel_fixture::Covers();
    return *covers;
}
std::shared_ptr<const art::ArtJob> art::makeArtJob(const metadb_handle_ptr &, const QuitGate &) { return nullptr; }
NSImage *simplaylist::art::imageOf(const ArtPicturePtr &picture) {
    return picture ? static_cast<const panel_fixture::Cover &>(*picture).image : nil;
}

// --- What else surrounds a panel ---

namespace panel_fixture {
inline int g_backs = 0;

// What the search's one source, Tide, has of every track. None: it has nothing.
inline std::optional<jl::simplaylist::search::TrackSource> g_source;
namespace s = jl::simplaylist::search;
struct Source final : s::SearchProvider {
    void read(Facts &out) override {
        out.name = "Tide";
        out.guid = "{P}";
        out.caps = jl::jl_cap_resolve;
        out.kinds = jl::jl_kind_bit(jl::jl_kind_track);
    }
    jl::jl_source_state state(std::string &) override { return !g_source || g_source->ready() ? jl::jl_state_ready : jl::jl_state_signed_out; }
    uint32_t debounceMs() override { return 0; }
    jl::jl_context naturalContext(jl::jl_entity_kind) override { return {}; }
    void openSettings() override {}
    std::shared_ptr<s::SearchTask> search(const jl::jl_search_query &, LocalScope, size_t, std::shared_ptr<s::SearchSink>) override { return nullptr; }
    std::shared_ptr<s::SearchTask> resolve(const jl::jl_entity_ref *, size_t, const s::ResolveHow &, std::shared_ptr<s::ResolveSink>) override { return nullptr; }
    bool related(const std::string &, uint32_t, jl::jl_relation relation, jl::jl_entity_kind &, std::string &) override {
        return g_source && g_source->answers((SourceRelations::Relation)relation);
    }
};
struct SearchWorld final : s::SearchSurroundings, s::SearchRouter {
    void providers(const std::function<void(std::shared_ptr<s::SearchProvider>)> &each) override { each(std::make_shared<Source>()); }
    void say(const std::string &) override {}
    s::TrackHandle keep(metadb_handle *) override { return nullptr; }
    s::TrackHandle trackAt(const std::string &, uint32_t) override { return nullptr; }
    std::shared_ptr<const s::SearchTracks> tracksOf(const std::vector<s::TrackHandle> &) override { return nullptr; }
    HostFileStats fileStats(const s::TrackHandle &) override { return {}; }
    std::string localGuid() override { return {}; }
    uint64_t localCorpus() override { return 0; }
    bool localStale() override { return false; }
    std::string localSortPattern() override { return {}; }
    void releaseLocal() override {}
    void stopLocal() override {}
    bool browsingOn() override { return simplaylist::browsingOn(); }
    bool show(const s::SearchTracks &, const FoundShow &, const TrackSet *, ShowBy, std::optional<ShowHold> &) override { return false; }
    bool play(const s::SearchTracks &, size_t, const FoundShow &, bool) override { return false; }
    bool queue(const s::SearchTracks &) override { return false; }
    bool holds(ShowHold &) override { return false; }
    std::optional<ShowHold> browserHold() override { return std::nullopt; }
    std::optional<size_t> placeInBrowser(const s::SearchTracks &, size_t) override { return std::nullopt; }
};
}  // namespace panel_fixture

namespace panel_fixture { inline StatusFlow *g_status = nullptr; }   // a suite's own
StatusFlow *simplaylist::statusFlow() { return panel_fixture::g_status; }
void simplaylistStatusQueuePanelsChanged() {}
void simplaylistStopStatusForQuit() { panel_fixture::note("status: stop"); }
void SimPlaylistShowPreferencesPage(void) { panel_fixture::note("preferences page"); }
void SimPlaylistShowBehaviorPage(void) { panel_fixture::note("behavior page"); }

namespace simplaylist {
void welcomeNoteLanded(NSView *) {}
void stopWelcome() { panel_fixture::note("welcome: stop"); }
void installSearchPageShortcut() {}
void stopSearchPageShortcut() {}
void runBackToResults(NSWindow *) { panel_fixture::g_backs++; }
BackgroundBuilder *backgroundBuilder() { return nullptr; }
void backgroundBuilderNoteOpen(const std::optional<PlaylistRef> &) {}
void backgroundBuilderNoteActivity() {}
void backgroundBuilderNoteEdited(const PlaylistRef &) {}
void stopBackgroundBuilderForQuit() { panel_fixture::note("background builder: stop"); }
void startFinderOpenPolicy() {}
void stopFinderOpenPolicy() {}
void startPlayingPlaylistGuard() {}
void stopPlayingPlaylistGuard() {}
void startLibrarySelectionSort() {}
void stopLibrarySelectionSort() {}
void sortLibrarySelection() {}
namespace search {
SearchHost *searchHost() {
    static auto *const world = new panel_fixture::SearchWorld();
    static auto *const clock = new std::shared_ptr<jl::Clock>(jl::makeClock());
    static auto *const host = new SearchHost(*world, *world, hostExecutor(), **clock, hostSettings());
    return host;
}
void stopSearchForQuit() { panel_fixture::note("search: stop"); }
std::optional<TrackSource> sourceOfTrack(const std::string &location, uint32_t subsong, const std::vector<SourceRelations::Relation> &asked) {
    return searchHost()->sourceOfTrack(location, subsong, asked);
}
}  // namespace search
}  // namespace simplaylist

namespace panel_fixture {

inline BOOL keepMenu(NSMenu *menu, SEL, NSMenuItem *, NSPoint, NSView *) {
    g_menu = menu;
    if (g_onMenu) g_onMenu(menu);
    return NO;
}
inline bool g_redrawingWhole = false;
inline void redrawIn(SimPlaylistPanelList *view, SEL command, NSRect area) {
    if (!g_redrawingWhole) g_redraws.push_back({view, (bool)NSContainsRect(area, view.bounds), area});
    struct objc_super up = {view, [NSView class]};
    ((void (*)(struct objc_super *, SEL, NSRect))objc_msgSendSuper)(&up, command, area);
}
inline void redrawWhole(SimPlaylistPanelList *view, SEL command, BOOL on) {
    if (on) g_redraws.push_back({view, true, view.bounds});
    struct objc_super up = {view, [NSView class]};
    g_redrawingWhole = true;
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&up, command, on);
    g_redrawingWhole = false;
}
inline void sized(SimPlaylistPanelList *view, SEL command, NSSize size) {
    g_sizes.emplace_back(view, size);
    struct objc_super up = {view, [NSView class]};
    ((void (*)(struct objc_super *, SEL, NSSize))objc_msgSendSuper)(&up, command, size);
}
// Before the first panel.
inline void begin() {
    // The size of a list mustn't depend on this Mac's scrollers.
    [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"AppleShowScrollBars" : @"WhenScrolling"} forName:NSArgumentDomain];
    [NSApplication sharedApplication];
    class_addMethod([SimPlaylistPanelList class], @selector(setNeedsDisplayInRect:), (IMP)redrawIn, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    class_addMethod([SimPlaylistPanelList class], @selector(setNeedsDisplay:), (IMP)redrawWhole, "v@:B");
    class_addMethod([SimPlaylistPanelList class], @selector(setFrameSize:), (IMP)sized, "v@:{CGSize=dd}");
    method_setImplementation(class_getInstanceMethod([NSMenu class], @selector(popUpMenuPositioningItem:atLocation:inView:)), (IMP)keepMenu);
    method_setImplementation(class_getClassMethod([NSEvent class], @selector(pressedMouseButtons)),
                             imp_implementationWithBlock(^NSUInteger(id) { return g_buttons; }));
    char folder[] = "/tmp/simplaylist-panel.XXXXXX";
    state().profile = std::string("file://") + mkdtemp(folder);
}

// Albums of this many tracks, "<name> 0" first, each track /music/<name>/<n>.
inline size_t addPlaylist(const std::string &name, size_t tracks, size_t album = 3) {
    auto &all = state().playlists;
    fake_host::Playlist list;
    list.guid = GUID{(uint32_t)all.size() + 1, 7, 7, {1, 2, 3, 4, 5, 6, 7, 8}};
    list.name = name;
    for (size_t i = 0; i < tracks; i++) {
        const std::string n = std::to_string(i), group = name + " " + std::to_string(i / album), path = "/music/" + name + "/" + n;
        fake_host::Track track{path, 0, 60, {}};
        for (const char *pattern : {"%title%"}) track.texts[pattern] = name + " track " + n;
        track.texts["%artist%"] = track.texts["[%artist%]"] = name;
        track.texts[""] = "";
        track.texts[LocalGroups::kScript] = name + "\x1f" + group + "\x1f" + name + "\x1f" "2001";
        const auto settings = simplaylist::loadSettings();
        track.texts[settings.headerPattern] = group;
        track.texts[settings.subgroupPattern] = "";
        list.items.push_back(std::make_shared<metadb_handle>(track));
    }
    list.selected.assign(tracks, false);
    all.push_back(std::move(list));
    if (state().active == SIZE_MAX) state().active = 0;
    return all.size() - 1;
}

}  // namespace panel_fixture

namespace panel_fixture {
inline bool g_minimised = false, g_keyWindow = false;   // of every window
inline NSPoint g_mouse = NSMakePoint(-1000, -1000);     // in every window
}
// Never ordered in, and says it is shown.
@interface QuietWindow : NSWindow
@end
@implementation QuietWindow
- (BOOL)isVisible { return !panel_fixture::g_minimised; }
- (BOOL)isMiniaturized { return panel_fixture::g_minimised; }
- (BOOL)isKeyWindow { return panel_fixture::g_keyWindow; }
- (NSPoint)mouseLocationOutsideOfEventStream { return panel_fixture::g_mouse; }
- (BOOL)canBecomeKeyWindow { return YES; }
@end
// The component's objects call this one: a beep is counted, and none sounds.
extern "C" void NSBeep(void) { panel_fixture::g_beeps++; }

namespace panel_fixture {

struct Panel {
    SimPlaylistPanelController *controller = nil;
    NSWindow *window = nil;
    std::shared_ptr<jl::simplaylist::PanelInput> input;
    int landed = 0;

    explicit Panel(NSDictionary *words = nil, NSSize size = NSMakeSize(600, 400))
        : controller([[SimPlaylistPanelController alloc] initWithParameters:words]), input(controller.input) {
        [controller window].around.landed = [this] { landed++; };
        window = [[QuietWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                                styleMask:NSWindowStyleMaskBorderless
                                                  backing:NSBackingStoreBuffered
                                                    defer:YES];
        window.releasedWhenClosed = NO;
        NSView *root = controller.view;
        root.frame = NSMakeRect(0, 0, size.width, size.height);
        [window.contentView addSubview:root];
        settled();
    }
    ~Panel() { [controller.view removeFromSuperview]; }
    Panel(const Panel &) = delete;

    // Its groups are there, and nothing is on its way.
    void settled() const {
        CHECK(waitFor([&] { return simplaylist::openPanels().forBuilder().idle; }), "the panel comes to rest");
        settle(0.02);
    }
    simplaylist::PanelWindow &on() const { return [controller window]; }
    jl::simplaylist::PanelAccess at() const { return jl::simplaylist::PanelAccess(*input); }
    SimPlaylistPanelList *view() const { return on().list(); }
    SimPlaylistPanelPart *part(jl::simplaylist::PanelPart part) const { return on().part(part); }
    SimPlaylistPanelPart *header() const { return part(jl::simplaylist::PanelPart::Header); }
    NSScrollView *scroll() const { return on().scroll(); }
    NSClipView *clip() const { return scroll().contentView; }
    double top() const { return NSMinY(clip().bounds); }
    void scrollTo(double y) const {
        [clip() scrollToPoint:NSMakePoint(0, y)];
        [scroll() reflectScrolledClipView:clip()];
    }
    void resize(NSSize size) const { on().root().frame = NSMakeRect(0, 0, size.width, size.height); }
    jl::simplaylist::RowPaintPlan plan() const {
        const jl::Rect seen = jl::rect(clip().bounds);
        return input->listPlan(seen, seen);
    }
    // Where a track's row is, in the window's points: none out of view.
    std::optional<NSPoint> track(int64_t index, double x = 300) const {
        for (const jl::simplaylist::PaintRow &row : plan().rows) {
            if (row.index != index || row.heading) continue;
            return [view() convertPoint:NSMakePoint(x, row.content.y + row.content.h / 2) toView:nil];
        }
        return std::nullopt;
    }
    NSEvent *mouse(NSEventType type, NSPoint at, NSEventModifierFlags flags = 0, int clicks = 1) const {
        static NSInteger number = 0;
        return [NSEvent mouseEventWithType:type location:at modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime
                              windowNumber:window.windowNumber context:nil eventNumber:++number clickCount:clicks pressure:1];
    }
    void click(NSView *view, NSPoint at, NSEventModifierFlags flags = 0, int clicks = 1) const {
        [view mouseDown:mouse(NSEventTypeLeftMouseDown, at, flags, clicks)];
        [view mouseUp:mouse(NSEventTypeLeftMouseUp, at, flags, clicks)];
        settle(0.02);
    }
    NSEvent *key(NSString *text, NSEventModifierFlags flags = 0) const {
        return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0
                            windowNumber:window.windowNumber context:nil characters:text charactersIgnoringModifiers:text
                               isARepeat:NO keyCode:0];
    }
    // The menu that a right click on the first of these brings, with all of them selected if there are more. Choices are
    // taken while it is open: whileOpen.
    NSMenu *trackMenu(NSRange tracks, const std::function<void(NSMenu *)> &whileOpen = nullptr) const {
        if (tracks.length > 1) {
            jl::IndexSet chosen;
            chosen.add({(int64_t)tracks.location, (int64_t)NSMaxRange(tracks)});
            at().setSelection(chosen);
        }
        g_menu = nil;
        const auto kept = std::exchange(g_onMenu, whileOpen);
        if (const std::optional<NSPoint> at = track((int64_t)tracks.location)) [view() rightMouseDown:mouse(NSEventTypeRightMouseDown, *at)];
        g_onMenu = kept;
        return g_menu;
    }
    // One draw of what's in view into a bitmap.
    void draw() const {
        NSBitmapImageRep *rep = [view() bitmapImageRepForCachingDisplayInRect:view().visibleRect];
        if (rep) [view() cacheDisplayInRect:view().visibleRect toBitmapImageRep:rep];
    }
};

// The playlist on top changes, as the host tells it.
inline void activate(size_t playlist) {
    state().active = playlist;
    fake_host::tell<playlist_callback_single>(playlist_callback_single::flag_on_playlist_switch,
                                              [](playlist_callback_single &c) { c.on_playlist_switch(); });
}
inline std::string chosen(size_t playlist) {
    std::string out;
    for (const bool on : state().playlists[playlist].selected) out += on ? '1' : '0';
    return out;
}

}  // namespace panel_fixture
