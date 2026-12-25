//
//  SimPlaylistController+Binding.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+Binding.h.
//

#import "SimPlaylistController+Binding.h"
#import "SimPlaylistController+HeaderSort.h"
#import "SimPlaylistController+Private.h"
#import "SimPlaylistController+Styles.h"
#import "SimPlaylistMenuSearch.h"
#import "SimPlaylistBehaviorPreferences.h"
#import "SimPlaylistRoleBand.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../fb2k_sdk.h"
#import "../Core/SimPlaylistNotifications.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/RoleBandText.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/RolePanelPlan.h"
#include "../Core/CoreNames.h"
#include "../Core/ShutdownGate.h"
#include "simplaylist/PanelTargets.h"
#include "../Integration/PlayRouterService.h"
#include "../Integration/SdkPlaylistHost.h"

#include <optional>
#include <string>

// How long the band says "Saved as ..." after [Save] (W17).
static const int64_t kBandNoteSeconds = 3;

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
    const simplaylist::RoleBandState state = name ? simplaylist::RoleBandState::Name : simplaylist::RoleBandState::NotFound;
    _bandState = state;
    const simplaylist::RoleBandText said = simplaylist::roleBandText(state, name ? *name : std::string());
    // A name that isn't UTF-8 would give nil: the band then reads empty rather than keep another playlist's name.
    _band.text = [NSString stringWithUTF8String:said.text.c_str()] ?: @"";
}

- (void)handlePlaylistRenamed:(const simplaylist::PlaylistRef &)ref {
    if (!_band || _session->current() != ref) return;
    [self refreshBand];
}

#pragma mark - Role panels (W14)

// The number the host has for the playlist on screen, SIZE_MAX for none or gone.
- (t_size)bandPlaylistIndex {
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    return current ? _host->indexOf(*current) : SIZE_MAX;
}

// What the role panel shows and does now (core/simplaylist/RolePanelPlan.h), each fact read only when the ones before ask for it: in
// mode 0 nothing but the router's cached mode is read (D226, 3.12). With its playlist found, W17's two reads of the
// playlist on screen: its count, and for Now Playing where the playing item is.
- (simplaylist::RolePanelPlan)rolePanelPlan {
    simplaylist::RolePanelFacts facts;
    facts.routerApplied = simplaylist::routerApplied();
    if (facts.routerApplied) facts.browsingOn = simplaylist::browsingOn();
    if (facts.browsingOn) facts.found = _roleTarget->resolve().has_value();
    if (facts.browsingOn && !facts.found) facts.ownerRecorded = simplaylist::roleOwnerRecorded(_panelRole);
    const t_size index = facts.found ? [self bandPlaylistIndex] : SIZE_MAX;
    if (index != SIZE_MAX) {
        auto manager = playlist_manager::get();
        facts.hasTracks = manager->playlist_get_item_count(index) > 0;
        if (_panelRole == simplaylist::PanelRole::NowPlaying) {
            t_size playingPlaylist = SIZE_MAX, playingItem = SIZE_MAX;
            facts.playingHere =
                manager->get_playing_item_location(&playingPlaylist, &playingItem) && playingPlaylist == index;
        }
    }
    return simplaylist::rolePanelPlan(_panelRole, facts);
}

// The band of a role panel: its state, the label of the list on screen while the playlist still holds it (K18: plain
// "Browser" or "Now Playing" once it holds another, and "Now Playing" rather than "Playing from" while it plays), and the
// state's button, [Save] while the playlist has tracks (W17). For 3 s after a Save the note "Saved as ..." in its place,
// while the band would still offer [Save]; a state that wouldn't drops the note.
- (void)refreshRoleBand {
    // W18b: the band's whole read, with how many order hashes it made (band_hash, the probe's count).
    SPL_BEGIN(band);
#if SIMPLAYLIST_PROBE
    const unsigned hashesBefore = simplaylist::routerProbeCounts().bandHashes;
#endif
    const simplaylist::RolePanelPlan plan = [self rolePanelPlan];
    const bool holdsList = simplaylist::roleBandSaves(plan.band);
    std::string label;
    if (holdsList) {
        const t_size index = [self bandPlaylistIndex];
        if (index != SIZE_MAX) label = simplaylist::heldOriginLabel(index);
    }
    simplaylist::RoleBandState state = plan.band;
    if (!holdsList) _bandNote.clear();
    if (!_bandNote.empty()) {
        state = simplaylist::RoleBandState::Saved;
        label = _bandNote;
    }
    const simplaylist::RoleBandText said = simplaylist::roleBandText(state, label, plan.save);
    // A label that isn't UTF-8 would give nil: the band then reads the plain role name rather than keep another list's.
    NSString *text = [NSString stringWithUTF8String:said.text.c_str()];
    if (!text) text = [NSString stringWithUTF8String:simplaylist::roleBandText(state, "", plan.save).text.c_str()];
    _band.text = text ?: @"";
    // Unset at the first refresh, so the button is set then, whatever the state (as it was: no role state is Name, the
    // zero the ivar held before BC-F).
    if (_bandState != state || said.button.empty() != _band.button.hidden) {
        [self setRoleBandButton:said.button forState:state];
    }
    _bandState = state;
#if SIMPLAYLIST_PROBE
    const t_size shownIndex = [self bandPlaylistIndex];
    const t_size shownCount = shownIndex != SIZE_MAX ? playlist_manager::get()->playlist_get_item_count(shownIndex) : 0;
    SPL_END(band, (int32_t)(simplaylist::routerProbeCounts().bandHashes - hashesBefore), label.empty() ? 0 : 1,
            (int32_t)shownCount);
#endif
}

