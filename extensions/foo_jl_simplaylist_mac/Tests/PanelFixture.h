//
//  PanelFixture.h
//  foo_simplaylist_mac
//
//  A whole panel for a suite: the real controller with its view, header, commands, menus, callbacks, router and stores,
//  against Tests/FakeSdkHost. What surrounds a panel stands in here and writes down what it was asked: the art cache, the
//  decorators, the status host, the search, the welcome sheet and the preferences pages. No window is ever on the screen,
//  and a menu that would pop up is kept instead. Include it once.
//

#pragma once

#import "../src/Core/AlbumArtCache.h"
#import "../src/Core/ArtPlatform.h"
#import "../src/Core/ConfigHelper.h"
#import "../src/Core/SimPlaylistNotifications.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/BackgroundLayoutBuilder.h"
#import "../src/Integration/DecorationCoordinator.h"
#import "../src/Integration/PlaylistCallbacks.h"
#include "../src/Integration/PlaylistPolicies.h"
#include "../src/Integration/PlayRouterService.h"
#include "../src/Integration/SearchPageShortcut.h"
#include "../src/Integration/SimPlaylistSettingsLoader.h"
#include "../src/Integration/SourceHost.h"
#import "../src/Integration/StatusHost.h"
#import "../src/Integration/WelcomeCoordinator.h"
#import "../src/UI/SimPlaylistBehaviorPreferences.h"
#import "../src/UI/SimPlaylistColumnsController.h"
#import "../src/UI/SimPlaylistController.h"
#import "../src/UI/SimPlaylistController+Private.h"
#import "../src/UI/SimPlaylistHeaderBar.h"
#import "../src/UI/SimPlaylistPreferences.h"
#import "../src/UI/SimPlaylistView.h"

#import "HostFakes.h"
#include "simplaylist/LocalGroups.h"
#include "simplaylist/PanelCovers.h"
#include "simplaylist/fb2k/ArtHostTracks.h"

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
struct Redraw {
    bool whole = false;
    NSRect area = NSZeroRect;
};
inline std::vector<Redraw> g_redraws;              // what the list was asked to draw anew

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
    art::ArtPicturePtr cached(const std::string &key) override { return in(g_art.images, key); }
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

// --- The decorators ---

namespace panel_fixture {
inline bool g_decorators = false;
inline RowDecorators *g_rowDecorators = nullptr;     // what the track menu asks; a suite makes its own
inline void (^g_decorationsChanged)(void) = nil;
struct Asks final : DecorationAsks {
    void prepareTracks(const std::vector<IndexRange> &places, size_t playlist) override {
        std::string line = "decorate tracks";
        for (const IndexRange &run : places) {
            for (size_t i = run.begin; i < run.end; i++) line += " " + std::to_string(i);
        }
        note(line + " of " + std::to_string(playlist));
    }
    void prepareGroup(int64_t group, const std::string &header, IndexRange places, size_t playlist) override {
        note("decorate group " + std::to_string(group) + " " + header + " " + std::to_string(places.begin) + "+" +
             std::to_string(places.end - places.begin));
    }
    void mappingChanged() override { note("decorations: rows moved"); }
    void groupsChanged() override { note("decorations: groups changed"); }
};
}  // namespace panel_fixture

@implementation DecorationCoordinator
+ (instancetype)coordinatorWithInvalidationHandler:(void (^)(void))handler {
    if (!panel_fixture::g_decorators) return nil;
    panel_fixture::g_decorationsChanged = [handler copy];
    return [[self alloc] init];
}
- (simplaylist::RowDecorators *)decorators { return panel_fixture::g_rowDecorators; }
- (DecorationStore *)store {
    static DecorationStore *store = [[DecorationStore alloc] init];
    return store;
}
- (DecorationAsks &)asks {
    static panel_fixture::Asks asks;
    return asks;
}
- (void)handleMetadbChanged:(metadb_handle_list_cref)changed {
    panel_fixture::note("decorations: changed" + fake_host::pathsOf(changed));
}
- (void)shutdown { panel_fixture::note("decorations: shutdown"); }
@end

// --- What else surrounds a panel ---

namespace panel_fixture {
inline std::function<std::optional<jl::simplaylist::search::TrackSource>()> g_sourceOfTrack;
inline int g_backs = 0;
}

