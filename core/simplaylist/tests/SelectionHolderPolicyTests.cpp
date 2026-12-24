//
//  SelectionHolderPolicyTests.cpp
//  foo_simplaylist_mac
//
//  What a panel tells its selection holder (core/simplaylist/SelectionHolderPolicy.h; D209, K10), over a fake holder that logs each
//  call: a table of moments and scenes, with K10's new-track rows; every scene with no bound panel against today's calls;
//  every bound scene for no tracking; and two panels, one on the active playlist and one bound, through a run of focus
//  changes, new tracks and changes in the active playlist against a fake core that keeps Properties as the core 2.26 does
//  (W6f): a tracking flag on each holder, a second tracking call on a flagged holder doing nothing, a set clearing no flag,
//  only a holder's last release clearing its flag, and the active playlist's selection stored again after a change there
//  while any holder tracks; and the bound panel going while the panel on the active playlist stays (BC-F, D248): the panel
//  that let go takes tracking back anew at its next selection change or first responder. Pure C++, compiled standalone;
//  run by Scripts/build.sh.
//

#include "simplaylist/SelectionHolderPolicy.h"
#include "TestHarness.h"

#include <functional>
#include <string>

using namespace jl::simplaylist;

using jl::simplaylist::followSelection;
using jl::simplaylist::SelectionHolderPort;
using jl::simplaylist::SelectionMoment;
using jl::simplaylist::SelectionScene;

