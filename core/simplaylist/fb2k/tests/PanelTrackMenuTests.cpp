//
//  PanelTrackMenuTests.cpp
//  foo_simplaylist_mac
//
//  The track menu on foobar2000's SDK: its items, the decorators' among them, a reload and Focus Playing Now. The Mac's
//  Tests/SimPlaylistPanelTests.mm has the sorts, the prompt and the Go to items.
//

#include "FakePlaylists.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "simplaylist/SearchHost.h"
#include "simplaylist/fb2k/PanelTrackMenu.h"
#include "simplaylist/fb2k/SdkPlaylists.h"
#include "simplaylist/tests/FakePlaylistHost.h"

#include <algorithm>
#include <memory>

using namespace jl;
using namespace jl::simplaylist;

namespace {

using Lines = std::vector<std::string>;

struct Provider : jl_row_decorator_provider {
    inline static Lines ran;
    void decorate(metadb_handle_list_cref, pfc::list_t<jl_row_decoration> &) override {}
    bool decorate_group(const jl_group_key &, metadb_handle_list_cref, jl_group_decoration &) override { return false; }
    void context_actions(metadb_handle_list_cref, pfc::list_t<jl_context_action> &out) override {
        for (const uint32_t id : {5u, 6u}) {
            jl_context_action action;
            action.title = id == 5 ? "One" : "Two";
            action.action_id = id;
            action.enabled = id == 5;
            out.add_item(action);
        }
    }
    void execute_context_action(uint32_t id, metadb_handle_list_cref tracks) override {
        ran.push_back(std::to_string(id) + " on " + std::to_string(tracks.get_count()));
    }
    void register_invalidate_callback(jl_decoration_invalidate_callback *) override {}
    void unregister_invalidate_callback(jl_decoration_invalidate_callback *) override {}
};

struct Answers final : DecorationAnswers {
    size_t entryCount() const override { return 0; }
    bool hasEntry(uintptr_t) const override { return false; }
    std::optional<uintptr_t> handle(int64_t) const override { return std::nullopt; }
    void bind(int64_t, uintptr_t) override {}
    void set(uintptr_t, const RowDecorationData &) override {}
    bool isGroupResolved(int64_t) const override { return false; }
    void setGroup(int64_t, const std::optional<GroupDecorationData> &) override {}
    void clearBindings() override {}
    void clearGroups() override {}
    void invalidate(const uintptr_t *, size_t) override {}
    void invalidateAll() override {}
};

struct NoAnchors final : AnchorStore {
    std::optional<ScrollAnchor> load(const PlaylistRef &) override { return std::nullopt; }
    void save(const PlaylistRef &, const ScrollAnchor &) override {}
};
struct NoLayouts final : LayoutStore {
    std::optional<LayoutHit> lookup(const PlaylistRef &, const std::string &, size_t, uint64_t) override { return std::nullopt; }
    std::optional<double> staleAverageGroupSize(const PlaylistRef &) override { return std::nullopt; }
    void put(const PlaylistRef &, GroupLayoutPtr, uint64_t, uint64_t) override {}
    void saveIfNeeded(const PlaylistRef &) override {}
    uint64_t markSequence() override { return 0; }
    bool markedSince(const PlaylistRef &, uint64_t) override { return false; }
    uint64_t metadbEpoch() override { return 1; }
};
struct NoDetector final : LayoutDetector {
    GroupLayoutPtr detectWindowNow(const TrackListPtr &, const GroupSpec &, size_t, size_t, size_t) override { return nullptr; }
    GroupLayoutPtr detectSpanNow(const Job &) override { return nullptr; }
    void detectAsync(Job, Done, Failed) override {}
    void cancelAll() override {}
    void findTracksAsync(TrackListPtr, ChangedTracksPtr, Found, Failed) override {}
};
struct Viewport final : ViewportProbe {
    int centered = 0;
    std::optional<ScrollAnchor> capture() override { return std::nullopt; }
    void apply(const ScrollAnchor &) override {}
    void center(size_t) override { centered++; }
    double viewportHeight() override { return 300; }
    double screenHeight() override { return 900; }
    double rowHeight() override { return 22; }
    bool isDragSession() override { return false; }
    bool frameIsReal() override { return true; }
    bool isKnobHeld() override { return false; }
    std::optional<double> offsetOf(size_t) override { return std::nullopt; }
};
struct Rows final : LayoutSink, PanelHooks {
    void push(const GroupLayout &, size_t, bool) override {}
    void pushDurations(const GroupLayout &) override {}
    void reload() override {}
    void redraw() override {}
    size_t groupCount() override { return 0; }
    GroupSpec groupSpec() override { return {}; }
    void openWillBegin() override {}
    void openBegan(const std::optional<PlaylistRef> &) override {}
    void leftPlaylist() override {}
    void rowsMayHaveMoved() override {}
    void showing(const std::optional<PlaylistRef> &, bool) override {}
    void landed() override {}
    void restoreEnded() override {}
    void scheduleSecondRun(const PlaylistRef &) override {}
    void activeOpened(const std::optional<PlaylistRef> &) override {}
    void editFinished() override {}
    void flushNoted() override {}
    void watchKnobRelease() override {}
    void tracksChanged(const TrackList &, const std::vector<IndexRange> &, bool) override {}
};
struct Target final : PlaylistTarget {
    std::optional<PlaylistRef> ref;
    std::optional<PlaylistRef> resolve() override { return ref; }
};

struct Rig final : TrackMenuPort {
    ManualExecutor executor;
    ShutdownGate closing;
    QuitGateOf<ShutdownGate> gate{closing};
    Answers answers;
    std::unique_ptr<RowDecorators> offered;
    std::shared_ptr<simplaylist_test::FakePlaylistHost> lists = std::make_shared<simplaylist_test::FakePlaylistHost>();
    NoAnchors anchors;
    NoLayouts layouts;
    NoDetector detector;
    Viewport viewport;
    Rows rows;
    PlaylistViewportSession session{*lists, anchors, layouts, detector, viewport, rows, rows};
    Target target;
    std::unique_ptr<PanelCommands> commands;
    std::unique_ptr<PanelTrackMenu> menu;
    Lines log;

