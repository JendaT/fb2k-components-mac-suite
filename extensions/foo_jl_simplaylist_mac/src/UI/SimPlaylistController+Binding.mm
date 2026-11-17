//
//  SimPlaylistController+Binding.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+Binding.h.
//

#import "SimPlaylistController+Binding.h"
#import "SimPlaylistController+Private.h"
#import "SimPlaylistPreferences.h"
#import "SimPlaylistRoleBand.h"
#include "../fb2k_sdk.h"
#import "../Core/SimPlaylistNotifications.h"
#include "../Core/PlaylistViewportSession.h"
#include "../Core/RoleBandText.h"
#include "../Core/RolePanelPlan.h"
#include "../Core/ShutdownGate.h"
#include "../Integration/PanelTargets.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SdkPlaylistHost.h"

#include <optional>
#include <string>

@implementation SimPlaylistController (Binding)

- (void)refreshBand {
    if (!_band) return;
    if (_roleTarget) {
        [self refreshRoleBand];
        return;
    }
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    std::optional<std::string> name;
    if (current) {
        const t_size index = _host->indexOf(*current);
        pfc::string8 read;
        if (index != SIZE_MAX && playlist_manager::get()->playlist_get_name(index, read)) name = std::string(read.c_str());
    }
    _bandState = name ? simplaylist::RoleBandState::Name : simplaylist::RoleBandState::NotFound;
    const simplaylist::RoleBandText said = simplaylist::roleBandText(_bandState, name ? *name : std::string());
    // A name that isn't UTF-8 would give nil: the band then reads empty rather than keep another playlist's name.
    _band.text = [NSString stringWithUTF8String:said.text.c_str()] ?: @"";
}

- (void)handlePlaylistRenamed:(const simplaylist::PlaylistRef &)ref {
    if (!_band || _session->current() != ref) return;
    [self refreshBand];
}

#pragma mark - Role panels (W14)

// What the role panel shows and does now (Core/RolePanelPlan.h), each fact read only when the ones before ask for it: in
// mode 0 nothing but the router's cached mode is read (D226, 3.12).
- (simplaylist::RolePanelPlan)rolePanelPlan {
    simplaylist::RolePanelFacts facts;
    facts.routerApplied = simplaylist::routerApplied();
    if (facts.routerApplied) facts.browsingOn = simplaylist::browsingOn();
    if (facts.browsingOn) facts.found = _roleTarget->resolve().has_value();
    if (facts.browsingOn && !facts.found) facts.ownerRecorded = simplaylist::roleOwnerRecorded(_panelRole);
    return simplaylist::rolePanelPlan(_panelRole, facts);
}

// The band of a role panel: its state, the label of the list on screen while the playlist still holds it (K18: plain
// "Browser" or "Now Playing" once it holds another), and the state's button.
- (void)refreshRoleBand {
    const simplaylist::RolePanelPlan plan = [self rolePanelPlan];
    std::string label;
    if (plan.band == simplaylist::RoleBandState::Browser || plan.band == simplaylist::RoleBandState::NowPlaying) {
        const std::optional<simplaylist::PlaylistRef> &current = _session->current();
        const t_size index = current ? _host->indexOf(*current) : SIZE_MAX;
        if (index != SIZE_MAX) label = simplaylist::heldOriginLabel(index);
    }
    const simplaylist::RoleBandText said = simplaylist::roleBandText(plan.band, label);
    // A label that isn't UTF-8 would give nil: the band then reads the plain role name rather than keep another list's.
    NSString *text = [NSString stringWithUTF8String:said.text.c_str()];
    if (!text) text = [NSString stringWithUTF8String:simplaylist::roleBandText(plan.band, "").text.c_str()];
    _band.text = text ?: @"";
    if (plan.band != _bandState || said.button.empty() != _band.button.hidden) {
        [self setRoleBandButton:said.button forState:plan.band];
    }
    _bandState = plan.band;
}

// [Turn On...] opens SimPlaylist's Preferences, where the switch is (D226); [Create] asks the router for the role's
// playlist as the user's own request (ensure, UserAsked), which makes one whether or not one was recorded before.
- (void)setRoleBandButton:(const std::string &)title forState:(simplaylist::RoleBandState)state {
    if (title.empty()) {
        [_band setButtonTitle:nil action:nil];
        return;
    }
    __weak typeof(self) weakSelf = self;
    void (^action)(void) = nil;
    if (state == simplaylist::RoleBandState::BrowsingOff) {
        action = ^{
            SimPlaylistShowPreferencesPage();
        };
    } else {
        action = ^{
            typeof(self) strongSelf = weakSelf;
            if (strongSelf) [strongSelf createRolePlaylist];
        };
    }
    [_band setButtonTitle:@(title.c_str()) action:action];
}

- (void)createRolePlaylist {
    if (!_roleTarget || simplaylist::hostIsShuttingDown()) return;
    simplaylist::ensureRole(_panelRole, simplaylist::RoleEnsure::UserAsked);
    [self roleTargetChanged];
}

// The target asks again, the session opens what it names if that's another playlist (an open reaches showing(), which
// reads the band), and the band reads again in case the playlist stayed and only the state moved.
- (void)roleTargetChanged {
    _roleTarget->invalidate();
    _session->openIfDifferent();
    [self refreshBand];
}

- (void)roleBindWillLoad {
    if (!_roleTarget) return;
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleBrowsingChanged:)
                                                 name:SimPlaylistBrowsingChangedNotification
                                               object:nil];
}

- (void)roleBindDidLoad {
    if (!_roleTarget) return;
    [self scheduleRoleEnsure];
}

// K4: the router has applied the mode (its start hop, or a change), on main. Every role panel asks for its playlist
// again and reads its band, then one hop later makes it where D211 allows (K17).
- (void)handleBrowsingChanged:(NSNotification *)notification {
    if (!_roleTarget || simplaylist::hostIsShuttingDown()) return;
    [self roleTargetChanged];
    [self scheduleRoleEnsure];
}

// One main-queue hop: outside the open that -loadView ran and outside the router's apply that posted the event, so the
// playlist's making and its callbacks never run inside either (K17).
- (void)scheduleRoleEnsure {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf) [strongSelf ensureRolePlaylistForPanelOpen];
    });
}

// The panel's open is a need for its playlist only in mode 1, with none found and no owner ever recorded (D211,
// Core/RolePanelPlan.h). Two role panels of one role ask in turn: the second finds what the first made.
- (void)ensureRolePlaylistForPanelOpen {
    if (!_roleTarget || simplaylist::hostIsShuttingDown()) return;
    _roleTarget->invalidate();
    if (![self rolePanelPlan].ensurePanelOpen) return;
    simplaylist::ensureRole(_panelRole, simplaylist::RoleEnsure::PanelOpen);
    [self roleTargetChanged];
}

- (void)roleTargetInvalidate {
    if (_roleTarget) _roleTarget->invalidate();
}

- (void)refreshRoleBandForChanges:(const simplaylist::PlaylistChanges &)changes {
    if (!_roleTarget || !_band) return;
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    if (!current) return;
    for (const simplaylist::PlaylistDelta &delta : changes.deltas) {
        if (delta.ref == *current) {
            [self refreshBand];
            return;
        }
    }
}

@end
