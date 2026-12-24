//
//  RolePanelPlanTests.cpp
//  foo_simplaylist_mac
//
//  A role panel's binding (p7-design W14, D211, D226, K4, K17): core/simplaylist/RolePanelPlan.h's table, what the panel's band says
//  and whether it asks the router for its playlist, for each mode and what was found; above all that mode 0 gives the
//  BrowsingOff placeholder ("Browsing is off" with [Turn On...] since U2-2; 2.0, with Browsing hidden, said "Browsing isn't
//  available yet" with no button, D250) and never an ensure; W17's "Playing from" for a Now Playing panel whose playlist plays,
//  and [Save] while the playlist found has tracks. Then Integration/PanelTargets.h's RoleTarget: it asks its find once
//  and keeps the answer until invalidate(), and a find in mode 0 answers none. Pure C++, compiled standalone; run by
//  Scripts/build.sh.
//

#include "simplaylist/RolePanelPlan.h"
#include "../src/Core/CoreNames.h"
#include "../src/Integration/PanelTargets.h"
#include "TestHarness.h"

#include <optional>
#include <string>

using namespace simplaylist;

namespace {

RolePanelFacts facts(bool applied, bool on, bool found, bool recorded) {
    RolePanelFacts f;
    f.routerApplied = applied;
    f.browsingOn = on;
    f.found = found;
    f.ownerRecorded = recorded;
    return f;
}

}  // namespace

