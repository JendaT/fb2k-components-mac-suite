//
//  PanelSideTests.cpp
//  foo_simplaylist_mac
//
//  What a panel does around an open and an edit, in order, with a real session and commands over the fake host; and the
//  watch over a held scroll bar.
//

#include "TestHarness.h"
#include "FakePlaylistHost.h"
#include "common/tests/Fakes.h"
#include "simplaylist/KnobWatch.h"
#include "simplaylist/PanelSide.h"

#include <algorithm>
#include <unordered_map>
#include <utility>

using namespace jl::simplaylist;
using namespace simplaylist_test;

namespace {

using Lines = std::vector<std::string>;

struct Port final : PanelSidePort {
    Lines log;
    std::unordered_map<PlaylistRef, std::string, PlaylistRefHash> *names = nullptr;
    DisplayLayout layout;
    std::optional<SharedList<double>> durations;
    std::optional<size_t> playingAt, echoAt;

    void say(const std::string &line) { log.push_back(line); }
    std::string of(const std::optional<PlaylistRef> &ref) const {
        if (!ref) return " none";
        const auto found = names->find(*ref);
        return found == names->end() ? " ?" : " " + found->second;
    }

    void setLayout(const DisplayLayout &to) override { layout = to, say("layout"); }
    size_t groupCount() override { return layout.groupStarts.size(); }
    IndexRange detectedGroups() override { return layout.detectedGroups; }
    void setDurations(const std::optional<SharedList<double>> &seconds) override {
        durations = seconds;
        say(seconds ? "durations " + std::to_string(seconds->size()) : "no durations");
    }
    void reload() override { say("reload"); }
    void redraw() override { say("redraw"); }
    void setSelection(const jl::IndexSet &selection) override { say("selection " + std::to_string(selection.count())); }
    void setFocus(int64_t track) override { say("focus " + std::to_string(track)); }
    void setPlaying(int64_t track) override { say("playing " + std::to_string(track)); }
    void setEcho(int64_t track) override { say("echo " + std::to_string(track)); }
    void tracksMayHaveChanged() override { say("tracks"); }
    void closeTagEdit() override { say("edit closed"); }
    void setPlaylist(const std::optional<PlaylistRef> &ref) override { say("playlist" + of(ref)); }
    void refreshNotes() override { say("notes"); }
    void rowsGroupsChanged() override { say("rows: groups"); }
    void rowsReplaced() override { say("rows: replaced"); }
    void rowsMayHaveMoved() override { say("rows: moved"); }
    void rowsEdited() override { say("rows: edited"); }
    void rowsLeft() override { say("rows: left"); }
    void rowsAtPlace() override { say("rows: at place"); }
    void rowsTagged(const TrackList &, const std::vector<IndexRange> &, bool byTrack) override { say(byTrack ? "rows: tagged by track" : "rows: tagged"); }
    void adoptStyle(const std::optional<PlaylistRef> &ref) override { say("style" + of(ref)); }
    void headerSortShows(const std::optional<PlaylistRef> &ref) override { say("sort" + of(ref)); }
    void linksShow(const std::optional<PlaylistRef> &ref) override { say("links" + of(ref)); }
    void findShows() override { say("find"); }
    void boundShows(const std::optional<PlaylistRef> &ref) override { say("bound" + of(ref)); }
    void openWillBegin() override { say("opening"); }
    void openBegan(const std::optional<PlaylistRef> &ref) override { say("opened" + of(ref)); }
    void landed() override { say("landed"); }
    void flushNoted() override { say("flush"); }
    void watchKnobRelease() override { say("watch"); }
    std::optional<size_t> playing(const PlaylistRef &) override { return playingAt; }
    std::optional<size_t> echo(const PlaylistRef &) override { return echoAt; }
    void followSelection(SelectionMoment moment) override {
        say(moment == SelectionMoment::ActiveOpened ? "follow active" : moment == SelectionMoment::SelectionChanged ? "follow selection" : "follow ?");
    }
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
    bool frameIsReal() override { return false; }
    bool isKnobHeld() override { return false; }
    std::optional<double> offsetOf(size_t) override { return std::nullopt; }
};

// Lists with no groups, so that every answer is there at once.
struct Box {
    std::shared_ptr<FakePlaylistHost> host = std::make_shared<FakePlaylistHost>();
    std::unordered_map<PlaylistRef, std::string, PlaylistRefHash> names;
    jl::ManualExecutor executor;
    SimPlaylistSettings settings;
    NoAnchors anchors;
    NoLayouts layouts;
    NoDetector detector;
    Viewport viewport;
    Port port;
    PanelSide side;
    PlaylistViewportSession session{*host, anchors, layouts, detector, viewport, side, side};
    PlaylistRef a, b;
    std::shared_ptr<PanelCommands> commands;

