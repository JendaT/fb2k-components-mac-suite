//
//  SimPlaylistController+Styles.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+Styles.h.
//

#import "SimPlaylistController+Styles.h"
#import "SimPlaylistController+Private.h"
#import "SimPlaylistColumnsController.h"
#import "SimPlaylistView.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/PlaylistChangeFlush.h"
#include "simplaylist/PlaylistDelta.h"
#include "simplaylist/PlaylistRef.h"
#import "../Core/SimPlaylistNotifications.h"
#include "simplaylist/WelcomeSheetPolicy.h"
#include "../Core/CoreNames.h"
#include "../Integration/SimPlaylistSettingsLoader.h"

#include <vector>

namespace {

// The column header's height above the list under any settings, for the pin's re-base across styles: a callable for
// StylePreview's steps, used at once.
auto headerTopOf(SimPlaylistController *controller) {
    return [controller](const simplaylist::SimPlaylistSettings &settings) -> double {
        return [controller columnHeaderTopFor:settings];
    };
}

// Where a track is on screen in the view, as -offsetOfPlaylistIndex:offset: reads it, none with no row: for the welcome
// sheet's pin (StylePreview's landed and pinHolds, D313), used at once.
auto trackOffsetOf(SimPlaylistView *view) {
    return [view](size_t index) -> std::optional<double> {
        double offset = 0;
        if (![view offsetOfPlaylistIndex:(NSInteger)index offset:&offset]) return std::nullopt;
        return offset;
    };
}

}  // namespace

@implementation SimPlaylistController (Styles)

// The settings as stored, as Preferences' controls read them: what every panel shows once it has applied the last
// SettingsChanged, and what a choice is stored over. A preview under way isn't stored, so the check mark stays on what is.
// With jl_style, its style in place of the stored one (D221), as this panel shows it; without one, the style the kind of
// the playlist on screen pins (display-profiles design A.3, -panelStoredSettings).
- (simplaylist::SimPlaylistSettings)styleMenuCurrentSettings {
    return [self panelStoredSettings];
}

// jl_style's display style (core/simplaylist/PanelHostParams.h), -1 for none.
- (NSInteger)styleMenuLayoutStyle {
    return _hostParams.style ? (NSInteger)*_hostParams.style : -1;
}

// The kind whose style the menu sets (display-profiles design A.5): the playlist on screen's, as -styleMenuCurrentSettings
// resolved it just before; nil on Main and with jl_style.
- (NSString *)styleMenuKindTitle {
    if (!simplaylist::menuSetsKindStyle(_kindPin)) return nil;
    const char *title = simplaylist::kindTitle(_kindPin.kind);
    return title ? @(title) : nil;
}

- (BOOL)styleMenuKindFollowsPlaylists {
    return simplaylist::menuFollowsPlaylists(_kindPin);
}

// What "Same as Playlists" shows (answer 4): display_style as stored, the ordinary style. None for any other choice, which
// needs no read.
- (std::optional<simplaylist::DisplayStyle>)styleMenuOrdinaryStyleFor:(NSInteger)choice {
    if (choice != simplaylist::kStyleChoiceSameAsPlaylists) return std::nullopt;
    return simplaylist::loadDisplayStyle();
}