int main() {
    g_context = "the binding table";
    struct Row {
        PanelRole role;
        RolePanelFacts facts;
        RoleBandState band;
        bool ensure;
        const char *what;
    };
    const Row rows[] = {
        // Before the router's start hop the mode isn't known: wait, ask nothing.
        {PanelRole::Browser, facts(false, false, false, false), RoleBandState::Waiting, false, "before the start hop"},
        {PanelRole::NowPlaying, facts(false, true, true, true), RoleBandState::Waiting, false,
         "before the start hop, whatever else says"},
        // Mode 0 (D226): the placeholder and no ensure, whatever the rest says.
        {PanelRole::Browser, facts(true, false, false, false), RoleBandState::BrowsingOff, false, "mode 0: placeholder"},
        {PanelRole::NowPlaying, facts(true, false, false, false), RoleBandState::BrowsingOff, false,
         "mode 0, Now Playing: placeholder"},
        {PanelRole::Browser, facts(true, false, true, true), RoleBandState::BrowsingOff, false,
         "mode 0 with a playlist and an owner: still the placeholder, no ensure"},
        {PanelRole::NowPlaying, facts(true, false, false, true), RoleBandState::BrowsingOff, false,
         "mode 0 with an owner recorded: no ensure"},
        // Mode 1, found: that playlist under its role.
        {PanelRole::Browser, facts(true, true, true, true), RoleBandState::Browser, false, "mode 1, found: Browser"},
        {PanelRole::NowPlaying, facts(true, true, true, false), RoleBandState::NowPlaying, false,
         "mode 1, found: Now Playing"},
        // Mode 1, none found, nothing ever recorded: the open is a need (D211), the band waits for it.
        {PanelRole::Browser, facts(true, true, false, false), RoleBandState::Waiting, true,
         "mode 1, none ever recorded: ensure"},
        {PanelRole::NowPlaying, facts(true, true, false, false), RoleBandState::Waiting, true,
         "mode 1, Now Playing, none ever recorded: ensure"},
        // Mode 1, the owner recorded and gone: removed, [Create], no ensure (a panel open never makes it again).
        {PanelRole::Browser, facts(true, true, false, true), RoleBandState::BrowserRemoved, false,
         "mode 1, the Browser removed: no ensure"},
        {PanelRole::NowPlaying, facts(true, true, false, true), RoleBandState::NowPlayingRemoved, false,
         "mode 1, Now Playing removed: no ensure"},
    };
    for (const Row &row : rows) {
        const RolePanelPlan plan = rolePanelPlan(row.role, row.facts);
        CHECK(plan.band == row.band, row.what);
        CHECK(plan.ensurePanelOpen == row.ensure, row.what);
    }

    g_context = "mode 0 never ensures";
    for (PanelRole role : {PanelRole::Browser, PanelRole::NowPlaying}) {
        for (int bits = 0; bits < 8; bits++) {
            const RolePanelPlan plan = rolePanelPlan(role, facts(true, false, bits & 1, bits & 2));
            CHECK(!plan.ensurePanelOpen, "no ensure in mode 0");
            CHECK(plan.band == RoleBandState::BrowsingOff, "the placeholder in mode 0");
            const RoleBandText said = roleBandText(plan.band, "");
            // U2-2: Browsing is offered, so the placeholder offers [Turn On...] (D226).
            CHECK(said.text == "Browsing is off" && said.button == kBandTurnOnTitle, "its text, with [Turn On...]");
        }
    }

    g_context = "W17: playing from, and save";
    {
        RolePanelFacts found = facts(true, true, true, true);
        found.hasTracks = true;
        RolePanelPlan plan = rolePanelPlan(PanelRole::NowPlaying, found);
        CHECK(plan.band == RoleBandState::NowPlaying && plan.save, "Now Playing with tracks, not playing: [Save]");
        found.playingHere = true;
        plan = rolePanelPlan(PanelRole::NowPlaying, found);
        CHECK(plan.band == RoleBandState::PlayingFrom, "Now Playing playing: Playing from (D224)");
        CHECK(plan.save && !plan.ensurePanelOpen, "with [Save], and no ensure");
        plan = rolePanelPlan(PanelRole::Browser, found);
        CHECK(plan.band == RoleBandState::Browser, "a Browser panel never reads Playing from (it never plays, D206)");
        CHECK(plan.save, "and saves with tracks");
        found.hasTracks = false;
        CHECK(!rolePanelPlan(PanelRole::Browser, found).save, "an empty Browser: no [Save]");
        CHECK(!rolePanelPlan(PanelRole::NowPlaying, found).save, "an empty Now Playing: none");
        CHECK(rolePanelPlan(PanelRole::NowPlaying, found).band == RoleBandState::PlayingFrom, "though it still plays");
    }
    for (PanelRole role : {PanelRole::Browser, PanelRole::NowPlaying}) {
        // Only a found playlist saves or plays: a stale fact from before (the controller reads them only when found)
        // never puts [Save] or Playing from on another state.
        for (int bits = 0; bits < 16; bits++) {
            RolePanelFacts f = facts(bits & 1, bits & 2, false, bits & 4);
            f.hasTracks = true;
            f.playingHere = bits & 8;
            const RolePanelPlan plan = rolePanelPlan(role, f);
            CHECK(!plan.save, "no [Save] without the playlist found");
            CHECK(plan.band != RoleBandState::PlayingFrom, "nor Playing from");
        }
    }

    g_context = "states by role";
    CHECK(roleBandFound(PanelRole::Browser) == RoleBandState::Browser, "Browser found");
    CHECK(roleBandFound(PanelRole::NowPlaying) == RoleBandState::NowPlaying, "Now Playing found");
    CHECK(roleBandRemoved(PanelRole::Browser) == RoleBandState::BrowserRemoved, "Browser removed");
    CHECK(roleBandRemoved(PanelRole::NowPlaying) == RoleBandState::NowPlayingRemoved, "Now Playing removed");

    g_context = "RoleTarget";
    {
        const std::optional<PlaylistRef> a = PlaylistRef::parse("4FA6D2C1-0B3E-4C5D-8E7F-112233445566");
        const std::optional<PlaylistRef> b = PlaylistRef::parse("0A1B2C3D-4E5F-6071-8293-A4B5C6D7E8F9");
        CHECK(a && b, "the test's GUIDs parse");
        int finds = 0;
        bool on = false;
        std::optional<PlaylistRef> owner = a;
        // As the controller's find: none in mode 0 with nothing read, else the owner.
        RoleTarget target([&]() -> std::optional<PlaylistRef> {
            if (!on) return std::nullopt;
            finds++;
            return owner;
        });
        PlaylistTarget &asTarget = target;
        CHECK(!asTarget.resolve().has_value(), "mode 0: none");
        CHECK_EQ(finds, 0, "and nothing read");
        on = true;
        CHECK(!asTarget.resolve().has_value(), "kept until invalidated: still none after the mode changed");
        target.invalidate();
        CHECK(asTarget.resolve() == a, "invalidated (K4's event): the owner");
        CHECK_EQ(finds, 1, "one find");
        CHECK(asTarget.resolve() == a && asTarget.resolve() == a, "asked again: the same");
        CHECK_EQ(finds, 1, "and no more finds: a flush or an open reads the kept answer");
        owner = b;
        target.invalidate();
        CHECK(asTarget.resolve() == b, "a playlist set change (re-link, re-create): the new one");
        CHECK_EQ(finds, 2, "one find more");
        owner = std::nullopt;
        target.invalidate();
        CHECK(!asTarget.resolve().has_value(), "the owner removed: none");
        on = false;
        target.invalidate();
        CHECK(!asTarget.resolve().has_value(), "mode 0 again: none");
        CHECK_EQ(finds, 3, "with nothing read");
        RoleTarget empty(nullptr);
        CHECK(!empty.resolve().has_value(), "no find: none");
    }

    TEST_MAIN_END();
}
