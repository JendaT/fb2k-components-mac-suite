//
//  PanelEventsTests.cpp
//  foo_simplaylist_mac
//
//  What the panels hear and in which order: nothing inside an event, a turn's notes first and once, each panel away from
//  another's failure, the watched playlists counted by panel, and the quit.
//

#include "simplaylist/PanelEvents.h"
#include "TestHarness.h"
#include "common/tests/Fakes.h"

#include <algorithm>
#include <stdexcept>

using namespace jl::simplaylist;

namespace {

using Lines = std::vector<std::string>;
using Place = std::optional<size_t>;

const PlaylistRef kA = *PlaylistRef::parse("11111111-2222-3333-4444-555555555555");
const PlaylistRef kB = *PlaylistRef::parse("AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE");

std::string nameOf(const std::optional<PlaylistRef> &ref) { return !ref ? "-" : *ref == kA ? "A" : *ref == kB ? "B" : "?"; }
std::string nameOf(Place place) { return place ? std::to_string(*place) : "-"; }

struct Tracks final : ChangedTracks {
    size_t count() const override { return 3; }
    std::vector<IndexRange> positionsIn(const TrackList &) const override { return {}; }
};

struct Panel final : EventPanel {
    Lines &log;
    std::string name;
    bool fails = false, saveFails = false;
    std::function<void()> onSwitch;

    Panel(Lines &to, std::string called) : log(to), name(std::move(called)) {}
    void say(const std::string &what) {
        log.push_back(name + ": " + what);
        if (fails) throw std::runtime_error("broken");
    }
    void playlistSwitched() override {
        if (onSwitch) onSwitch();
        say("switched");
    }
    void playlistSetChanged() override { say("set changed"); }
    void changesCame(const PlaylistChangesPtr &changes, const ChangedTracksPtr &tracks) override {
        say("changes x" + std::to_string(changes->deltas.size()) + (tracks ? " with tracks" : ""));
    }
    void selectionChanged(const std::optional<PlaylistRef> &playlist, bool bound) override {
        say("selection " + nameOf(playlist) + (bound ? " bound" : ""));
    }
    void focusChanged(Place from, Place to, const std::optional<PlaylistRef> &playlist, bool bound) override {
        say("focus " + nameOf(from) + ">" + nameOf(to) + " " + nameOf(playlist) + (bound ? " bound" : ""));
    }
    void playlistRenamed(const PlaylistRef &playlist) override { say("renamed " + nameOf(playlist)); }
    void newTrack() override { say("new track"); }
    void playbackStopped() override { say("stopped"); }
    void queueChanged() override { say("queue"); }
    void saveForQuit() override {
        if (saveFails) throw 5;
        say("save");
    }
    void stopForQuit() override { log.push_back(name + ": stop"); }
};

struct Panels final : EventPanels {
    std::vector<std::shared_ptr<EventPanel>> list;
    bool any() override { return !list.empty(); }
    std::vector<std::shared_ptr<EventPanel>> all() override { return list; }
};

struct Rig final : PanelEventsTrace {
    Lines log;
    jl::ManualExecutor executor;
    jl::ShutdownGate closing;
    QuitGateOf<jl::ShutdownGate> gate{closing};
    Panels panels;
    ChangedTracksPtr tracks;
    PanelEvents events{{executor, gate, panels, *this,
                        [this](const std::function<void()> &handler) {
                            try {
                                handler();
                            } catch (const std::exception &e) {
                                log.push_back(std::string("caught ") + e.what());
                            }
                        },
                        [this](const std::string &line) { log.push_back(line); }, [this] { return std::exchange(tracks, nullptr); },
                        [this] { log.push_back("moved"); }}};

    void flushBegins() override { log.push_back("["); }
    void flushEnds() override { log.push_back("]"); }
    void flushed(const PlaylistChanges &changes, size_t count) override {
        log.push_back("notes " + std::to_string(changes.modifications) + ", tracks " + std::to_string(count));
    }