// [Turn On...] opens Preferences' Behavior page, where the switch is (D226, S47), only while Browsing is offered: with
// it hidden (D250) the mode-0 band has no button (core/simplaylist/RoleBandText.h); [Create] asks the router for the role's
// playlist as the user's own request (ensure, UserAsked), which makes one whether or not one was recorded before;
// [Save] copies the playlist into a new one (W17).
- (void)setRoleBandButton:(const std::string &)title forState:(simplaylist::RoleBandState)state {
    if (title.empty()) {
        [_band setButtonTitle:nil action:nil];
        return;
    }
    __weak typeof(self) weakSelf = self;
    void (^action)(void) = nil;
    if (state == simplaylist::RoleBandState::BrowsingOff) {
        if (simplaylist::kBrowsingOffered) {
            action = ^{
                SimPlaylistShowBehaviorPage();
            };
        }
    } else if (simplaylist::roleBandSaves(state)) {
        action = ^{
            typeof(self) strongSelf = weakSelf;
            if (strongSelf) [strongSelf saveRolePlaylist];
        };
    } else {
        action = ^{
            typeof(self) strongSelf = weakSelf;
            if (strongSelf) [strongSelf createRolePlaylist];
        };
    }
    [_band setButtonTitle:@(title.c_str()) action:action];
    if (simplaylist::roleBandSaves(state)) _band.buttonToolTip = @(simplaylist::kBandSaveToolTip);
}

// [Save] (W17, D224): the playlist on screen into a new playlist at the end, named after the label the band shows, or
// "Browser copy" or "Now Playing copy" with none (core/simplaylist/RoleBandText.h, roleSaveName); untagged and never activated (the
// router's save). Then "Saved as ..." for 3 s. Nothing in mode 0, or once the band no longer offers it.
- (void)saveRolePlaylist {
    if (!_roleTarget || !_band || simplaylist::hostIsShuttingDown()) return;
    const simplaylist::RolePanelPlan plan = [self rolePanelPlan];
    if (!plan.save) return;
    const t_size index = [self bandPlaylistIndex];
    if (index == SIZE_MAX) return;
    const std::string name = simplaylist::roleSaveName(plan.band, simplaylist::heldOriginLabel(index));
    if (!simplaylist::saveRolePlaylistAt(index, name)) return;
    _bandNote = name;
    const unsigned serial = ++_bandNoteSerial;
    [self refreshBand];
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kBandNoteSeconds * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_bandNoteSerial != serial || simplaylist::hostIsShuttingDown()) return;
        strongSelf->_bandNote.clear();
        [strongSelf refreshBand];
    });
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
    if (_session->openIfDifferent()) [self noteOpened];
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
// core/simplaylist/RolePanelPlan.h). Two role panels of one role ask in turn: the second finds what the first made.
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

- (void)refreshBandForPlayback {
    if (!_roleTarget || _panelRole != simplaylist::PanelRole::NowPlaying) return;
    [self refreshBand];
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

- (BOOL)isVisibleBrowserPanel {
    return _hostParams.bind == simplaylist::PanelBindKind::Browser && [self isOnScreen];
}

- (BOOL)isOnScreen {
    if (!self.isViewLoaded) return NO;
    NSView *view = self.view;
    // As SimPlaylistMenuSearch.h's searchFieldOwnerShowsIn: a pane collapsed to no size doesn't count.
    return view.window != nil && view.window.isVisible && !view.isHiddenOrHasHiddenAncestor &&
           simplaylist::viewHasVisibleArea(view);
}

@end

BOOL SimPlaylistVisibleBrowserPanelExists(void) {
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        if ([controller isVisibleBrowserPanel]) return YES;
    }
    return NO;
}

BOOL SimPlaylistBrowserOnScreen(void) {
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        if ([controller isVisibleBrowserPanel] || ([controller isOnScreen] && [controller showsBrowserPlaylist])) return YES;
    }
    return NO;
}

BOOL SimPlaylistViewIsInBrowserPanel(NSView *view) {
    if (!view) return NO;
    for (SimPlaylistController *controller in SimPlaylistCallbackManager_controllers()) {
        if (controller.isViewLoaded && [view isDescendantOf:controller.view]) return [controller showsBrowserPlaylist];
    }
    return NO;
}