    Box() {
        port.names = &names;
        settings.headerPattern.clear();
        settings.groupPattern.clear();
        settings.showGroupDuration = true;
        a = add("A", 5);
        b = add("B", 3);
        host->activate(a);
        PanelCommands::Setup setup;
        setup.host = host;
        setup.playlist = [this] { return session.current(); };
        setup.hop = [this](jl::Task task) { executor.postMain(std::move(task)); };
        commands = std::make_shared<PanelCommands>(std::move(setup));
        side.start({port, session, *commands, settings, executor});
    }
    PlaylistRef add(const std::string &name, size_t count) {
        std::vector<FakeTrack> tracks(count);
        for (size_t i = 0; i < count; i++) tracks[i].path = "/m/" + name + std::to_string(i);
        const PlaylistRef ref = host->createPlaylist(name, std::move(tracks));
        names[ref] = name;
        return ref;
    }
    Lines said() { return std::exchange(port.log, {}); }
};

bool same(const Lines &got, const Lines &want) {
    if (got == want) return true;
    for (const std::string &line : got) printf("    got  %s\n", line.c_str());
    return false;
}

void testOpen() {
    Box x;
    x.host->setFocus(x.a, 2);
    x.host->setSelection(x.a, {{1, 3}});
    x.port.playingAt = 4;
    x.session.open();
    CHECK(same(x.said(), {"opening", "tracks", "opened A", "rows: left", "rows: moved", "style A", "sort A", "links A", "edit closed", "find",
                          "playlist A", "rows: groups", "layout", "rows: replaced", "rows: at place", "notes", "selection 2", "focus 2",
                          "playing -1", "playing 4", "echo -1", "follow selection", "landed", "reload"}),
          "a first open");
    x.executor.runAll();
    x.said();
    x.session.open();
    Lines again = x.said();
    CHECK(std::find(again.begin(), again.end(), "style A") == again.end() &&
              std::find(again.begin(), again.end(), "edit closed") == again.end() &&
              std::find(again.begin(), again.end(), "sort A") != again.end(),
          "the same playlist again keeps the style and the tag edit");
    x.host->activate(std::nullopt);
    x.session.open();
    const Lines none = x.said();
    CHECK(!none.empty() && none.back() == "notes" && none[none.size() - 2] == "playlist none" && std::find(none.begin(), none.end(), "edit closed") != none.end() &&
              std::find(none.begin(), none.end(), "landed") == none.end(),
          "none");
}

void testBound() {
    Box x;
    struct Target final : PlaylistTarget {
        PlaylistRef ref;
        std::optional<PlaylistRef> resolve() override { return ref; }
    } target;
    target.ref = x.b;
    x.session.setTarget(&target);
    x.session.open();
    const Lines lines = x.said();
    const auto bound = std::find(lines.begin(), lines.end(), "bound B");
    CHECK(bound != lines.end() && bound[-1] == "find" && bound[1] == "playlist B", "a bound panel tells which it shows");
}

void testSecondRun() {
    Box x;
    x.session.open();
    x.said();
    const int before = x.viewport.centered;
    x.side.scheduleSecondRun(x.a);
    CHECK_EQ(x.viewport.centered, before, "not at once");
    x.side.stop();
    x.executor.runAll();
    CHECK(x.said().empty() && x.viewport.centered == before, "nor for a panel that went");
}

void testEdit() {
    Box x;
    x.session.open();
    x.said();
    x.port.echoAt = 1;
    x.side.editFinished();
    CHECK(same(x.said(), {"tracks", "rows: edited", "notes", "selection 0", "focus -1", "playing -1", "echo 1", "reload", "follow selection"}),
          "what follows an edit");
    x.host->activate(std::nullopt);
    x.side.readSelection();
    CHECK(x.said().empty(), "no playlist leaves the selection");
    x.side.activeOpened(x.a);
    x.side.restoreEnded();
    x.side.flushNoted();
    x.side.watchKnobRelease();
    x.side.redraw();
    CHECK(same(x.said(), {"follow active", "rows: at place", "flush", "watch", "redraw"}), "the rest goes on as it is");
}

// The index a panel pushed as the focus of A and of B is its own echo until a switch from one to the other.
void testPushedFocus() {
    PanelCommands::forgetPushedFocus();
    Box x;
    x.session.open();
    const PlaylistRef third = x.add("C", 4);
    const auto push = [&](const PlaylistRef &ref, int64_t to) {
        x.host->activate(ref);
        x.session.open();
        jl::IndexSet track;
        track.add({to, to + 1});
        x.commands->pushSelection(track, [to] { return to; });
        x.executor.runAll();
        CHECK(x.commands->focusEchoIn(ref, to) == FocusEchoAction::Ignore, "its own");
    };
    push(third, 3);
    push(x.a, 2);
    push(x.b, 1);
    x.side.activeOpened(x.a);
    CHECK(x.commands->focusEchoIn(x.a, 2) == FocusEchoAction::SetAndScroll, "forgotten in the playlist left");
    CHECK(x.commands->focusEchoIn(x.b, 1) == FocusEchoAction::SetAndScroll, "and in the one opened");
    CHECK(x.commands->focusEchoIn(third, 3) == FocusEchoAction::Ignore, "but in no other");
    PanelCommands::forgetPushedFocus();
}

void testRows() {
    Box x;
    x.settings.headerPattern = "%album%";
    GroupLayout raw = makeGroupLayout(5, 5, SharedList<int64_t>({0, 3}), SharedList<std::string>({"One", "Two"}));
    raw.groupDurations = SharedList<double>({61, 5});
    x.side.push(raw, 0, true);
    CHECK(same(x.said(), {"rows: groups", "layout", "rows: replaced"}), "other groups");
    x.side.push(raw, 0, false);
    CHECK(same(x.said(), {"layout", "rows: replaced"}), "the same under other settings");
    CHECK_EQ(x.side.groupCount(), 2, "the list's");
    x.side.pushDurations(raw);
    CHECK(x.port.durations && (*x.port.durations)[0] == 61, "their durations");
    x.settings.showGroupDuration = false;
    x.side.pushDurations(raw);
    CHECK(!x.port.durations, "not when they're off");
    x.settings.showGroupDuration = true;
    raw.groupDurations = SharedList<double>({61});
    x.side.pushDurations(raw);
    CHECK(!x.port.durations, "nor when they aren't the groups'");
    CHECK(x.side.groupSpec().key() == groupSpec(x.settings).key(), "the settings' spec");
}

void testKnob() {
    jl::ManualExecutor executor;
    bool waiting = true, held = true;
    int released = 0;
    KnobWatch watch({executor, [&] { return waiting; }, [&] { return held; },
                     [&] {
                         released++;
                         waiting = false;
                     }});
    executor.advance(jl::Millis(500));
    held = false;
    watch.start();
    watch.start();
    held = true;
    executor.advance(jl::Millis(1000));
    CHECK_EQ(released, 0, "held");
    executor.setTracking(true);
    held = false;
    executor.advance(jl::Millis(1000));
    CHECK_EQ(released, 0, "not inside the drag");
    executor.setTracking(false);
    executor.advance(jl::Millis(200));
    CHECK_EQ(released, 1, "found, once");
    waiting = true;
    executor.advance(jl::Millis(1000));
    CHECK_EQ(released, 1, "then nobody looks");
    held = true;
    watch.start();
    waiting = false;
    executor.advance(jl::Millis(200));
    waiting = true;
    held = false;
    executor.advance(jl::Millis(500));
    CHECK_EQ(released, 1, "nor once what waited was taken");
    watch.start();
    watch.stop();
    executor.advance(jl::Millis(500));
    CHECK_EQ(released, 1, "or told to stop");
}

}  // namespace

int main() {
    testOpen();
    testBound();
    testSecondRun();
    testEdit();
    testPushedFocus();
    testRows();
    testKnob();
    TEST_MAIN_END();
}