    // The host has the same two playlists by the same ids; the first is active and shown.
    Rig() {
        hostWithPlaylist(4);
        static const bool added = [] {
            host().services.emplace_back(jl_row_decorator_provider::class_guid, new service_impl_t<Provider>());
            return true;
        }();
        (void)added;
        FakePlaylists::lists.push_back(FakePlaylists::lists[0]);
        FakePlaylists::lists[1].guid.Data1 = 2;
        for (size_t i = 0; i < 2; i++) {
            const PlaylistRef ref = lists->createPlaylist("P", std::vector<simplaylist_test::FakeTrack>(4));
            FakePlaylists::lists[i].guid = ref.toGuid<GUID>();
            if (i == 0) lists->activate(ref);
        }
        FakePlaylists::changes = &log;
        FakePlaylists::playing = {SIZE_MAX, SIZE_MAX};
        FakeMetadbIo::reloads.clear();
        Provider::ran.clear();
        session.open();
        PanelCommands::Setup setup;
        setup.host = lists;
        setup.playlist = [this] { return session.current(); };
        setup.hop = [this](Task task) { executor.postMain(std::move(task)); };
        commands = std::make_unique<PanelCommands>(std::move(setup));
        menu = std::make_unique<PanelTrackMenu>(PanelTrackMenu::Host{*this, session, *commands, executor});
    }
    ~Rig() override { FakePlaylists::changes = nullptr; }