// Shown at once, then stored through the config path Preferences writes with, then SettingsChanged, as Preferences'
// Header Display does: every panel loads the settings again and applies what differs. This panel already shows the
// choice, around the preview's pin, so it finds nothing (its load keeps the choice over what's stored until the session
// ends below, and that is what's now stored). With no preview under way (a menu whose opening this didn't hear), the load
// applies it here too, at the capture, as any settings change. A style or an option is a kLayout change, so no panel
// detects again (DisplayStyle.h). Choosing what's checked stores the same values, and no panel finds a difference.
// With jl_style (D221) there is never a preview: a choice of that style's options stores the option alone, so the stored
// style the other panels show stays, and every panel applies it from the load; another style's stores nothing. While the
// welcome sheet previews here (D310) the commit is no step of its session: the choice is stored and posted, and the load
// keeps the sheet's look over it until the sheet ends.
// On a panel showing a linked playlist or the search view (display-profiles design A.5) the style goes to that kind's key
// and the option to its global key, so Main's display_style and the other kind stay; "Same as Playlists" stores -1 in the
// kind's key alone, and the panel goes back to display_style (core/simplaylist/KindStyle.h's panelChoiceKeyWrites).
- (void)styleMenuCommitChoice:(NSInteger)choice {
    if (choice < 0 || choice > (NSInteger)simplaylist::kStyleChoiceSameAsPlaylists) return;
    const simplaylist::SimPlaylistSettings stored = [self panelStoredSettings];
    const std::vector<simplaylist::DisplayStyleKeyWrite> writes =
        simplaylist::panelChoiceKeyWrites((long)choice, _hostParams.style, _kindPin.kind);
    if (writes.empty()) return;
    const std::optional<simplaylist::StylePreviewStep> step =
        _stylePreview.commit(stored, (long)choice, headerTopOf(self), [self styleMenuOrdinaryStyleFor:choice]);
    if (step) [self applyStylePreviewStep:*step kind:simplaylist::StylePreviewKind::Commit choice:choice];
    for (const simplaylist::DisplayStyleKeyWrite &write : writes) {
        simplaylist::storeDisplayStyleKeyWrite(write);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
    if (step) {
        // A switch made by Preferences next, or chosen from a menu that names no track in view, with no scroll between,
        // re-bases from the item the preview kept (D190), which is the held pin when the session began with it. Not after
        // a switch to another playlist while the menu was open: there the pin's index names another track.
        _styleSwitchPin.holdCommitted(_stylePreview.pin(), [self viewportMark], [self stylePreviewInSamePlaylist]);
        _stylePreview.end();
        [_columnsController releaseColumnWidthsForPreview];
    }
}

// The album colors toggle (P13 S1): stored through the config path Preferences' checkbox writes with, then
// SettingsChanged. Every panel loads the settings again and applies what differs, a redraw; the art cache hears it too
// and, on the way on, reloads the covers with their washes (AlbumArtCache.h). No style changes, so a preview under way
// is left as it is; the close's revert finds the settings as now stored.
- (void)styleMenuSetAlbumColors:(BOOL)on {
    simplaylist::storeAlbumColors(on);
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}

#pragma mark - The live preview

// A menu opened: a session begins, pinned where the menu that holds it says (_stylePinFrom), with the columns' widths held
// as they are (a step back at their room puts them back), or the one under way, a submenu closed and opened again,
// carries on as it is. None with jl_style (D221), whose menu asks for none either: the steps would go by the stored style,
// and with no session every other step of the preview does nothing. None either while the welcome sheet's session is
// under way here (D310): the menu's other steps then leave it as it is.
- (void)styleMenuBeginPreview {
    if (_stylePreview.active() || _hostParams.style) return;
    [self beginStylePreviewFor:simplaylist::StylePreviewOwner::Menu];
}

// Resting on an option: the stored settings with it taken, at the pin; a title or nothing, the stored settings. Nothing in
// the welcome sheet's session.
- (void)styleMenuPreviewChoice:(NSInteger)choice {
    if (!_stylePreview.active() || _stylePreview.committed() ||
        _stylePreview.owner() != simplaylist::StylePreviewOwner::Menu) {
        return;
    }
    const simplaylist::StylePreviewStep step = _stylePreview.preview(
        [self panelStoredSettings], (long)choice, headerTopOf(self), [self styleMenuOrdinaryStyleFor:choice]);
    [self applyStylePreviewStep:step kind:simplaylist::StylePreviewKind::Choice choice:_stylePreview.choice()];
}

// The menu closed with nothing chosen: the stored settings at the pin as read, so the panel is as it was. Nothing after a
// commit, with no session, or in the welcome sheet's session.
- (void)styleMenuRevertPreview {
    [self revertStylePreviewOf:simplaylist::StylePreviewOwner::Menu];
}

#pragma mark - The welcome sheet's preview (D310)

// The panel as the welcome sheet's preview reads it (core/simplaylist/WelcomeSheetPolicy.h): previewing for it already, or for a menu,
// pinned by jl_style or its playlist's kind, and in view as the coordinator's check reads a panel (welcomePanelVisible).
- (simplaylist::WelcomePreviewPanel)welcomePreviewPanel {
    NSView *root = self.isViewLoaded ? self.view : nil;
    NSWindow *window = root.window;
    simplaylist::WelcomePanel seen;
    seen.viewHidden = !root || root.isHiddenOrHasHiddenAncestor;
    seen.windowVisible = window != nil && window.isVisible;
    seen.windowMiniaturized = window != nil && window.isMiniaturized;
    simplaylist::WelcomePreviewPanel panel;
    panel.previewing = _stylePreview.active() && _stylePreview.owner() == simplaylist::StylePreviewOwner::Welcome;
    panel.otherPreview = _stylePreview.active() && _stylePreview.owner() != simplaylist::StylePreviewOwner::Welcome;
    // A panel whose style isn't Main's, by jl_style or by its playlist's kind (display-profiles design A.5, I2), isn't
    // previewed: the sheet shows Main's look.
    panel.layoutStyle = simplaylist::welcomeLeavesPanel(_hostParams.style.has_value(), _kindPin);
    panel.visible = simplaylist::welcomePanelVisible(seen);
    return panel;
}

// The sheet's look, over the stored settings, at the pin: the session begins first on a visible panel that follows the
// global style, pinned as the column header menu's rule pins it (_stylePinFrom is back on it once any menu has returned).
// A look the session shows already applies nothing, and marks nothing; nor does a look that shows nothing over the stored
// settings on a panel with no session yet. A later look goes by the pin read again where the panel is if it has moved
// since the last step, and by the columns' widths and List's sideways scroll as the user left them (welcomePreviewFollow).
// Each step notes where it left the pin, the widths and the sideways scroll.
- (void)welcomePreviewShow:(const simplaylist::PreviewLook &)look {
    switch (simplaylist::welcomePreviewStep([self welcomePreviewPanel])) {
        case simplaylist::WelcomePreviewStep::None:
            return;
        case simplaylist::WelcomePreviewStep::Begin:
            if (look == simplaylist::PreviewLook{}) return;
            [self beginStylePreviewFor:simplaylist::StylePreviewOwner::Welcome];
            break;
        case simplaylist::WelcomePreviewStep::Show:
            if (_stylePreview.look() && *_stylePreview.look() == look) return;
            [self welcomePreviewFollow];
            break;
    }
    const simplaylist::StylePreviewStep step =
        _stylePreview.previewLook([self panelStoredSettings], look, headerTopOf(self));
    [self applyStylePreviewStep:step kind:simplaylist::StylePreviewKind::Look choice:-1];
    _stylePreview.landed([self viewportMark], trackOffsetOf(_playlistView));
    [_columnsController notePreviewStepLanded];
}

// The sheet ended. Kept (Done, its keys written and posted, the SettingsChanged load having kept the look over them): the
// settings as now stored, at the pin, which find nothing to apply where they hold the look, and the switch pin held as a
// menu's commit holds it (D190). Reverted (Skip, Escape, closing, the quit): the stored settings at the pin, as the menu's
// revert. Either way at the pin read again where the panel is if it has moved since the last step, so the revert keeps
// what the user scrolled or switched to and Done holds no pin the viewport has left; and the revert puts back the columns'
// widths and List's sideways scroll as the user left them (welcomePreviewFollow). Nothing for a panel with no welcome
// session.
- (void)welcomePreviewEndKeeping:(BOOL)keep {
    if (!_stylePreview.active() || _stylePreview.owner() != simplaylist::StylePreviewOwner::Welcome) return;
    [self welcomePreviewFollow];
    if (!keep) {
        [self revertStylePreviewOf:simplaylist::StylePreviewOwner::Welcome];
        return;
    }
    const std::optional<simplaylist::StylePreviewStep> step =
        _stylePreview.keep([self panelStoredSettings], headerTopOf(self));
    if (step) [self applyStylePreviewStep:*step kind:simplaylist::StylePreviewKind::Commit choice:-1];
    _styleSwitchPin.holdCommitted(_stylePreview.pin(), [self viewportMark], [self stylePreviewInSamePlaylist]);
    _switchPinHeldAtPreview = NO;
    _stylePreview.end(simplaylist::StylePreviewOwner::Welcome);
    [_columnsController releaseColumnWidthsForPreview];
    [self loadRowsColumnsIfShown];
}

// The welcome sheet's session lasts as long as the sheet is up, and the panels stay in use meanwhile: Preferences' sheet
// sits on the Preferences window, and panels in other windows never wait for a sheet. So before each of its steps after
// the first, the keep and the revert:
// - Its pin is read again, as the session began, where the panel is now, unless the pin's tracks are where the last step
//   left them on screen, in a clip of the same size, in the playlist the pin was read in (StylePreview::pinHolds, D313):
//   after a scroll a step would jump back to the pin, and after a playlist switch apply no anchor at all, the pixel offset
//   kept under the new geometry. A reload of the rows that moved nothing on screen (a regroup that found the same groups,
//   one above the view, which the session holds the viewport's top track through) keeps it, so the revert still lands
//   exactly where the session began.
// - The columns' widths and List's sideways scroll are held again as they are, if something other than a step changed
//   them since the last one (SimPlaylistColumnsController's -holdPreviewAgainIfMovedInList:): the user's drag of a column
//   or sideways scroll on this panel, or another panel's or the editor's column change reaching it through a reload of the
//   layout, which let the hold go. So the next step and the revert don't undo on screen widths that are saved already, or
//   the sideways position the user chose.
// A menu's session needs none of this: its tracking takes every event while it is open.
- (void)welcomePreviewFollow {
    if (!_stylePreview.pinHolds([self viewportMark], [self stylePreviewInSamePlaylist], trackOffsetOf(_playlistView))) {
        _stylePreview.repin([self readStylePreviewPin]);
    }
    [_columnsController
        holdPreviewAgainIfMovedInList:[self appliedSettings].displayStyle == simplaylist::kDisplayStyleList];
}

#pragma mark - The session

// A session begins for its owner, pinned where _stylePinFrom says, with the columns' widths held as they are (a step back
// at their room puts them back), and in List its horizontal scroll. The caller has checked that none is under way.
- (void)beginStylePreviewFor:(simplaylist::StylePreviewOwner)owner {
    _stylePreview.begin([self readStylePreviewPin], owner);
    [_columnsController holdColumnWidthsForPreview];
    // List scrolls sideways; Rows and Grid, as wide as the clip, take x to 0. A step back in List puts it back.
    if ([self appliedSettings].displayStyle == simplaylist::kDisplayStyleList) {
        [_columnsController holdHorizontalOriginForPreview];
    }
}

// The owner's session reverted: the stored settings at the pin as read, so the panel is as it was. Nothing after a commit
// or a keep, with no session, or for another owner's session.
- (void)revertStylePreviewOf:(simplaylist::StylePreviewOwner)owner {
    const std::optional<simplaylist::StylePreviewStep> step =
        _stylePreview.revert([self panelStoredSettings], headerTopOf(self), owner);
    if (!step) return;
    [self applyStylePreviewStep:*step kind:simplaylist::StylePreviewKind::Revert choice:-1];
    [_columnsController releaseColumnWidthsForPreview];
    [self loadRowsColumnsIfShown];
    // The switch pin outlives a preview that left the viewport where it found it, though the applies moved the layout's
    // generation on, in the playlist it was held in.
    if (_switchPinHeldAtPreview) {
        _styleSwitchPin.keepThroughRevert(_viewportAtPreview, [self viewportMark], [self stylePreviewInSamePlaylist]);
    }
    _switchPinHeldAtPreview = NO;
}

- (void)pinStylePreviewAtPoint:(NSPoint)point {
    SimPlaylistView *view = _playlistView;
    const NSInteger row = [view rowAtPoint:point];
    NSInteger index = row >= 0 ? [view playlistIndexForRow:row] : -1;
    if (index < 0 && row >= 0) {
        // A header or padding row: its group's first track, just below it.
        const NSInteger group = [view groupIndexForRow:row];
        NSArray<NSNumber *> *starts = view.groupStarts;
        if (group >= 0 && group < (NSInteger)starts.count) index = starts[(NSUInteger)group].integerValue;
    }
    _stylePinFrom = index >= 0 ? SimPlaylistStylePinFromTrack : SimPlaylistStylePinFromSelection;
    _stylePinTrack = index;
}

- (void)pinStylePreviewToCapture {
    _stylePinFrom = SimPlaylistStylePinFromCapture;
    _stylePinTrack = -1;
}

// The pin is a playlist index taken as the session began: an edit to that playlist moves it with its tracks, through the
// deltas the session holds its position through (PlaylistViewportSession::holdPositionThrough), so a step or the revert
// still lands on the track it named. An edit's refresh isn't a switch's (D190), so a switch pin the session began with
// goes, whatever the revert finds.
- (void)stylePreviewWillApplyChanges:(const simplaylist::PlaylistChanges &)changes
                          inPlaylist:(const simplaylist::PlaylistRef &)playlist {
    if (!_stylePreview.active() || ![self stylePreviewInSamePlaylist]) return;
    std::vector<const simplaylist::PlaylistDelta *> deltas;
    for (const simplaylist::PlaylistDelta &delta : changes.deltas) {
        if (delta.ref == playlist) deltas.push_back(&delta);
    }
    if (deltas.empty()) return;
    _stylePreview.movePinThrough([&deltas](size_t index) { return simplaylist::translateIndex(deltas, index); });
    _switchPinHeldAtPreview = NO;
}

- (void)styleMenuTrackingDidReturn {
    SPL_MARK(style_menu, spl_probe::style_menu_return);
    _stylePinFrom = SimPlaylistStylePinFromSelection;
    _stylePinTrack = -1;
    [[self displayStyleMenu] menuTrackingDidReturn];
}

// A turn after the menu returned, after the revert its submenu's close asked for, with no menu of the items opened since
// (SimPlaylistStyleMenu cancels this then): a session still showing an option is put back, then it's over. The welcome
// sheet's session isn't the menu's to end, nor are the columns' widths it holds (D310).
- (void)styleMenuEndPreview {
    if (_stylePreview.active() && _stylePreview.owner() != simplaylist::StylePreviewOwner::Menu) {
        SPL_MARK(style_menu, spl_probe::style_menu_end, 0);
        return;
    }
    const BOOL reverting = _stylePreview.active() && !_stylePreview.committed();
    if (reverting) [self styleMenuRevertPreview];
    _stylePreview.end();
    [_columnsController releaseColumnWidthsForPreview];
    SPL_MARK(style_menu, spl_probe::style_menu_end, reverting ? 1 : 0);
}

#pragma mark - Helpers

// The pin where the panel is now (stylePreviewPin), with what a revert keeps of the switch pin (whether it holds here, and
// the viewport it found) and the playlist it names: as a session begins, and as the welcome sheet's reads its pin again.
- (simplaylist::StylePin)readStylePreviewPin {
    _viewportAtPreview = [self viewportMark];
    _switchPinHeldAtPreview = _styleSwitchPin.holds(_viewportAtPreview);
    _stylePreviewToken = [_playlistView.playlistToken copy];
    return [self stylePreviewPin];
}

// The playlist on screen is the one the session's pin was read in (the view's playlistToken when it was read).
- (BOOL)stylePreviewInSamePlaylist {
    NSString *token = _playlistView.playlistToken;
    return token == _stylePreviewToken || [token isEqualToString:_stylePreviewToken];
}

// What the preview keeps in place: the item its menu names (_stylePinFrom), where it is on screen, so it keeps its screen y;
// else the pin a committed switch still holds (D190: the viewport where that switch left it), so a switch chosen here
// re-bases from the same first pin as one Preferences or another panel's choice sets off; else the viewport's capture;
// else, with no track in view, the first track at the top. Called as the pin is read, after _viewportAtPreview.
- (simplaylist::StylePin)stylePreviewPin {
    const simplaylist::SimPlaylistSettings &shown = [self appliedSettings];
    const double headerTop = [self columnHeaderTopFor:shown];
    NSInteger index = -1;
    if (_stylePinFrom == SimPlaylistStylePinFromTrack) index = _stylePinTrack;
    if (_stylePinFrom == SimPlaylistStylePinFromSelection) index = [self firstSelectedTrackInView];
    double offset = 0;
    if (index >= 0 && [_playlistView offsetOfPlaylistIndex:index offset:&offset]) {
        return simplaylist::pinOfItem(simplaylist::ScrollAnchor{(size_t)index, offset}, shown.displayStyle, headerTop);
    }
    NSInteger top = 0;
    if ([_playlistView anchorIndex:&top offset:&offset]) {
        return _styleSwitchPin.heldOr(_viewportAtPreview,
                                      [self stylePinOfCapture:simplaylist::ScrollAnchor{(size_t)top, offset}]);
    }
    return simplaylist::pinOfItem(simplaylist::ScrollAnchor{}, shown.displayStyle, headerTop);
}

// The first selected track with its item in view: the one just before the viewport's top track, whose row or tile can
// still show, else the first from that track on. -1 for none.
- (NSInteger)firstSelectedTrackInView {
    SimPlaylistView *view = _playlistView;
    NSIndexSet *selected = view.selectedIndices;
    if (selected.count == 0) return -1;
    NSInteger top = 0;
    double offset = 0;
    if (![view anchorIndex:&top offset:&offset]) return -1;
    const NSRect visible = view.visibleRect;
    for (NSUInteger candidate : {[selected indexLessThanIndex:(NSUInteger)top], [selected indexGreaterThanOrEqualToIndex:(NSUInteger)top]}) {
        if (candidate == NSNotFound) continue;
        const NSInteger row = [view rowForPlaylistIndex:(NSInteger)candidate];
        if (row >= 0 && NSIntersectsRect([view rectForRow:row], visible)) return (NSInteger)candidate;
    }
    return -1;
}

// A step on the panel itself, through the settings path with the pin's anchor: no config write and no notification, so
// no other panel moves, and nothing detects again (every choice is kLayout, DisplayStyleOptions.h). With another playlist
// on screen than the pin was read in (a switch while the menu was open), no anchor: the pin's index names another track.
// Back at the room the columns had when the session began, their widths as they were then: the group column's hiding and
// showing refits them, and the fit back isn't always the identity. Putting them back can bring back a horizontal scroller
// the fit took away (legacy scrollers), which shortens the clip after the anchor was applied, at the end of the list
// clamped to the taller clip: the anchor again then, at the clip as it is. Back in List, its horizontal scroll as the
// session found it. Drawn before this returns: the menu tracks in a run loop mode of its own, and the panel shows the step
// while it's open (C2).
- (void)applyStylePreviewStep:(const simplaylist::StylePreviewStep &)step
                         kind:(simplaylist::StylePreviewKind)kind
                       choice:(NSInteger)choice {
    const unsigned classes = simplaylist::diffSettings([self appliedSettings], step.settings);
    if (classes != 0) {
        const std::optional<simplaylist::ScrollAnchor> anchor =
            [self stylePreviewInSamePlaylist] ? std::optional<simplaylist::ScrollAnchor>(step.anchor) : std::nullopt;
        [self applySettings:step.settings classes:classes anchor:anchor];
        if ([_columnsController restoreColumnWidthsForPreview] && anchor) {
            [_playlistView scrollToPlaylistIndex:(NSInteger)anchor->index pixelOffset:anchor->offset];
        }
        if (step.settings.displayStyle == simplaylist::kDisplayStyleList) {
            [_columnsController restoreHorizontalOriginForPreview];
        }
        [self.view.window displayIfNeeded];
        [CATransaction flush];
    }
    SPL_MARK(style_preview, (int32_t)classes, (int32_t)choice, (int32_t)kind);
    (void)kind;
}

@end
