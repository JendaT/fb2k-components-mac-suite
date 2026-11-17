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
#include "../Core/DisplayStyleOptions.h"
#include "../Core/OpenPathTimers.h"
#include "../Core/PlaylistChangeFlush.h"
#include "../Core/PlaylistDelta.h"
#include "../Core/PlaylistRef.h"
#import "../Core/SimPlaylistNotifications.h"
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

}  // namespace

@implementation SimPlaylistController (Styles)

// The settings as stored, as Preferences' controls read them: what every panel shows once it has applied the last
// SettingsChanged, and what a choice is stored over. A preview under way isn't stored, so the check mark stays on what is.
// With jl_style, its style in place of the stored one (D221), as this panel shows it.
- (simplaylist::SimPlaylistSettings)styleMenuCurrentSettings {
    return simplaylist::withLayoutStyle(simplaylist::loadSettings(), _hostParams.style);
}

// jl_style's display style (Core/PanelHostParams.h), -1 for none.
- (NSInteger)styleMenuLayoutStyle {
    return _hostParams.style ? (NSInteger)*_hostParams.style : -1;
}

// Shown at once, then stored through the config path Preferences writes with, then SettingsChanged, as Preferences'
// Header Display does: every panel loads the settings again and applies what differs. This panel already shows the
// choice, around the preview's pin, so it finds nothing (its load keeps the choice over what's stored until the session
// ends below, and that is what's now stored). With no preview under way (a menu whose opening this didn't hear), the load
// applies it here too, at the capture, as any settings change. A style or an option is a kLayout change, so no panel
// detects again (DisplayStyle.h). Choosing what's checked stores the same values, and no panel finds a difference.
// With jl_style (D221) there is never a preview: a choice of that style's options stores the option alone, so the stored
// style the other panels show stays, and every panel applies it from the load; another style's stores nothing.
- (void)styleMenuCommitChoice:(NSInteger)choice {
    if (choice < 0 || choice >= (NSInteger)simplaylist::kDisplayStyleChoiceCount) return;
    const std::vector<simplaylist::DisplayStyleKeyWrite> writes =
        simplaylist::panelChoiceKeyWrites(simplaylist::kDisplayStyleChoices[choice], _hostParams.style);
    if (writes.empty()) return;
    const std::optional<simplaylist::StylePreviewStep> step =
        _stylePreview.commit(simplaylist::loadSettings(), (long)choice, headerTopOf(self));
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

#pragma mark - The live preview

// A menu opened: a session begins, pinned where the menu that holds it says (_stylePinFrom), with the columns' widths held
// as they are (a step back at their room puts them back), or the one under way, a submenu closed and opened again,
// carries on as it is. None with jl_style (D221), whose menu asks for none either: the steps would go by the stored style,
// and with no session every other step of the preview does nothing.
- (void)styleMenuBeginPreview {
    if (_stylePreview.active() || _hostParams.style) return;
    _viewportAtPreview = [self viewportMark];
    _switchPinHeldAtPreview = _styleSwitchPin.holds(_viewportAtPreview);
    _stylePreviewToken = [_playlistView.playlistToken copy];
    _stylePreview.begin([self stylePreviewPin]);
    [_columnsController holdColumnWidthsForPreview];
    // List scrolls sideways; Rows and Grid, as wide as the clip, take x to 0. A step back in List puts it back.
    if ([self appliedSettings].displayStyle == simplaylist::kDisplayStyleList) {
        [_columnsController holdHorizontalOriginForPreview];
    }
}

// Resting on an option: the stored settings with it taken, at the pin; a title or nothing, the stored settings.
- (void)styleMenuPreviewChoice:(NSInteger)choice {
    if (!_stylePreview.active() || _stylePreview.committed()) return;
    const simplaylist::StylePreviewStep step =
        _stylePreview.preview(simplaylist::loadSettings(), (long)choice, headerTopOf(self));
    [self applyStylePreviewStep:step kind:simplaylist::StylePreviewKind::Choice choice:_stylePreview.choice()];
}

// The menu closed with nothing chosen: the stored settings at the pin as read, so the panel is as it was. Nothing after a
// commit, or with no session.
- (void)styleMenuRevertPreview {
    const std::optional<simplaylist::StylePreviewStep> step =
        _stylePreview.revert(simplaylist::loadSettings(), headerTopOf(self));
    if (!step) return;
    [self applyStylePreviewStep:*step kind:simplaylist::StylePreviewKind::Revert choice:-1];
    [_columnsController releaseColumnWidthsForPreview];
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
// (SimPlaylistStyleMenu cancels this then): a session still showing an option is put back, then it's over.
- (void)styleMenuEndPreview {
    const BOOL reverting = _stylePreview.active() && !_stylePreview.committed();
    if (reverting) [self styleMenuRevertPreview];
    _stylePreview.end();
    [_columnsController releaseColumnWidthsForPreview];
    SPL_MARK(style_menu, spl_probe::style_menu_end, reverting ? 1 : 0);
}

#pragma mark - Helpers

// The playlist on screen is the one the session's pin was read in (the view's playlistToken at its begin).
- (BOOL)stylePreviewInSamePlaylist {
    NSString *token = _playlistView.playlistToken;
    return token == _stylePreviewToken || [token isEqualToString:_stylePreviewToken];
}

// What the preview keeps in place: the item its menu names (_stylePinFrom), where it is on screen, so it keeps its screen y;
// else the pin a committed switch still holds (D190: the viewport where that switch left it), so a switch chosen here
// re-bases from the same first pin as one Preferences or another panel's choice sets off; else the viewport's capture;
// else, with no track in view, the first track at the top. Called as the session begins, after _viewportAtPreview.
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