    static metadb_handle_list tracks(size_t count) {
        metadb_handle_list list;
        for (size_t i = 0; i < count; i++) list.add_item(FakePlaylists::lists[0].items.at(i));
        return list;
    }
    std::vector<MenuItem> opened(size_t count) {
        std::vector<MenuItem> items = menu->open(tracks(count), metadb_handle_ptr());
        menu->hostCommandsMade(items);
        return items;
    }

    bool linksLive() override { return false; }
    std::optional<search::TrackSource> sourceOf(const std::string &, uint32_t, const std::vector<SourceRelations::Relation> &) override { return std::nullopt; }
    void navigate(BrowserLinks::Navigation) override { log.push_back("navigate"); }
    bool browserSeen = false;
    bool browserVisible() override { return browserSeen; }
    std::optional<std::vector<MenuItem>> styles() override { return std::vector<MenuItem>{{.id = 0x300, .title = "Style"}}; }
    RowDecorators *decorators() override { return offered.get(); }
    std::function<void(std::optional<std::string>)> answer;
    void askText(TextPrompt prompt, std::function<void(std::optional<std::string>)> onMain) override {
        log.push_back("ask " + prompt.text);
        answer = std::move(onMain);
    }
    void showSelectionInBrowser() override { log.push_back("show"); }
    void removeSelection() override { log.push_back("remove"); }
};

std::string titles(const std::vector<MenuItem> &items) {
    std::string out;
    for (const MenuItem &item : items) {
        if (!out.empty()) out += " | ";
        out += item.kind == MenuItem::Kind::Separator ? "-" : item.id == static_cast<int>(TrackCommand::HostCommands) ? "<host>" : item.title;
        if (!item.enabled) out += " (off)";
    }
    return out;
}

}  // namespace

TEST(items) {
    Rig rig;
    CHECK_EQ(titles(rig.opened(1)), "Reload Info | Remove | - | Sort | Display Style | - | <host> | - | Focus Playing Now (off)");
    rig.offered = RowDecorators::make({rig.executor, rig.gate, rig.answers, [] {}});
    const std::vector<MenuItem> items = rig.opened(2);
    CHECK_EQ(titles(items), "Reload Info | Remove | - | Sort Selection | Display Style | - | <host> | - | One | Two (off) | - | Focus Playing Now (off)");
    CHECK(rig.menu->choose(items[8].id));
    CHECK((Provider::ran == Lines{"5 on 2"}));
    CHECK(rig.menu->choose(static_cast<int>(TrackCommand::Remove)) && rig.menu->choose(kSortEntryId + 1));
    CHECK((rig.log == Lines{"remove", "ask %artist%"}));

    // Add Note is the panel's to run.
    const std::vector<MenuItem> noted = rig.menu->open(rig.tracks(1), metadb_handle_ptr(), std::vector<MenuItem>{{.id = static_cast<int>(TrackCommand::NoteAtEnd), .title = "End"}});
    CHECK(titles(noted).starts_with("Reload Info | Remove | - | Sort | Display Style | Add Note | - | <host>"));
    CHECK(!rig.menu->choose(static_cast<int>(TrackCommand::NoteAtEnd)));
    CHECK(!rig.menu->choose(0x300) && !rig.menu->choose(kGoToTagId) && !rig.menu->choose(0));
}

TEST(theAnswerOfThePrompt) {
    Rig rig;
    rig.opened(2);
    CHECK(rig.menu->choose(kSelectionSortEntryId + 1));
    CHECK(rig.lists->calls.empty());
    rig.answer(" \t");
    rig.answer(std::nullopt);
    CHECK(rig.lists->calls.empty());
    rig.answer(" %codec%\n");
    CHECK_EQ(rig.lists->calls.size(), 2);                          // an undo point and the sort
    rig.menu->choose(kSortEntryId + 1);
    CHECK_EQ(rig.log.back(), "ask %codec%");
    rig.menu.reset();                                              // the panel went while it was open
    rig.answer("%title%");
    CHECK_EQ(rig.lists->calls.size(), 2);
    CHECK_EQ(host().store->strings["foo_simplaylist_mac.last_sort_pattern"], "%title%");   // kept for the next panel all the same
}

