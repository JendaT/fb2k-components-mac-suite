//
//  BrowsingServicesTests.mm
//  foo_simplaylist_mac
//
//  The play router and the reader of the playlists' kinds as SimPlaylist runs them, against a foobar2000 of the test's own
//  (Tests/FakeSdkHost): what they do with Browsing off, what each verb leaves in the Browser and in Now Playing, what a band
//  says of them and when it has to look at every track for that, who is told of a change, and how often, and what Back in the
//  Browser (S52) brings back.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Integration/PlayRouterService.mm src/Integration/PlaylistKindsService.mm src/Integration/HostServices.mm src/Integration/SdkPlaylistHost.mm src/Core/SimPlaylistNotifications.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/BrowserPlaylist.cpp ../../core/simplaylist/fb2k/BrowsingVerbs.cpp ../../core/simplaylist/fb2k/ProfileLayouts.cpp ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkKindsHost.cpp ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_FRAMEWORKS: AppKit

#include "../src/Integration/PlayRouterService.h"
#include "../src/Integration/PlaylistKindsService.h"

#import "../src/Core/SimPlaylistNotifications.h"
#include "../src/Core/ConfigHelper.h"
#include "../src/Core/ShutdownGate.h"
#include "../src/Integration/LayoutCache.h"
#import "../src/Integration/PlaylistCallbacks.h"
#include "Services.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/SearchSession.h"
#include "simplaylist/SourceRelations.h"
#import "TestHarness.h"

#include <chrono>

using namespace simplaylist;

namespace {

using Lines = std::vector<std::string>;
Lines g_log;  // main
void note(const std::string &line) { g_log.push_back(line); }
std::map<std::string, int> g_calls;
std::vector<std::vector<metadb_handle_ptr>> g_seen;  // the playlists' tracks, as the item events last told them

int calls(const std::string &what) { return g_calls[what]; }
size_t indexNamed(const std::string &name) {
    const auto &all = fake_host::state().playlists;
    for (size_t i = 0; i < all.size(); i++) {
        if (all[i].name == name) return i;
    }
    return SIZE_MAX;
}
std::string tracksIn(size_t playlist) {
    if (playlist >= fake_host::state().playlists.size()) return "no playlist";
    std::string out;
    for (const metadb_handle_ptr &item : fake_host::state().playlists[playlist].items) out += (out.empty() ? "" : " ") + item->track.path;
    return out;
}

// What the callbacks do for every playlist whose tracks changed (PlaylistCallbacks.mm).
void tellItemEvents() {
    const auto &all = fake_host::state().playlists;
    g_seen.resize(all.size());
    for (size_t i = 0; i < all.size(); i++) {
        if (g_seen[i] == all[i].items) continue;
        g_seen[i] = all[i].items;
        profileLayouts().markItems(i);
        noteBrowserContent();
    }
}

void expect(const Lines &want, const char *what, const char *file, int line) {
    const Lines got = std::exchange(g_log, {});
    g_checks++;
    if (got == want) return;
    FAIL_AT(file, line, "%s", what);
    for (const std::string &one : got) printf("    got  %s\n", one.c_str());
    for (const std::string &one : want) printf("    want %s\n", one.c_str());
}
#define EXPECT(what, ...) expect(Lines __VA_ARGS__, what, __FILE__, __LINE__)
void expectHost(const Lines &want, const char *what, const char *file, int line) {
    g_log = std::exchange(fake_host::state().log, {});
    expect(want, what, file, line);
}
#define EXPECT_HOST(what, ...) expectHost(Lines __VA_ARGS__, what, __FILE__, __LINE__)

}  // namespace

void fake_host::called(const char *what) {
    g_calls[what]++;
    // An origin is written after the tracks it is for, and the host has told of those by then.
    if (std::strcmp(what, "playlist_set_property") == 0) tellItemEvents();
}
void fake_host::console(const std::string &line) { note("console: " + line); }
JL_BEGIN
namespace fb2kx {
std::shared_ptr<Log> makeConsoleLog(const char *) { return nullptr; }
std::shared_ptr<SettingsStore> makeSettingsStore() { return nullptr; }
void setForeignCatch(ForeignCatch) {}
bool guarded(const char *, const std::function<void()> &f) noexcept { return f(), true; }
}  // namespace fb2kx
JL_END

