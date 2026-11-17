//
//  SelectionHolderPolicyTests.cpp
//  foo_simplaylist_mac
//
//  What a panel tells its selection holder (Core/SelectionHolderPolicy.h; D209, K10), over a fake holder that logs each
//  call: a table of moments and scenes, with K10's new-track rows; every scene with no bound panel against today's calls;
//  every bound scene for no tracking; and two panels, one on the active playlist and one bound, through a run of focus
//  changes and new tracks against a fake core that keeps Properties as the core 2.26 does (W6f): a tracking flag on each
//  holder, a second tracking call on a flagged holder doing nothing, and a set clearing no flag. Pure C++, compiled
//  standalone; run by Scripts/build.sh.
//

#include "../src/Core/SelectionHolderPolicy.h"
#include "TestHarness.h"

#include <string>

using simplaylist::followSelection;
using simplaylist::SelectionHolderPort;
using simplaylist::SelectionMoment;
using simplaylist::SelectionScene;

namespace {

// The holder: what it was told, one word a call.
class FakeHolder : public SelectionHolderPort {
public:
    std::string log;
    void trackPlaylistSelection() override { log += log.empty() ? "track" : " track"; }
    void trackPlaylistSelectionAnew() override { log += log.empty() ? "track anew" : " track anew"; }
    void setOwnSelection() override { log += log.empty() ? "set" : " set"; }
};

const SelectionMoment kMoments[] = {SelectionMoment::Loaded, SelectionMoment::ActiveOpened, SelectionMoment::NewTrack,
                                    SelectionMoment::BecameFirstResponder, SelectionMoment::SelectionChanged};

const char *momentName(SelectionMoment moment) {
    switch (moment) {
        case SelectionMoment::Loaded: return "loaded";
        case SelectionMoment::ActiveOpened: return "active opened";
        case SelectionMoment::NewTrack: return "new track";
        case SelectionMoment::BecameFirstResponder: return "became first responder";
        case SelectionMoment::SelectionChanged: return "selection changed";
    }
    return "?";
}

std::string callsAt(SelectionMoment moment, const SelectionScene &scene) {
    FakeHolder holder;
    followSelection(moment, scene, holder);
    return holder.log;
}

// bound, firstResponder, boundPanels, boundFirstResponder.
constexpr SelectionScene kClassic{false, false, false, false};
constexpr SelectionScene kClassicFocused{false, true, false, false};
constexpr SelectionScene kActiveBesideBound{false, false, true, false};
constexpr SelectionScene kActiveFocusedBesideBound{false, true, true, false};
constexpr SelectionScene kActiveBesideFocusedBound{false, false, true, true};
constexpr SelectionScene kBound{true, false, true, false};
constexpr SelectionScene kBoundBesideFocusedBound{true, false, true, true};
constexpr SelectionScene kBoundFocused{true, true, true, true};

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
};

void testTable() {
    for (const Row &row : kRows) {
        g_context = row.what;
        CHECK(callsAt(row.moment, row.scene) == row.calls, "the holder's calls");
    }
}

// Every scene with no bound panel, first responder or not, gets today's calls: tracking at load, switch and new track,
// nothing else.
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
// one; set_playlist_selection_tracking on a holder with its flag clear sets it and stores the active playlist's
// selection, and on one with its flag set does nothing; set_selection stores what it sets and clears no flag. What the
// core's own playlist callback does on later events while a holder tracks isn't modelled (the sandbox's mixed run showed
// no refresh after a selection change in a bound playlist, docs/DEVLOG.md): here the active playlist's selection reaches
// Properties only through a tracking call.
struct FakeCore {
    std::string shown = "nothing";
    std::string activeSelection = "active's";
    int acquired = 0;
};