    std::shared_ptr<Panel> add(const std::string &name) {
        auto panel = std::make_shared<Panel>(log, name);
        panels.list.push_back(panel);
        return panel;
    }
    void edit() { events.notes().noteModified(kA, {{1, 2}}, 10); }
};

void expect(int line, Rig &rig, const Lines &want, const char *what) {
    const Lines got = std::exchange(rig.log, {});
    g_checks++;
    if (got == want) return;
    FAIL_AT(__FILE__, line, "%s", what);
    for (const std::string &one : got) printf("    got  %s\n", one.c_str());
}
#define EXPECT(rig, what, ...) expect(__LINE__, rig, Lines __VA_ARGS__, what)

void testNobody() {
    g_context = "no panels";
    Rig rig;
    CHECK(!rig.events.wanted(), "nothing to note");
    rig.events.newTrack();
    rig.events.switched();
    EXPECT(rig, "but the others are told", {"moved"});
    rig.add("late");
    rig.executor.runMain();
    EXPECT(rig, "a panel made since hears nothing of it", {});
}

void testNotesFirst() {
    g_context = "the notes first";
    Rig rig;
    rig.add("one");
    rig.edit();
    rig.edit();
    CHECK(rig.events.pending(), "noted");
    EXPECT(rig, "nothing inside the event", {});
    rig.executor.runMain();
    CHECK(!rig.events.pending(), "taken");
    EXPECT(rig, "a hop later, once for both", {"[", "notes 2, tracks 0", "one: changes x1", "]"});

    const auto events = std::initializer_list<std::pair<std::function<void(PanelEvents &)>, std::string>>{
        {[](PanelEvents &e) { e.selectionChanged(std::nullopt, false); }, "selection -"},
        {[](PanelEvents &e) { e.selectionChanged(kB, true); }, "selection B bound"},
        {[](PanelEvents &e) { e.focusChanged(std::nullopt, 4, kA, false); }, "focus ->4 A"},
        {[](PanelEvents &e) { e.renamed(kB); }, "renamed B"},
        {[](PanelEvents &e) { e.newTrack(); }, "new track"},
        {[](PanelEvents &e) { e.playbackStopped(); }, "stopped"},
        {[](PanelEvents &e) { e.queueChanged(); }, "queue"},
    };
    for (const auto &[tell, said] : events) {
        // The event's hop is there before the edit's.
        tell(rig.events);
        rig.edit();
        rig.executor.runMain();
        EXPECT(rig, said.c_str(), {"[", "notes 1, tracks 0", "one: changes x1", "]", "one: " + said});
    }
    rig.events.switched();
    rig.events.setChanged();
    EXPECT(rig, "the others at once", {"moved", "moved"});
    rig.executor.runMain();
    EXPECT(rig, "the panels later", {"one: switched", "one: set changed"});

    rig.tracks = std::make_shared<Tracks>();
    rig.events.notes().noteTracksChanged();
    rig.events.flush();
    EXPECT(rig, "asked for, at once", {"[", "notes 0, tracks 3", "one: changes x0 with tracks", "]"});
    CHECK(!rig.tracks, "the tracks are given away");
    rig.executor.runMain();
    EXPECT(rig, "and the hop finds nothing", {});
}

void testFailure() {
    g_context = "a failure";
    Rig rig;
    rig.add("bad")->fails = true;
    rig.add("one");
    rig.edit();
    rig.events.queueChanged();
    rig.executor.runMain();
    EXPECT(rig, "is each panel's own", {"[", "notes 1, tracks 0", "bad: changes x1", "caught broken", "one: changes x1", "]",
                                        "bad: queue", "caught broken", "one: queue"});
}

void testPanelsGo() {
    g_context = "a handler that closes the panels";
    Rig rig;
    rig.add("one")->onSwitch = [&rig] { rig.panels.list.clear(); };
    rig.add("two");
    rig.events.switched();
    rig.executor.runMain();
    EXPECT(rig, "all that were there hear it", {"moved", "one: switched", "two: switched"});
    rig.edit();
    rig.tracks = std::make_shared<Tracks>();
    rig.executor.runMain();
    EXPECT(rig, "a flush for nobody", {"[", "]"});
    CHECK(!rig.tracks, "still takes the tracks");
}

void testWatches() {
    g_context = "watched";
    Rig rig;
    int one = 0, two = 0;
    CHECK(!rig.events.anyWatched(), "none");
    rig.events.watch(&one, kA);
    rig.events.watch(&two, kA);
    rig.events.watch(&two, kA);
    CHECK(rig.events.isWatched(kA) && !rig.events.isWatched(kB), "one by two");
    rig.events.watch(&one, kB);
    CHECK(rig.events.isWatched(kA) && rig.events.isWatched(kB), "one went on");
    rig.events.watch(&two, std::nullopt);
    rig.events.watch(&two, std::nullopt);
    CHECK(!rig.events.isWatched(kA) && rig.events.anyWatched(), "the other stopped");
    rig.events.unwatchAll();
    CHECK(!rig.events.anyWatched(), "all gone");
    rig.events.watch(&one, kB);
    rig.closing.beginShutdown();
    rig.events.watch(&two, kA);
    CHECK(!rig.events.isWatched(kA), "nothing new at quit");
    rig.events.watch(&one, kA);
    CHECK(!rig.events.anyWatched(), "and one that goes on stops");
}

void testQuit() {
    g_context = "quit";
    Rig rig;
    rig.add("one");
    rig.add("full")->saveFails = true;
    rig.add("bad")->fails = true;
    rig.edit();
    rig.events.newTrack();
    rig.closing.beginShutdown();
    rig.events.quitPanels();
    EXPECT(rig, "each saves and stops, whichever fails",
           {"one: save", "one: stop", "[SimPlaylist] Save on shutdown failed", "full: stop", "bad: save",
            "[SimPlaylist] Save on shutdown failed: broken", "bad: stop"});
    rig.executor.runMain();
    EXPECT(rig, "what was asked for before reaches nobody", {"[", "]"});
    rig.edit();
    rig.tracks = std::make_shared<Tracks>();
    rig.events.drop();
    CHECK(!rig.events.pending() && !rig.tracks, "dropped");
    rig.executor.runMain();
    EXPECT(rig, "for good", {});
}

}  // namespace

int main() {
    testNobody();
    testNotesFirst();
    testFailure();
    testPanelsGo();
    testWatches();
    testQuit();
    TEST_MAIN_END();
}