SimPlaylistCallbackManager &SimPlaylistCallbackManager::instance() {
    static auto *manager = new SimPlaylistCallbackManager();
    return *manager;
}
bool SimPlaylistCallbackManager::changesPending() const { return false; }

namespace simplaylist {
ProfileLayouts &profileLayouts() {
    static auto *layouts = new ProfileLayouts({hostQuitGate(), jl::makeFiles(), jl::makeExecutor(), jl::makeClock(),
                                               [](const PlaylistRef &) {}, [] {}});
    return *layouts;
}
}  // namespace simplaylist

namespace {

const std::string kMode = "jl.browsing.enabled";
const std::string kTidal(SearchSession::kKnownSources[0]);

void hop() {
    __block bool done = false;
    dispatch_async(dispatch_get_main_queue(), ^{ done = true; });
    const auto end = std::chrono::steady_clock::now() + std::chrono::seconds(20);
    while (!done && std::chrono::steady_clock::now() < end) {
        @autoreleasepool {
            [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        }
    }
}
void settle() {
    for (int i = 0; i < 4; i++) hop();
}

size_t addPlaylist(const std::string &name, size_t tracks) {
    auto &all = fake_host::state().playlists;
    fake_host::Playlist list;
    list.guid = GUID{(uint32_t)all.size() + 1, 7, 7, {1, 2, 3, 4, 5, 6, 7, 8}};
    list.name = name;
    for (size_t i = 0; i < tracks; i++) {
        list.items.push_back(std::make_shared<metadb_handle>(fake_host::Track{name + std::to_string(i), 0, 1, {}}));
    }
    list.selected.assign(tracks, false);
    all.push_back(std::move(list));
    return all.size() - 1;
}
PlaylistRef refAt(size_t playlist) { return PlaylistRef::fromGuid(fake_host::state().playlists.at(playlist).guid); }
metadb_handle_list tracksOf(size_t playlist) {
    metadb_handle_list tracks;
    for (const auto &item : fake_host::state().playlists.at(playlist).items) tracks.add_item(item);
    return tracks;
}

void testBrowsingOff(size_t a) {
    g_context = "Browsing off";
    CHECK(!browsingOn() && !routerApplied(), "before the start");
    const PlaylistRef shown = refAt(a);
    CHECK(resolvePanelKindPin(KindRoleBind::None, shown, std::nullopt) == KindPin(), "a panel before the start hop");
    startPlayRouter();
    startPlaylistKinds();
    startPlaylistKinds();
    CHECK(!routerApplied() && fake_host::Notify::all.empty(), "nothing inside the start");
    EXPECT("nor said", {});
    settle();
    CHECK(routerApplied() && !browsingOn(), "applied, off");
    CHECK_EQ(fake_host::Notify::all.size(), 2, "a notify each");
    EXPECT("each once", {"browsing changed", "console: [SimPlaylist] jl.playlist.kinds (kinds 1)"});

    g_calls.clear();
    CHECK(roleOfIndex(a) == jl_router::Role::None && !originOfIndex(a) && playlistRoleOfIndex(a) == PlaylistRole::None, "no roles");
    CHECK(!playFromBrowserAt(a, 0) && !queueTracksAt(a, {0}) && !showTracksAt(a, {0}), "no verb");
    std::optional<ShowHold> hold;
    CHECK(!showFound(tracksOf(a), {}, nullptr, ShowBy::Asked, hold) && !hold && !playFound(tracksOf(a), 0, {}, false) && !queueFound(tracksOf(a)),
          "nor a result's");
    ShowHold held;
    CHECK(!browserHoldsShow(held) && heldOriginLabel(a).empty() && !browserEchoAt(a), "nothing held");
    CHECK(!findRole(PanelRole::Browser) && !ensureRole(PanelRole::Browser, RoleEnsure::UserAsked) &&
              !roleOwnerRecorded(PanelRole::Browser) && !saveRolePlaylistAt(a, "x"), "no role playlist");
    noteBrowserContent();
    CHECK(browserKind() == PlaylistKind::Search, "the Browser's kind");
    CHECK(g_calls.empty(), "and the host isn't asked");
    CHECK(!browserContent().generation && browserContent().setMark == 0, "no content");
    settle();
    EXPECT("nobody is told", {});
}

void testTurnOn() {
    g_context = "turned on";
    CHECK(storeBrowsingMode(1), "stored");
    CHECK_EQ(fake_host::state().numbers[kMode], 1, "under the suite's key");
    CHECK(!browsingOn(), "applied a hop later");
    settle();
    CHECK(browsingOn(), "on");
    EXPECT("told once", {"browsing changed"});
    fake_host::notify(kMode);
    settle();
    EXPECT("and for another component's write", {"browsing changed"});
    CHECK(!findRole(PanelRole::Browser) && !roleOwnerRecorded(PanelRole::Browser), "no Browser yet");
    const std::optional<size_t> browser = ensureRole(PanelRole::Browser, RoleEnsure::PanelOpen);
    CHECK(browser == indexNamed("Browser") && findRole(PanelRole::Browser) == browser, "a panel's open makes it");
    CHECK(roleOwnerRecorded(PanelRole::Browser), "and it's recorded");
    CHECK(playlistRoleOfIndex(*browser) == PlaylistRole::Browser && roleOfIndex(*browser) == jl_router::Role::Browser, "its role");
    CHECK(!browserContent().generation, "no Show in it");
    fake_host::state().playlists[*browser].name = "";
    EXPECT_HOST("made at the end", {"create Browser"});
    fake_host::state().playlists[*browser].name = "Browser";
    // Gone: a panel's open doesn't make it again, the user does.
    const fake_host::Playlist kept = fake_host::state().playlists[*browser];
    fake_host::state().playlists.pop_back();
    CHECK(!ensureRole(PanelRole::Browser, RoleEnsure::PanelOpen), "not after it was removed");
    fake_host::state().playlists.push_back(kept);
    settle();
    g_log.clear();
}

void testShow(size_t a) {
    g_context = "show";
    const size_t browser = *findRole(PanelRole::Browser);
    CHECK(!showTracksAt(browser, {0}), "not the Browser into itself");
    CHECK(!showTracksAt(99, {0}) && !showTracksAt(a, {}) && !showTracksAt(a, {77}), "nothing to show");
    EXPECT_HOST("nothing written", {});
    CHECK(showTracksAt(a, {2, 0, 77}), "places in the order given");
    EXPECT_HOST("after one undo point", {"undo point", "clear 2", "insert 2 at 0"});
    CHECK(tracksIn(browser) == "A2 A0", "the tracks");
    const std::optional<jl_router::Origin> origin = originOfIndex(browser);
    CHECK(origin && origin->source == "foo_jl_simplaylist" && origin->kind == "playlist" && origin->label == "A" && origin->entity.empty(),
          "where they are from");

    g_context = "the band's label";
    // With no store of layouts no edit is followed, so nothing is known.
    g_calls.clear();
    CHECK(heldOriginLabel(browser) == "A" && calls("playlist_get_all_items") == 1, "looked at");
    profileLayouts().store();
    CHECK(showTracksAt(a, {1, 2}), "shown again");
    g_calls.clear();
    CHECK(heldOriginLabel(browser) == "A" && calls("playlist_get_all_items") == 0, "the router has just written it");
    profileLayouts().markDirty(browser);
    CHECK(heldOriginLabel(browser) == "A" && calls("playlist_get_all_items") == 1, "after an edit it is looked at");
    CHECK(heldOriginLabel(browser) == "A" && calls("playlist_get_all_items") == 1, "once");
    auto &items = fake_host::state().playlists[browser].items;
    std::swap(items[0], items[1]);
    tellItemEvents();
    CHECK(heldOriginLabel(browser).empty(), "another order isn't the list");
    std::swap(items[0], items[1]);
    tellItemEvents();
    CHECK(heldOriginLabel(browser) == "A", "undone, it is");
    CHECK(heldOriginLabel(a).empty(), "a playlist with no origin");

    g_context = "an origin with no list";
    CHECK(showTracksAt(a, {1, 2}), "shown again");
    auto &kept = fake_host::state().playlists[browser].properties[pfc::print_guid(kRouterOriginProperty).c_str()];
    const std::string written = kept;
    jl_router::Origin bare = *originOfIndex(browser);
    bare.hasList = false;
    kept = jl_router::encodeOrigin(bare).value();
    CHECK(heldOriginLabel(browser).empty(), "says nothing of what is held");
    browsingVerbs().originWritten(browser);
    kept = written;
    g_calls.clear();
    CHECK(heldOriginLabel(browser) == "A" && calls("playlist_get_all_items") == 1, "and forgets what was known, so the next is looked at");
    settle();
    g_log.clear();
    fake_host::state().log.clear();
}

void testFound(size_t a, size_t b) {
    g_context = "a search's Show";
    const size_t browser = *findRole(PanelRole::Browser);
    const FoundShow words{"some words", "some words", "{G}", "", ""};
    std::optional<ShowHold> hold;
    CHECK(!showFound(metadb_handle_list(), words, nullptr, ShowBy::Asked, hold) && !hold, "no tracks");
    CHECK(showFound(tracksOf(a), words, nullptr, ShowBy::Asked, hold) && hold, "shown");
    const std::optional<jl_router::Origin> origin = originOfIndex(browser);
    CHECK(origin && origin->kind == "search" && origin->label == "some words" && origin->query == "some words" && origin->entity == "{G}",
          "its origin");
    CHECK(hold->count == 4 && hold->setHash == trackSetOf(tracksOf(a)).hash && hold->generation == origin->gen, "what it holds");
    g_calls.clear();
    CHECK(browserHoldsShow(*hold) && calls("playlist_get_all_items") == 0, "held");
    auto &items = fake_host::state().playlists[browser].items;
    std::swap(items[0], items[3]);
    tellItemEvents();
    CHECK(browserHoldsShow(*hold) && calls("playlist_get_all_items") == 1, "in any order");
    const BrowserContent before = browserContent();
    items.pop_back();
    tellItemEvents();
    CHECK(!browserHoldsShow(*hold), "not with one gone");
    CHECK(!(browserContent() == before), "which its content says");
    TrackSet given{7, 9};
    CHECK(showFound(tracksOf(a), words, &given, ShowBy::Asked, hold) && hold->setHash == 9u, "a set hashed elsewhere is taken as it is");
    CHECK(showFound(tracksOf(a), {"x", "", "{G}", "album", "x|y"}, nullptr, ShowBy::Asked, hold) && originOfIndex(browser)->entity == "{G}/album/x|y",
          "a container's");

    g_context = "a set too big for main";
    auto many = [](size_t count) {
        metadb_handle_list tracks;
        const auto track = std::make_shared<metadb_handle>(fake_host::Track{"same", 0, 1, {}});
        for (size_t i = 0; i < count; i++) tracks.add_item(track);
        return tracks;
    };
    CHECK(showFound(many(10000), words, nullptr, ShowBy::Asked, hold) && hold->setHash == trackSetOf(many(10000)).hash, "as many as are hashed there");
    CHECK(showFound(many(10001), words, nullptr, ShowBy::Asked, hold) && hold && !hold->setHash, "one more isn't");
    CHECK(browserHoldsShow(*hold), "held all the same");
    tellItemEvents();
    profileLayouts().markItems(browser);
    CHECK(!browserHoldsShow(*hold), "until the next change of the set");
    CHECK(showFound(tracksOf(a), {"x", "", "{G}", "album", "x|y"}, nullptr, ShowBy::Asked, hold), "an album again");

    g_context = "a radio";
    CHECK(!browserHoldsRadio(), "not an album");
    settle();
    g_log.clear();
    CHECK(showFound(tracksOf(b), {"Radio: b", "", kTidal, "radio", "tidal://track/1"}, nullptr, ShowBy::Asked, hold), "a radio shown");
    CHECK(browserHoldsRadio() && browserKind() == PlaylistKind::Radio, "held");
    settle();
    EXPECT("the strip hears it once", {"browser kind changed"});
    g_calls.clear();
    std::swap(items[0], items[1]);
    tellItemEvents();
    CHECK(!browserHoldsRadio(), "another order that came as other tracks");
    std::swap(items[0], items[1]);
    tellItemEvents();
    CHECK(browserHoldsRadio(), "back");
    std::swap(items[0], items[1]);
    g_seen[browser] = items;
    profileLayouts().markDirty(browser);
    CHECK(browserHoldsRadio() && heldOriginLabel(browser).empty(), "sorted, it is still the radio, though no more the list");
    settle();
    EXPECT("nothing else to hear", {});

    CHECK(showFound(tracksOf(b), {"Radio: b", "", kTidal, "radio", "tidal://track/1"}, nullptr, ShowBy::Asked, hold), "shown again");
    std::swap(items[0], items[1]);
    g_seen[browser] = items;
    profileLayouts().markDirty(browser);
    CHECK(browserHoldsRadio(), "sorted before anybody asked, it is known too");
    settle();
    EXPECT("still nothing to hear", {});

    CHECK(resolvePanelKindPin(KindRoleBind::Browser, std::nullopt, std::nullopt).kind == PlaylistKind::Radio, "a Browser panel");
    CHECK(resolvePanelKindPin(KindRoleBind::None, refAt(browser), std::nullopt).kind == PlaylistKind::Radio, "any panel on it");

    g_context = "save";
    CHECK(!saveRolePlaylistAt(browser, "") && !saveRolePlaylistAt(a, "x"), "no name, no role");
    fake_host::state().log.clear();
    const std::optional<size_t> saved = saveRolePlaylistAt(browser, "Kept");
    CHECK(saved && saved == indexNamed("Kept") && tracksIn(*saved) == tracksIn(browser), "its tracks in one of their own");
    CHECK(playlistRoleOfIndex(*saved) == PlaylistRole::None, "with no role");
    CHECK(fake_host::state().config["jl.playlist.kinds"].find(refAt(*saved).toString() + " radio:tidal") != std::string::npos, "marked as a radio");
    settle();
    EXPECT("the panels hear of the mark once", {"settings changed"});
    CHECK(resolvePanelKindPin(KindRoleBind::None, refAt(*saved), std::nullopt).kind == PlaylistKind::Radio, "its kind");
    CHECK(showFound(tracksOf(a), words, nullptr, ShowBy::Asked, hold), "a search again");
    settle();
    EXPECT("no radio now", {"browser kind changed"});
    const std::string marks = fake_host::state().config["jl.playlist.kinds"];
    CHECK((bool)saveRolePlaylistAt(browser, "Words") && fake_host::state().config["jl.playlist.kinds"] == marks, "another list has no mark");
    settle();
    EXPECT("nothing to hear", {});
    fake_host::state().log.clear();
}

void testPlay(size_t a) {
    g_context = "play";
    const size_t browser = *findRole(PanelRole::Browser);
    CHECK(!playFromBrowserAt(a, 0) && !playFromBrowserAt(browser, 99), "not elsewhere, nor past the end");
    CHECK(playFromBrowserAt(browser, 2), "a Play in the Browser");
    const size_t playing = indexNamed("Now Playing");
    CHECK(findRole(PanelRole::NowPlaying) == playing && playlistRoleOfIndex(playing) == PlaylistRole::NowPlaying, "makes Now Playing");
    const std::string number = std::to_string(playing);
    EXPECT_HOST("and plays there at once", {"create Now Playing", "undo point", "clear " + number, "insert 4 at 0", "focus 2", "play " + number + ":2"});
    CHECK(tracksIn(playing) == tracksIn(browser), "the Browser's tracks");
    CHECK(heldOriginLabel(playing) == "some words", "and where they are from");

    CHECK(!browserEchoAt(browser), "no echo while nothing plays");
    fake_host::state().playingPlaylist = playing;
    fake_host::state().playingItem = 2;
    CHECK(browserEchoAt(browser) == std::optional<size_t>(2) && !browserEchoAt(playing) && !browserEchoAt(a), "the echo, in the Browser alone");
    auto &items = fake_host::state().playlists[playing].items;
    std::swap(items[2], items[3]);
    CHECK(!browserEchoAt(browser), "not of another track");
    std::swap(items[2], items[3]);

    CHECK(!playFound(tracksOf(a), 4, {"w", "", "{G}", "", ""}, false), "past the end");
    CHECK(playFound(tracksOf(a), 1, {"w", "", "{G}", "", ""}, false), "a result's Play");
    EXPECT_HOST("with the others", {"undo point", "clear " + number, "insert 4 at 0", "focus 1", "play " + number + ":1"});
    CHECK(playFound(tracksOf(a), 1, {"w", "", "{G}", "", ""}, true) && tracksIn(playing) == "A1", "and alone");
    fake_host::state().log.clear();
    fake_host::state().playlists[playing].lock = playlist_lock::filter_add;
    CHECK(!playFound(tracksOf(a), 0, {}, false) && tracksIn(playing) == "A1", "another component's lock refuses");
    fake_host::state().playlists[playing].lock = 0;
    fake_host::state().log.clear();

    CHECK(queueTracksAt(a, {3, 77, 0}) && !queueTracksAt(99, {0}), "tracks to the queue");
    CHECK(queueFound(tracksOf(a)) && !queueFound(metadb_handle_list()), "a result's");
    EXPECT_HOST("in order", {"queue A3", "queue A0", "queue A0", "queue A1", "queue A2", "queue A3"});

    g_context = "the Browser's lock";
    settle();
    fake_host::notify(kMode);
    settle();
    auto &shown = fake_host::state().playlists[browser];
    CHECK(shown.installed.is_valid(), "on the Browser");
    fake_host::state().log.clear();
    CHECK(shown.installed->execute_default_action(3), "takes the host's own Play");
    EXPECT_HOST("nothing inside it", {});
    settle();
    EXPECT_HOST("a hop later it is the fork", {"undo point", "clear " + number, "insert 4 at 0", "focus 3", "play " + number + ":3"});
    CHECK(!shown.installed->execute_default_action(99), "past the end it is the host's");
    settle();
    g_log.clear();
}

void testKinds(size_t a, size_t b) {
    g_context = "kinds";
    const std::string key = "jl.playlist.kinds";
    auto &config = fake_host::state().config;
    auto keyReads = [] { return calls("getConfigString"); };
    config[key] += refAt(a).toString() + " linked:traktor\n";
    g_calls.clear();
    fake_host::notify(key);
    fake_host::notify(key);
    CHECK_EQ(keyReads(), 0, "not inside the notify");
    settle();
    CHECK_EQ(keyReads(), 1, "once for both");
    EXPECT("the panels are told", {"settings changed"});
    simplaylist_config::setConfigInt(simplaylist_config::kLinkedDisplayStyle, 2);
    const KindPin linked = resolvePanelKindPin(KindRoleBind::None, refAt(a), std::nullopt);
    CHECK(linked.kind == PlaylistKind::Linked && linked.style == kDisplayStyleGrid && linked.from == StylePinFrom::Kind, "a linked playlist");
    g_calls.clear();
    CHECK(resolvePanelKindPin(KindRoleBind::None, refAt(a), kDisplayStyleList).from == StylePinFrom::Layout, "the layout's style first");
    CHECK(resolvePanelKindPin(KindRoleBind::None, refAt(b), std::nullopt) == KindPin(), "one with no mark");
    CHECK(resolvePanelKindPin(KindRoleBind::NowPlaying, refAt(a), std::nullopt) == KindPin() && calls("getConfigInt") == 0, "and Now Playing: no style is read");
    CHECK(resolvePanelKindPin(KindRoleBind::None, refAt(*findRole(PanelRole::Browser)), std::nullopt).kind == PlaylistKind::Search, "the Browser");
    CHECK(resolvePanelKindPin(KindRoleBind::None, std::nullopt, std::nullopt) == KindPin(), "no playlist");

    config[key] += "# a comment\n";
    g_calls.clear();
    refreshPlaylistKinds();
    refreshPlaylistKinds();
    CHECK_EQ(keyReads(), 1, "at once, once a turn");
    settle();
    EXPECT("the same playlists: nobody is told", {});
    config[key] = refAt(b).toString() + " linked:traktor\n";
    refreshPlaylistKinds();
    CHECK(resolvePanelKindPin(KindRoleBind::None, refAt(b), std::nullopt).kind == PlaylistKind::Linked, "known at once");
    EXPECT("told not inside the read", {});
    settle();
    EXPECT("but a hop later", {"settings changed"});
}

void testBack(size_t a, size_t b) {
    g_context = "back";
    const size_t browser = *findRole(PanelRole::Browser);
    auto &list = fake_host::state().playlists[browser];
    std::optional<ShowHold> hold;
    CHECK(canBrowserBack() && browserHold(), "the Shows so far");
    CHECK(storeBrowsingMode(0), "off");
    settle();
    CHECK(!canBrowserBack() && !browserBack() && !browserHold(), "forgets them");
    CHECK(storeBrowsingMode(1), "on");
    settle();
    CHECK(browsingOn() && !canBrowserBack() && !browserHold(), "and they stay forgotten");
    fake_host::state().log.clear();
    g_log.clear();
    CHECK(!browserBack(), "nothing to go back to");
    EXPECT_HOST("nothing written", {});

    const std::string left = tracksIn(browser);
    const FoundShow words{"words", "words", "{G}", "", ""};
    CHECK(showFound(tracksOf(b), words, nullptr, ShowBy::Asked, hold), "a search");
    CHECK(canBrowserBack() && browserHold() && browserHold()->generation == hold->generation, "keeps what was there");
    CHECK(showFound(tracksOf(b), words, nullptr, ShowBy::Asked, hold), "the same again");
    const uint64_t words1 = originOfIndex(browser)->gen;
    list.focus = 1;
    fake_host::state().log.clear();
    CHECK(showTracksAt(a, {1, 2}) && tracksIn(browser) == "A1 A2", "a drill");
    CHECK(browserHold() && browserHold()->generation == originOfIndex(browser)->gen, "has its hold too");
    fake_host::state().log.clear();
    settle();
    g_log.clear();
    g_calls.clear();
    CHECK(browserBack(), "back to the search");
    EXPECT("said after the write", {"went back"});
    EXPECT_HOST("one undo point, and its focused track", {"undo point", "clear 2", "insert 3 at 0", "select 010", "focus 1"});
    CHECK(tracksIn(browser) == "B0 B1 B2" && heldOriginLabel(browser) == "words", "its tracks and label");
    CHECK(originOfIndex(browser)->gen == words1 && browserHold()->generation == words1 && browserHoldsShow(*hold), "under its own generation");
    CHECK(browserBack() && tracksIn(browser) == left, "and to what was there before both: the Show made twice is one entry");
    CHECK(!canBrowserBack() && !browserBack(), "no further");

    g_context = "back: as it was left";
    CHECK(showFound(tracksOf(a), words, nullptr, ShowBy::Asked, hold), "a list");
    std::swap(list.items[0], list.items[3]);
    tellItemEvents();
    CHECK(showTracksAt(b, {0}), "left sorted");
    CHECK(browserBack() && tracksIn(browser) == "A3 A1 A2 A0" && heldOriginLabel(browser) == "words" && browserHold(), "comes back so, intact");
    list.items.pop_back();
    tellItemEvents();
    CHECK(showTracksAt(b, {0}), "left with a track removed");
    CHECK(browserBack() && tracksIn(browser) == "A3 A1 A2" && heldOriginLabel(browser).empty() && !browserHold(), "comes back edited, with no label");

    g_context = "back: typed";
    CHECK(showFound(tracksOf(b), words, nullptr, ShowBy::Typing, hold) && showFound(tracksOf(a), words, nullptr, ShowBy::Typing, hold),
          "typed, and typed on at once");
    CHECK(browserBack() && tracksIn(browser) == "A3 A1 A2", "the fill between is passed over");

    g_context = "back: refused";
    CHECK(showTracksAt(a, {1}), "a drill");
    settle();
    fake_host::state().log.clear();
    g_log.clear();
    const uint64_t before = browserHold()->generation;
    const auto lock = std::exchange(list.installed, {});
    list.lock = playlist_lock::filter_remove;
    CHECK(!browserBack() && canBrowserBack() && browserHold()->generation == before, "by another's lock: the entry stays");
    CHECK(!showTracksAt(b, {0}) && browserHold()->generation == before, "nor does a Show");
    EXPECT_HOST("nothing written", {});
    EXPECT("nor said", {});
    list.lock = 0;
    list.installed = lock;
    CHECK(browserBack() && tracksIn(browser) == "A3 A1 A2", "the same entry later");
    CHECK(showTracksAt(a, {1}) && showTracksAt(b, {0}), "two to go back to at the stop");
    settle();
    g_log.clear();
}

void testStop(size_t a) {
    g_context = "stop";
    const long held = fake_host::state().playlists[a].items[1].use_count() - 2;  // A1 is in both screens kept
    const size_t browser = *findRole(PanelRole::Browser);
    CHECK(canBrowserBack() && browserHold(), "a screen to go back to");
    fake_host::state().log.clear();
    fake_host::notify(kMode);
    fake_host::notify("jl.playlist.kinds");
    refreshPlaylistKinds();
    noteBrowserContent();
    fake_host::state().config["jl.playlist.kinds"] = "";
    stopPlayRouter();
    stopPlaylistKinds();
    EXPECT_HOST("the lock comes off", {"unlock " + std::to_string(browser)});
    CHECK(fake_host::Notify::all.empty() && fake_host::callbacks<playlist_callback>.empty(), "nothing is registered");
    CHECK(!browsingOn() && routerApplied() && playlistRoleOfIndex(browser) == PlaylistRole::None && !showTracksAt(a, {0}), "no verb");
    CHECK(!canBrowserBack() && !browserBack() && !browserHold(), "and the history is gone");
    CHECK_EQ(fake_host::state().playlists[a].items[1].use_count(), held, "with its tracks");
    markSavedRadio(refAt(a), "radio:tidal");
    playlistKindsChanged();
    refreshPlaylistKinds();
    CHECK(fake_host::state().config["jl.playlist.kinds"].empty(), "nothing written");
    settle();
    EXPECT("nobody is told", {});
}

}  // namespace

int main() {
    @autoreleasepool {
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        for (auto [name, said] : std::initializer_list<std::pair<NSNotificationName, const char *>>{
                 {SimPlaylistBrowsingChangedNotification, "browsing changed"},
                 {SimPlaylistSettingsChangedNotification, "settings changed"},
                 {SimPlaylistBrowserKindChangedNotification, "browser kind changed"},
                 {SimPlaylistBrowserWentBackNotification, "went back"}}) {
            const char *line = said;
            [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *) { note(line); }];
        }
        fake_host::state().profile = "file:///nowhere";
        const size_t a = addPlaylist("A", 4), b = addPlaylist("B", 3);
        fake_host::state().active = a;
        testBrowsingOff(a);
        testTurnOn();
        testShow(a);
        testFound(a, b);
        testPlay(a);
        testKinds(a, b);
        testBack(a, b);
        testStop(a);
    }
    TEST_MAIN_END();
}