namespace panel_fixture { inline StatusFlow *g_status = nullptr; }   // a suite's own
StatusFlow *simplaylist::statusFlow() { return panel_fixture::g_status; }
bool simplaylistStatusWantsFirstDraw() { return false; }
void simplaylistStatusPanelDrew(SimPlaylistController *) {}
void simplaylistStatusQueuePanelsChanged() {}
void simplaylistStatusPanelsChanged() {}
void simplaylistStopStatusForQuit() { panel_fixture::note("status: stop"); }
void simplaylistStatusPillWillOpen(SimPlaylistController *) {}
void simplaylistStatusPillDidClose(SimPlaylistController *) {}
void simplaylistStatusPillPanelGone(SimPlaylistController *) {}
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
SearchHost *searchHost() { return nullptr; }
void stopSearchForQuit() { panel_fixture::note("search: stop"); }
std::optional<TrackSource> sourceOfTrack(const std::string &, uint32_t, const std::vector<SourceRelations::Relation> &) {
    return panel_fixture::g_sourceOfTrack ? panel_fixture::g_sourceOfTrack() : std::nullopt;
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
inline void redrawIn(SimPlaylistView *view, SEL command, NSRect area) {
    if (!g_redrawingWhole) g_redraws.push_back({(bool)NSContainsRect(area, view.bounds), area});
    struct objc_super up = {view, [NSView class]};
    ((void (*)(struct objc_super *, SEL, NSRect))objc_msgSendSuper)(&up, command, area);
}
inline void redrawWhole(SimPlaylistView *view, SEL command, BOOL on) {
    if (on) g_redraws.push_back({true, view.bounds});
    struct objc_super up = {view, [NSView class]};
    g_redrawingWhole = true;
    ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&up, command, on);
    g_redrawingWhole = false;
}
// Before the first panel.
inline void begin() {
    [NSApplication sharedApplication];
    class_addMethod([SimPlaylistView class], @selector(setNeedsDisplayInRect:), (IMP)redrawIn, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    class_addMethod([SimPlaylistView class], @selector(setNeedsDisplay:), (IMP)redrawWhole, "v@:B");
    method_setImplementation(class_getInstanceMethod([NSMenu class], @selector(popUpMenuPositioningItem:atLocation:inView:)), (IMP)keepMenu);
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
    SimPlaylistController *controller = nil;
    NSWindow *window = nil;

    explicit Panel(NSDictionary *words = nil, NSSize size = NSMakeSize(600, 400)) {
        controller = [[SimPlaylistController alloc] initWithParameters:words];
        window = [[QuietWindow alloc] initWithContentRect:NSMakeRect(0, 0, size.width, size.height)
                                             styleMask:NSWindowStyleMaskBorderless
                                               backing:NSBackingStoreBuffered
                                                 defer:YES];
        window.releasedWhenClosed = NO;
        NSView *view = controller.view;
        view.frame = NSMakeRect(0, 0, size.width, size.height);
        [window.contentView addSubview:view];
        settled();
    }
    // Its groups are there, and nothing is on its way.
    void settled() const {
        CHECK(waitFor([&] { return (bool)[controller isIdleForBackgroundBuild]; }), "the panel comes to rest");
    }
    ~Panel() { [controller.view removeFromSuperview]; }
    SimPlaylistView *view() const { return controller.playlistView; }
    template <class T>
    T *part(const char *ivar) const {
        return (T *)object_getIvar(controller, class_getInstanceVariable([SimPlaylistController class], ivar));
    }
    SimPlaylistHeaderBar *header() const { return part<SimPlaylistHeaderBar>("_headerBar"); }
    NSScrollView *scroll() const { return part<NSScrollView>("_scrollView"); }
    SimPlaylistColumnsController *columns() const { return part<SimPlaylistColumnsController>("_columnsController"); }
    // One draw of what's in view into a bitmap.
    void draw() const {
        NSBitmapImageRep *rep = [view() bitmapImageRepForCachingDisplayInRect:view().visibleRect];
        if (rep) [view() cacheDisplayInRect:view().visibleRect toBitmapImageRep:rep];
    }
};

}  // namespace panel_fixture