namespace {

// The holder: what it was told, one word a call.
class FakeHolder : public SelectionHolderPort {
public:
    std::string log;
    void trackPlaylistSelection() override { log += log.empty() ? "track" : " track"; }
    void trackPlaylistSelectionAnew() override { log += log.empty() ? "track anew" : " track anew"; }
    void setOwnSelection() override { log += log.empty() ? "set" : " set"; }
    void letGoOfTracking() override { log += log.empty() ? "let go" : " let go"; }
};

const SelectionMoment kMoments[] = {SelectionMoment::Loaded, SelectionMoment::ActiveOpened, SelectionMoment::NewTrack,
                                    SelectionMoment::BecameFirstResponder, SelectionMoment::SelectionChanged,
                                    SelectionMoment::BoundPanelSet};

const char *momentName(SelectionMoment moment) {
    switch (moment) {
        case SelectionMoment::Loaded: return "loaded";
        case SelectionMoment::ActiveOpened: return "active opened";
        case SelectionMoment::NewTrack: return "new track";
        case SelectionMoment::BecameFirstResponder: return "became first responder";
        case SelectionMoment::SelectionChanged: return "selection changed";
        case SelectionMoment::BoundPanelSet: return "a bound panel set";
    }
    return "?";
}

std::string callsAt(SelectionMoment moment, const SelectionScene &scene) {
    FakeHolder holder;
    followSelection(moment, scene, holder);
    return holder.log;
}

// bound, firstResponder, boundPanels, boundFirstResponder[, letGo].
constexpr SelectionScene kClassic{false, false, false, false};
constexpr SelectionScene kClassicFocused{false, true, false, false};
constexpr SelectionScene kActiveBesideBound{false, false, true, false};
constexpr SelectionScene kActiveFocusedBesideBound{false, true, true, false};
constexpr SelectionScene kActiveBesideFocusedBound{false, false, true, true};
constexpr SelectionScene kBound{true, false, true, false};
constexpr SelectionScene kBoundBesideFocusedBound{true, false, true, true};
constexpr SelectionScene kBoundFocused{true, true, true, true};
// A panel on the active playlist that let go of tracking at a bound panel's set (BC-F): the bound panel gone since (its
// controller detached, this one kept), or still there.
constexpr SelectionScene kLetGoAlone{false, false, false, false, true};
constexpr SelectionScene kLetGoAloneFocused{false, true, false, false, true};
constexpr SelectionScene kLetGoBesideBound{false, false, true, false, true};
constexpr SelectionScene kLetGoBesideFocusedBound{false, false, true, true, true};

struct Row {
    const char *what;
    SelectionMoment moment;
    SelectionScene scene;
    const char *calls;
};

const Row kRows[] = {
    // Classic: today's calls, at the same moments.
    {"classic: tracking at load", SelectionMoment::Loaded, kClassic, "track"},
    {"classic: at a switch", SelectionMoment::ActiveOpened, kClassic, "track"},
    {"classic: taken back at a new track", SelectionMoment::NewTrack, kClassic, "track"},
    {"classic: nothing at first responder", SelectionMoment::BecameFirstResponder, kClassic, ""},
    {"classic: nor on a selection change, which tracking follows", SelectionMoment::SelectionChanged, kClassicFocused, ""},
    {"classic: first responder already changes nothing at a new track", SelectionMoment::NewTrack, kClassicFocused, "track"},

    // A panel on the active playlist beside a bound panel (D209).
    {"active beside bound: tracking taken back at first responder, on a holder acquired then, as the core ignores a "
     "second call on one that tracks (W6f)", SelectionMoment::BecameFirstResponder, kActiveBesideBound, "track anew"},
    {"active beside bound: the same while the window still holds a bound view as its first responder",
     SelectionMoment::BecameFirstResponder, kActiveBesideFocusedBound, "track anew"},
    {"active beside bound: at a new track while no bound view is first responder", SelectionMoment::NewTrack,
     kActiveFocusedBesideBound, "track"},
    {"active beside bound: none at a new track while a bound view is first responder (K10)", SelectionMoment::NewTrack,
     kActiveBesideFocusedBound, ""},
    {"active beside bound: none at a switch while a bound view is first responder", SelectionMoment::ActiveOpened,
     kActiveBesideFocusedBound, ""},
    {"active beside bound: at a switch otherwise", SelectionMoment::ActiveOpened, kActiveBesideBound, "track"},
    {"active beside bound: none at load while a bound view is first responder", SelectionMoment::Loaded,
     kActiveBesideFocusedBound, ""},
    {"active beside bound: nothing on a selection change", SelectionMoment::SelectionChanged, kActiveFocusedBesideBound, ""},
    {"active beside bound: lets go of tracking when a bound panel sets its tracks, so the core's own refresh can't put the "
     "active playlist's selection over them (W6f)", SelectionMoment::BoundPanelSet, kActiveBesideFocusedBound, "let go"},
    {"active beside bound: the same inside a bound view's -becomeFirstResponder, the window not holding it yet",
     SelectionMoment::BoundPanelSet, kActiveBesideBound, "let go"},
    {"active beside bound: the same with the window still holding this panel's view as its first responder",
     SelectionMoment::BoundPanelSet, kActiveFocusedBesideBound, "let go"},

    // A panel that let go of tracking (BC-F, D248): it takes tracking back anew, as at first responder beside a bound
    // panel, at its next first responder or selection change, also once no bound panel is left; never while a bound
    // view is first responder. A new track's is Track, on the holder it let go to, as before.
    {"let go, no bound panel left: tracking taken back anew at first responder", SelectionMoment::BecameFirstResponder,
     kLetGoAlone, "track anew"},
    {"let go, no bound panel left: taken back anew at a selection change in its playlist, first responder",
     SelectionMoment::SelectionChanged, kLetGoAloneFocused, "track anew"},
    {"let go, no bound panel left: and at one through the host, its view not first responder",
     SelectionMoment::SelectionChanged, kLetGoAlone, "track anew"},
    {"let go, no bound panel left: a new track tracks on the holder it let go to", SelectionMoment::NewTrack, kLetGoAlone,
     "track"},
    {"let go, no bound panel left: a switch the same", SelectionMoment::ActiveOpened, kLetGoAlone, "track"},
    {"let go beside bound: a selection change with no bound view first responder takes it back anew",
     SelectionMoment::SelectionChanged, kLetGoBesideBound, "track anew"},
    {"let go beside bound: none at a selection change while a bound view is first responder (select_active)",
     SelectionMoment::SelectionChanged, kLetGoBesideFocusedBound, ""},
    {"let go beside bound: first responder takes it back anew, as before", SelectionMoment::BecameFirstResponder,
     kLetGoBesideFocusedBound, "track anew"},
    {"let go beside bound: another bound panel's set, a let-go again (nothing to give up)", SelectionMoment::BoundPanelSet,
     kLetGoBesideFocusedBound, "let go"},

    // A bound panel (K10): never tracking, its own tracks only while its view is first responder.
    {"bound: no tracking at load", SelectionMoment::Loaded, kBound, ""},
    {"bound: its tracks at first responder", SelectionMoment::BecameFirstResponder, kBound, "set"},
    {"bound: and while another bound view is first responder", SelectionMoment::BecameFirstResponder,
     kBoundBesideFocusedBound, "set"},
    {"bound: its selection changing while first responder", SelectionMoment::SelectionChanged, kBoundFocused, "set"},
    {"bound: nothing for it while not first responder", SelectionMoment::SelectionChanged, kBound, ""},
    {"bound: nor while another bound view is", SelectionMoment::SelectionChanged, kBoundBesideFocusedBound, ""},
    {"bound: a new track while first responder sets its tracks again, never tracking (K10)", SelectionMoment::NewTrack,
     kBoundFocused, "set"},
    {"bound: a new track while not first responder, nothing (K10)", SelectionMoment::NewTrack, kBound, ""},
    {"bound: never a switch's tracking", SelectionMoment::ActiveOpened, kBoundFocused, ""},
    {"bound: nothing when a bound panel sets (it never tracks)", SelectionMoment::BoundPanelSet, kBoundBesideFocusedBound,
     ""},
};

void testTable() {
    for (const Row &row : kRows) {
        g_context = row.what;
        CHECK(callsAt(row.moment, row.scene) == row.calls, "the holder's calls");
    }
}

// Every scene with no bound panel and no let-go, first responder or not, gets today's calls: tracking at load, switch and
// new track, nothing else (a let-go included). A classic panel is always here: only a bound panel's set lets go.
void testNoBoundPanelIsToday() {
    for (bool firstResponder : {false, true}) {
        for (SelectionMoment moment : kMoments) {
            g_context = std::string("no bound panel, ") + momentName(moment) + (firstResponder ? ", first responder" : "");
            const bool today = moment == SelectionMoment::Loaded || moment == SelectionMoment::ActiveOpened ||
                               moment == SelectionMoment::NewTrack;
            CHECK(callsAt(moment, SelectionScene{false, firstResponder, false, false}) == (today ? "track" : ""),
                  "today's call");
        }
    }
}

// Every bound scene a bound panel can be in (one exists: itself; first responder, then a bound view is): never tracking,
// and its tracks while not first responder only as it becomes it.
void testBoundNeverTracks() {
    for (bool firstResponder : {false, true}) {
        for (bool boundFirstResponder : {false, true}) {
            if (firstResponder && !boundFirstResponder) continue;
            for (SelectionMoment moment : kMoments) {
                g_context = std::string("bound, ") + momentName(moment) + (firstResponder ? ", first responder" : "") +
                            (boundFirstResponder ? ", a bound view first responder" : "");
                const std::string calls = callsAt(moment, SelectionScene{true, firstResponder, true, boundFirstResponder});
                CHECK(calls == callsAt(moment, SelectionScene{true, firstResponder, true, boundFirstResponder, true}),
                      "a let-go flag changes nothing for a bound panel");
                CHECK(calls.find("track") == std::string::npos, "never tracking");
                if (!firstResponder && moment != SelectionMoment::BecameFirstResponder) {
                    CHECK(calls.empty(), "nothing while not first responder");
                }
            }
        }
    }
}

// Selection Properties as the core 2.26 keeps it, read from its code (W6f, docs/DEVLOG.md 2026-11-17), where the SDK
// (ui.h) says a set on any holder ends tracking: one stored selection; a tracking flag on each holder, clear on a new
// one and cleared only by its last release; set_playlist_selection_tracking on a holder with its flag clear sets it and
// stores the active playlist's selection, and on one with its flag set does nothing; set_selection stores what it sets
// and clears no flag. And the core's own playlist callback, on the active playlist only: after a change there or a
// switch, while any holder's flag is set, it stores the active playlist's selection again (activeChanged; a posted call
// that reads the flags when it runs, as A2's bound-mixed run showed at select_active and put_back).
struct FakeCore {
    std::string shown = "nothing";
    std::string activeSelection = "active's";
    int acquired = 0;
    int tracking = 0;  // holders with their flag set
    void activeChanged() {
        if (tracking > 0) shown = activeSelection;
    }
};

// A panel's holder in the fake core: acquired at its first call, and again for a take-back anew or a let-go. afterSet is
// what SimPlaylistPanelSide::setOwnSelection does after its set: it tells the panels on the active playlist.
class PanelHolder : public SelectionHolderPort {
public:
    PanelHolder(FakeCore &core, std::string own) : m_core(core), m_own(std::move(own)) {}
    void trackPlaylistSelection() override {
        tracks++;
        letGo = false;
        acquireOnce();
        track();
    }
    void trackPlaylistSelectionAnew() override {
        tracks++;
        anew++;
        letGo = false;
        // The new holder, flag clear, takes the old one's place after its call; the old one's flag goes with it.
        const bool oldTracked = m_tracking;
        m_core.acquired++;
        m_held = true;
        m_tracking = false;
        track();
        if (oldTracked) m_core.tracking--;
    }
    void setOwnSelection() override {
        sets++;
        acquireOnce();
        m_core.shown = m_own;
        if (afterSet) afterSet();
    }
    void letGoOfTracking() override {
        lets++;
        if (!m_tracking) return;
        // A new holder, flag clear, takes the old one's place; the old one's flag goes with its last release.
        m_core.acquired++;
        m_tracking = false;
        m_core.tracking--;
        letGo = true;
    }
    bool tracking() const { return m_tracking; }
    int tracks = 0;
    int anew = 0;
    int sets = 0;
    int lets = 0;
    bool letGo = false;  // SimPlaylistPanelSide's m_letGo: a let-go gave up a tracking holder, and nothing has tracked since
    std::function<void()> afterSet;

private:
    void acquireOnce() {
        if (m_held) return;
        m_held = true;
        m_core.acquired++;
    }
    void track() {
        if (m_tracking) return;  // the core returns at once: nothing stored
        m_tracking = true;
        m_core.tracking++;
        m_core.shown = m_core.activeSelection;
    }
    FakeCore &m_core;
    std::string m_own;
    bool m_held = false;
    bool m_tracking = false;
};

// A panel on the active playlist (P) and one bound (B), in one window, through what a user does: Properties follows
// whichever view is first responder, a new track takes nothing from a first responder, and while B's view is, a change
// in the active playlist leaves Properties B's: P let go of tracking at B's set, so the core refreshes nothing (W6f).
void testTwoPanels() {
    g_context = "two panels";
    FakeCore properties;
    PanelHolder active(properties, "-"), bound(properties, "bound's");
    bool activeFocused = false, boundFocused = false;
    auto scene = [&](bool isBound) {
        return SelectionScene{isBound, isBound ? boundFocused : activeFocused, true, boundFocused, !isBound && active.letGo};
    };
    // SimPlaylistPanelSide::setOwnSelection: after B's set, the panels on the active playlist hear it.
    bound.afterSet = [&] { followSelection(SelectionMoment::BoundPanelSet, scene(false), active); };
    auto both = [&](SelectionMoment moment) {
        followSelection(moment, scene(false), active);
        followSelection(moment, scene(true), bound);
    };
    auto focus = [&](bool isBound) {
        // becomeFirstResponder comes before the window holds the view as its first responder.
        SelectionHolderPort *holder = isBound ? static_cast<SelectionHolderPort *>(&bound) : &active;
        followSelection(SelectionMoment::BecameFirstResponder, scene(isBound), *holder);
        activeFocused = !isBound;
        boundFocused = isBound;
    };

    both(SelectionMoment::Loaded);
    CHECK(active.tracking() && properties.shown == "active's", "at load the active playlist's selection, tracked");
    CHECK_EQ(bound.tracks + bound.sets, 0, "the bound panel told its holder nothing");
    properties.activeSelection = "active's, at load";
    properties.activeChanged();
    CHECK(properties.shown == "active's, at load", "with P tracking, the core follows a change in the active playlist");

    focus(true);
    CHECK(properties.shown == "bound's", "B first responder: its selection");
    CHECK_EQ(bound.sets, 1, "set once");
    CHECK(!active.tracking(), "and P let go of tracking, as the core clears no flag on a set (W6f)");
    CHECK_EQ(properties.tracking, 0, "so no holder tracks");
    CHECK_EQ(properties.acquired, 3, "P's holder, B's, and the one P let go to");

    properties.activeSelection = "active's, selected";
    properties.activeChanged();
    CHECK(properties.shown == "bound's", "a selection in the active playlist leaves it B's: the core refreshes nothing");

    both(SelectionMoment::NewTrack);
    CHECK(properties.shown == "bound's", "a new track leaves it B's (K10)");
    CHECK_EQ(active.tracks, 1, "P didn't take tracking back");
    CHECK_EQ(bound.tracks, 0, "B didn't track");
    CHECK_EQ(bound.sets, 2, "it set its tracks again, the reclaim");
    CHECK_EQ(active.lets, 2, "P heard that set too");
    CHECK_EQ(properties.acquired, 3, "and acquired nothing, as its holder didn't track");

    properties.activeSelection = "active's, changed";
    properties.activeChanged();
    both(SelectionMoment::SelectionChanged);
    CHECK(properties.shown == "bound's", "the active playlist's selection changing leaves it B's");
    CHECK_EQ(bound.sets, 3, "B's own changing, first responder, sets it again");
    properties.activeChanged();
    CHECK(properties.shown == "bound's", "and so does a switch, with B first responder");

    focus(false);
    CHECK(properties.shown == "active's, changed", "P first responder: the active playlist's selection again (W6f)");
    CHECK_EQ(active.tracks, 2, "taken back once");
    CHECK_EQ(active.anew, 1, "on a holder acquired then");
    CHECK_EQ(properties.acquired, 4, "P's new one");
    properties.activeSelection = "active's, selected with P first responder";
    properties.activeChanged();
    CHECK(properties.shown == "active's, selected with P first responder", "the core follows the active playlist again");

    // Again, after B had the focus a second time: P's new holder tracks, so it lets go again and takes back again.
    focus(true);
    CHECK(properties.shown == "bound's", "B first responder again: its selection");
    CHECK_EQ(bound.sets, 4, "set at becoming it");
    CHECK(!active.tracking() && properties.tracking == 0, "P let go again");
    properties.activeSelection = "active's, changed again";
    properties.activeChanged();
    CHECK(properties.shown == "bound's", "a change in the active playlist leaves it B's again");
    focus(false);
    CHECK(properties.shown == "active's, changed again", "P first responder again: the active playlist's selection");
    CHECK_EQ(active.anew, 2, "on another new holder");

    both(SelectionMoment::SelectionChanged);
    CHECK_EQ(bound.sets, 4, "B's selection changing while not first responder sets nothing");
    CHECK_EQ(active.lets, 4, "so P heard no set");
    CHECK(properties.shown == "active's, changed again", "Properties still P's");

    both(SelectionMoment::NewTrack);
    CHECK_EQ(active.tracks, 4, "a new track with P first responder takes tracking back, as today");
    CHECK_EQ(active.anew, 2, "on its own holder, as today");
    CHECK_EQ(bound.tracks, 0, "B never tracked");
    CHECK_EQ(bound.sets, 4, "and set nothing at it");

    // B first responder, then another component's view: no SimPlaylist view is, so a new track takes tracking back on
    // the holder P let go to (D209's per-track reclaim), whose first call stores the selection.
    focus(true);
    CHECK(!active.tracking(), "P let go at B's set");
    boundFocused = false;
    activeFocused = false;
    properties.activeSelection = "active's, with neither first responder";
    both(SelectionMoment::NewTrack);
    CHECK(active.tracking() && properties.shown == "active's, with neither first responder",
          "a new track with no bound view first responder: tracking again, on P's own holder");
    CHECK_EQ(active.anew, 2, "not anew");
    CHECK_EQ(bound.sets, 5, "B set only at becoming first responder");
}

// The last bound panel goes while the panel on the active playlist stays (BC-F, D248; the host destroys one panel's
// controller and keeps the other's, whose detach() calls nothing). P let go of tracking at B's set, so no holder tracks
// and the core refreshes nothing. With no bound panel left, selectionScene() reads no view and passes only P's let-go on:
// P takes tracking back anew at its next selection change, or at its first responder, and Properties is the active
// playlist's again instead of keeping B's tracks until a switch, a new track or a load.
void testBoundPanelGone() {
    for (const bool byFirstResponder : {false, true}) {
        g_context = byFirstResponder ? "the bound panel gone, then P first responder" : "the bound panel gone, then a selection";
        FakeCore properties;
        PanelHolder active(properties, "-"), bound(properties, "bound's");
        bool boundExists = true, activeFocused = false, boundFocused = false;
        auto scene = [&](bool isBound) {
            if (!boundExists) return SelectionScene{false, false, false, false, active.letGo};
            return SelectionScene{isBound, isBound ? boundFocused : activeFocused, true, boundFocused,
                                  !isBound && active.letGo};
        };
        bound.afterSet = [&] { followSelection(SelectionMoment::BoundPanelSet, scene(false), active); };

        followSelection(SelectionMoment::Loaded, scene(false), active);
        followSelection(SelectionMoment::Loaded, scene(true), bound);
        followSelection(SelectionMoment::BecameFirstResponder, scene(true), bound);
        boundFocused = true;
        CHECK(properties.shown == "bound's" && !active.tracking() && active.letGo, "B's set, and P let go");

        // B's controller goes; P stays. Nothing is called at the detach.
        const int callsBefore = active.tracks + active.sets + active.lets;
        boundExists = false;
        boundFocused = false;
        CHECK_EQ(active.tracks + active.sets + active.lets, callsBefore, "the detach tells P's holder nothing");
        properties.activeSelection = "active's, after B went";
        properties.activeChanged();
        CHECK(properties.shown == "bound's", "no holder tracks, so the core's refresh leaves B's tracks there");

        if (byFirstResponder) {
            followSelection(SelectionMoment::BecameFirstResponder, scene(false), active);
            activeFocused = true;
        } else {
            followSelection(SelectionMoment::SelectionChanged, scene(false), active);
        }
        CHECK(active.tracking() && properties.shown == "active's, after B went",
              "P takes tracking back: the active playlist's selection again");
        CHECK_EQ(active.anew, 1, "on a holder acquired then, as the one it let go to may be any");
        CHECK(!active.letGo, "and the let-go is over");

        properties.activeSelection = "active's, selected later";
        properties.activeChanged();
        CHECK(properties.shown == "active's, selected later", "the core follows the active playlist again");
        followSelection(SelectionMoment::SelectionChanged, scene(false), active);
        followSelection(SelectionMoment::BecameFirstResponder, scene(false), active);
        CHECK_EQ(active.anew, 1, "then today's answers: nothing more at a selection change or first responder");
    }
}

}  // namespace

int main() {
    testTable();
    testNoBoundPanelIsToday();
    testBoundNeverTracks();
    testTwoPanels();
    testBoundPanelGone();
    TEST_MAIN_END();
}
