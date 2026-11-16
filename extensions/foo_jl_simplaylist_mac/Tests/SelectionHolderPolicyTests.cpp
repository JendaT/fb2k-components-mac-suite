//
//  SelectionHolderPolicyTests.cpp
//  foo_simplaylist_mac
//
//  What a panel tells its selection holder (Core/SelectionHolderPolicy.h; D209, K10), over a fake holder that logs each
//  call: a table of moments and scenes, with K10's new-track rows; every scene with no bound panel against today's calls;
//  every bound scene for no tracking; and two panels, one on the active playlist and one bound, through a run of focus
//  changes and new tracks against a fake Properties, where a set ends tracking as the SDK says (ui.h). Pure C++,
//  compiled standalone; run by Scripts/build.sh.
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
    {"active beside bound: tracking taken back at first responder", SelectionMoment::BecameFirstResponder,
     kActiveBesideBound, "track"},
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

// Selection Properties as the SDK keeps it (ui.h): tracking shows the active playlist's selection until a set on any
// holder ends it; a set shows what it set.
struct FakeProperties {
    bool tracking = false;
    std::string shown = "nothing";
    std::string activeSelection = "active's";
};

class PanelHolder : public SelectionHolderPort {
public:
    PanelHolder(FakeProperties &properties, std::string own) : m_properties(properties), m_own(std::move(own)) {}
    void trackPlaylistSelection() override {
        m_properties.tracking = true;
        m_properties.shown = m_properties.activeSelection;
        tracks++;
    }
    void setOwnSelection() override {
        m_properties.tracking = false;
        m_properties.shown = m_own;
        sets++;
    }
    int tracks = 0;
    int sets = 0;

private:
    FakeProperties &m_properties;
    std::string m_own;
};

// A panel on the active playlist (P) and one bound (B), in one window, through what a user does: Properties follows
// whichever view is first responder, a new track takes nothing from a first responder, and the active playlist's
// selection changing reaches Properties only through tracking.
void testTwoPanels() {
    g_context = "two panels";
    FakeProperties properties;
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
    CHECK(properties.tracking && properties.shown == "active's", "at load the active playlist's selection, tracked");
    CHECK_EQ(bound.tracks + bound.sets, 0, "the bound panel told its holder nothing");

    focus(true);
    CHECK(!properties.tracking && properties.shown == "bound's", "B first responder: its selection");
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
    CHECK(properties.tracking && properties.shown == "active's, changed", "P first responder: tracking again");
    CHECK_EQ(active.tracks, 2, "taken back once");

    both(SelectionMoment::SelectionChanged);
    CHECK_EQ(bound.sets, 3, "B's selection changing while not first responder sets nothing");
    CHECK(properties.shown == "active's, changed", "Properties still P's");

    both(SelectionMoment::NewTrack);
    CHECK_EQ(active.tracks, 3, "a new track with P first responder takes tracking back, as today");
    CHECK_EQ(bound.tracks, 0, "B never tracked");
    CHECK_EQ(bound.sets, 3, "and set nothing at it");
}

}  // namespace

int main() {
    testTable();
    testNoBoundPanelIsToday();
    testBoundNeverTracks();
    testTwoPanels();
    TEST_MAIN_END();
}