TEST(showInBrowser) {
    Rig rig;
    const std::string item = "Show in Browser";
    rig.browserSeen = true;
    CHECK(titles(rig.opened(1)).find(item) == std::string::npos);  // Browsing is off
    rig.lists->browsing = true;
    CHECK(titles(rig.opened(1)).starts_with(item));
    rig.browserSeen = false;
    CHECK(titles(rig.opened(1)).find(item) == std::string::npos);  // it would land out of sight
    rig.menu->choose(static_cast<int>(TrackCommand::ShowInBrowser));
    CHECK((rig.log == Lines{"show"}));
}

TEST(reload) {
    Rig rig;
    rig.opened(3);
    CHECK(rig.menu->choose(static_cast<int>(TrackCommand::ReloadInfo)));
    CHECK(FakeMetadbIo::reloads.size() == 1 && FakeMetadbIo::reloads[0].tracks == 3 && FakeMetadbIo::reloads[0].quietly);
    CHECK_EQ(rig.opened(1)[2].title, "Reloading: 0 / 3");
    FakeMetadbIo::reloads[0].done->on_completion(0);
    CHECK_EQ(rig.opened(1)[2].title, "Reloading: 0 / 3");
    rig.executor.runAll();
    CHECK(rig.opened(1)[2].kind == MenuItem::Kind::Separator);
    rig.menu->choose(static_cast<int>(TrackCommand::ReloadInfo));
    FakeMetadbIo::reloads[1].done->on_completion(0);
    rig.menu.reset();                                              // the panel went first
    rig.executor.runAll();
}

TEST(focusPlayingNow) {
    Rig rig;
    const int id = static_cast<int>(TrackCommand::FocusPlayingNow);
    rig.menu->choose(id);
    CHECK(rig.log.empty());
    const int before = rig.viewport.centered;
    FakePlaylists::playing = {0, 2};
    CHECK(rig.opened(1).back().enabled);
    rig.menu->choose(id);
    CHECK((rig.log == Lines{"focus 0:2", "select 0 0 1 0"}));
    CHECK_EQ(rig.viewport.centered, before + 1);
    rig.log.clear();
    FakePlaylists::playing = {1, 0};
    rig.menu->choose(id);
    CHECK((rig.log == Lines{"focus 1:0", "select 1 0 0 0", "activate 1"}));
    rig.log.clear();
    FakePlaylists::playing = {0, 9};                               // it has shrunk since
    rig.menu->choose(id);
    CHECK(rig.log.empty());
}

TEST(focusPlayingNowInABoundPanel) {
    Rig rig;
    rig.target.ref = rig.lists->activePlaylist();
    rig.session.setTarget(&rig.target);
    rig.session.open();
    const int before = rig.viewport.centered;
    FakePlaylists::playing = {1, 0};
    CHECK(!rig.opened(1).back().enabled);
    rig.menu->choose(static_cast<int>(TrackCommand::FocusPlayingNow));
    CHECK(rig.log.empty());
    FakePlaylists::playing = {0, 1};
    CHECK(rig.opened(1).back().enabled);
    rig.menu->choose(static_cast<int>(TrackCommand::FocusPlayingNow));
    CHECK((rig.log == Lines{"focus 0:1", "select 0 1 0 0"}));
    CHECK_EQ(rig.viewport.centered, before + 1);

    rig.log.clear();
    rig.target.ref = PlaylistRef::fromGuid(FakePlaylists::lists[1].guid);   // it is to show the other one, and hasn't opened it yet
    CHECK(!rig.opened(1).back().enabled);
    rig.menu->choose(static_cast<int>(TrackCommand::FocusPlayingNow));
    CHECK(rig.log.empty());
}