// A panel's holder in the fake core: acquired at its first call, and again for a take-back anew.
class PanelHolder : public SelectionHolderPort {
public:
    PanelHolder(FakeCore &core, std::string own) : m_core(core), m_own(std::move(own)) {}
    void trackPlaylistSelection() override {
        tracks++;
        acquireOnce();
        track();
    }
    void trackPlaylistSelectionAnew() override {
        tracks++;
        anew++;
        // The new holder, flag clear, takes the old one's place after its call.
        m_core.acquired++;
        m_held = true;
        m_tracking = false;
        track();
    }
    void setOwnSelection() override {
        sets++;
        acquireOnce();
        m_core.shown = m_own;
    }
    bool tracking() const { return m_tracking; }
    int tracks = 0;
    int anew = 0;
    int sets = 0;

private:
    void acquireOnce() {
        if (m_held) return;
        m_held = true;
        m_core.acquired++;
    }
    void track() {
        if (m_tracking) return;  // the core returns at once: nothing stored
        m_tracking = true;
        m_core.shown = m_core.activeSelection;
    }
    FakeCore &m_core;
    std::string m_own;
    bool m_held = false;
    bool m_tracking = false;
};

// A panel on the active playlist (P) and one bound (B), in one window, through what a user does: Properties follows
// whichever view is first responder, a new track takes nothing from a first responder, and the active playlist's
// selection changing reaches Properties only through tracking.
void testTwoPanels() {
    g_context = "two panels";
    FakeCore properties;
    PanelHolder active(properties, "-"), bound(properties, "bound's");
    bool activeFocused = false, boundFocused = false;
    auto scene = [&](bool isBound) {
        return SelectionScene{isBound, isBound ? boundFocused : activeFocused, true, boundFocused};
    };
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

    focus(true);
    CHECK(properties.shown == "bound's", "B first responder: its selection");
    CHECK(active.tracking(), "and P's holder still tracks, as the core clears no flag on a set");
    CHECK_EQ(bound.sets, 1, "set once");

    both(SelectionMoment::NewTrack);
    CHECK(properties.shown == "bound's", "a new track leaves it B's (K10)");
    CHECK_EQ(active.tracks, 1, "P didn't take tracking back");
    CHECK_EQ(bound.tracks, 0, "B didn't track");
    CHECK_EQ(bound.sets, 2, "it set its tracks again, the reclaim");

    properties.activeSelection = "active's, changed";
    both(SelectionMoment::SelectionChanged);
    CHECK(properties.shown == "bound's", "the active playlist's selection changing leaves it B's");
    CHECK_EQ(bound.sets, 3, "B's own changing, first responder, sets it again");

    focus(false);
    CHECK(properties.shown == "active's, changed", "P first responder: the active playlist's selection again (W6f)");
    CHECK_EQ(active.tracks, 2, "taken back once");
    CHECK_EQ(active.anew, 1, "on a holder acquired then, as a second call on its own would do nothing");
    CHECK_EQ(properties.acquired, 3, "P's holder, B's, and P's new one");

    // Again, after B had the focus a second time: P's new holder tracks, so the take-back needs another one.
    focus(true);
    CHECK(properties.shown == "bound's", "B first responder again: its selection");
    CHECK_EQ(bound.sets, 4, "set at becoming it");
    properties.activeSelection = "active's, changed again";
    focus(false);
    CHECK(properties.shown == "active's, changed again", "P first responder again: the active playlist's selection");
    CHECK_EQ(active.anew, 2, "on another new holder");

    both(SelectionMoment::SelectionChanged);
    CHECK_EQ(bound.sets, 4, "B's selection changing while not first responder sets nothing");
    CHECK(properties.shown == "active's, changed again", "Properties still P's");

    both(SelectionMoment::NewTrack);
    CHECK_EQ(active.tracks, 4, "a new track with P first responder takes tracking back, as today");
    CHECK_EQ(active.anew, 2, "on its own holder, as today");
    CHECK_EQ(bound.tracks, 0, "B never tracked");
    CHECK_EQ(bound.sets, 4, "and set nothing at it");
}

}  // namespace

int main() {
    testTable();
    testNoBoundPanelIsToday();
    testBoundNeverTracks();
    testTwoPanels();
    TEST_MAIN_END();
}
