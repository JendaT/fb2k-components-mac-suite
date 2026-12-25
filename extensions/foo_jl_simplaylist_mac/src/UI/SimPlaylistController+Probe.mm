//
//  SimPlaylistController+Probe.mm
//  foo_simplaylist_mac
//
//  The controller's OpenPathProbe category, declared in SimPlaylistController.h: what Integration/OpenPathProbe.mm
//  reads from and drives in a panel. NOT SHIPPED: like OpenPathProbe.mm, the generated project leaves this file out of
//  normal builds (PROBE_ONLY_SOURCES in Scripts/generate_xcode_project.rb), and only Scripts/build_probe.sh compiles it.
//  Moved from SimPlaylistController.mm verbatim (BX2). It reads the controller's state through
//  SimPlaylistController+Private.h and nothing else. See docs/OPEN_PATH_PROBE.md.
//

#if SIMPLAYLIST_PROBE

#import "SimPlaylistController+Private.h"
#import "SimPlaylistController+Binding.h"
#import "SimPlaylistController+Styles.h"
#import "SimPlaylistColumnsController.h"
#import "SimPlaylistHeaderBar.h"
#import "SimPlaylistPanelSide.h"
#import "SimPlaylistRoleBand.h"
#import "SimPlaylistRowProvider.h"
#import "SimPlaylistStatusPill.h"
#import "SimPlaylistStatusPopover.h"
#import "SimPlaylistView.h"
#import "../Core/ColumnDefinition.h"
#import "../Core/SimPlaylistNotifications.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/WelcomeSheetPolicy.h"
#include "../Core/CoreNames.h"
#import "../Integration/PlaylistCallbacks.h"
#include "../Integration/SdkPlaylistHost.h"

@implementation SimPlaylistController (OpenPathProbe)

- (NSString *)probeHostParams {
    return @(simplaylist::describe(_hostParams).c_str());
}

- (BOOL)probeAnchorIndex:(NSInteger *)outIndex offset:(double *)outOffset {
    return [_playlistView anchorIndex:outIndex offset:outOffset];
}

- (BOOL)probeSavedAnchorForPlaylist:(NSUInteger)playlist index:(NSInteger *)outIndex offset:(double *)outOffset {
    const std::optional<simplaylist::PlaylistRef> ref = _host->refAt(playlist);
    const std::optional<simplaylist::ScrollAnchor> anchor = ref ? _session->anchorFor(*ref) : std::nullopt;
    if (!anchor) return NO;
    *outIndex = (NSInteger)anchor->index;
    *outOffset = anchor->offset;
    return YES;
}

- (void)probeDetachFromHost {
    SimPlaylistCallbackManager_unregisterController(self);
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center removeObserver:self name:SimPlaylistSettingsChangedNotification object:nil];
    [center removeObserver:self name:SimPlaylistRedrawNeededNotification object:nil];
    [_rows probeDetachFromHost];
    [_columnsController probeDetachFromHost];
}

- (void)probeScrollBy:(double)points {
    [_playlistView scrollViewportToY:_scrollView.contentView.bounds.origin.y + points];
}

- (double)probeScrollY {
    return _scrollView.contentView.bounds.origin.y;
}

- (void)probeArtForGroup:(NSInteger)group held:(BOOL *)outHeld noArt:(BOOL *)outNoArt {
    [_rows probeArtForGroup:group held:outHeld noArt:outNoArt];
}

- (void)probeRemoveScrollers {
    _scrollView.hasVerticalScroller = NO;
    _scrollView.hasHorizontalScroller = NO;
}

- (void)probeScrollToPlaylistIndex:(NSInteger)index offset:(double)offset {
    [_playlistView scrollToPlaylistIndex:index pixelOffset:offset];
}

- (void)probeScrollToTop {
    [_playlistView scrollViewportToY:0];
}

- (BOOL)probeArtPlanStale {
    return [_rows probeArtPlanStale];
}

- (BOOL)probeArtSizeHolding {
    return [_rows probeArtSizeHolding];
}

- (BOOL)probeArtRedrawScheduled {
    return [_rows probeArtRedrawScheduled];
}

- (BOOL)probeEditWorkPending {
    return _session->workPending();
}

- (void)probeSetKnobHeld:(BOOL)held {
    [_knobWatcher probeSetKnobHeld:held];
}

- (BOOL)probeKnobWaiting {
    return _session->knobWaiting();
}

- (NSDictionary<NSString *, id> *)probePanelSummary {
    // describe's fields, with its shell= named host= as the panels trial's records name it.
    const std::string described = simplaylist::describe(_hostParams);
    const size_t firstSpace = described.find(' ');
    const std::string params = std::string("host=") + (_hostParams.shell ? "1" : "0") +
                               (firstSpace == std::string::npos ? std::string() : described.substr(firstSpace));
    NSView *root = self.view;
    BOOL blur = NO;
    for (NSView *subview in root.subviews) {
        if ([subview isKindOfClass:[NSVisualEffectView class]]) blur = YES;
    }
    CGFloat contentWidth = _playlistView.groupColumnWidth + _playlistView.decorationGutterWidth;
    for (ColumnDefinition *column in _playlistView.columns) contentWidth += column.width;
    const NSInteger fillIndex = [_columnsController probeFillIndex];
    const double storedFillWidth = fillIndex >= 0 ? [_columnsController probeStoredWidthAt:fillIndex] : -1;
    // The scroll view is the root's own subview, so its frame is in the root's coordinates.
    const NSRect scroll = _scrollView.frame;
    const CGFloat scrollTop = root.isFlipped ? NSMinY(scroll) : NSHeight(root.bounds) - NSMaxY(scroll);
    // W2's bound fields: the playlist on screen, as its GUID's text (empty for none), the session's opens, and jl_bind as
    // the host passed it, which the probe reads for its form and which playlist it names and writes neither.
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    NSString *bindText = [NSString stringWithUTF8String:_hostParams.bindText.c_str()] ?: @"";
    // W7's: the band's state by name, never its text, "-" with no band or one -refreshBand never set (BC-F); its height and
    // the shown column header's, 0 for none, so the list's top (scroll_top) reads as band plus header.
    NSString *band = _band && _bandState ? @(simplaylist::roleBandStateName(*_bandState)) : @"-";
    const double bandHeight = _band && !_band.hidden ? NSHeight(_band.frame) : 0;
    // P9-1's: whether the band shows a button ([Turn On...], [Create], [Save]); none while Browsing is hidden (D250).
    const BOOL bandButton = _band && !_band.hidden && !_band.button.hidden;
    const double headerHeight = _headerBar.hidden ? 0 : NSHeight(_headerBar.frame);
    // W8's: the style jl_style fixes, by its layout word, "-" with none (the panel goes by the stored display_style).
    NSString *stylePin = @"-";
    if (_hostParams.style) {
        switch (*_hostParams.style) {
            case simplaylist::kDisplayStyleList: stylePin = @"list"; break;
            case simplaylist::kDisplayStyleRows: stylePin = @"rows"; break;
            case simplaylist::kDisplayStyleGrid: stylePin = @"grid"; break;
        }
    }
    return @{
        @"style_pin": stylePin,
        @"current": current ? @(current->toString().c_str()) : @"",
        @"opens": @(_session->counts().opens),
        @"bind_text": bindText,
        @"band": band,
        @"band_h": @(bandHeight),
        @"band_button": @(bandButton),
        @"header_h": @(headerHeight),
        @"params": @(params.c_str()),
        @"scroll_draws_background": @(_scrollView.drawsBackground),
        @"header_glass": @(_headerBar.glassBackground),
        @"view_glass": @(_playlistView.glassBackground),
        @"blur": @(blur),
        @"header_hidden": @(_headerBar.hidden),
        @"header_accent": @((NSInteger)_headerBar.accentMode),
        @"clip_w": @(_scrollView.contentView.bounds.size.width),
        @"content_w": @(contentWidth),
        @"fill_index": @(fillIndex),
        @"stored_fill_w": @(storedFillWidth),
        @"scroll_x": @(NSMinX(scroll)),
        @"scroll_top": @(scrollTop),
        @"scroll_w": @(NSWidth(scroll)),
        @"scroll_h": @(NSHeight(scroll)),
    };
}

- (NSDictionary<NSString *, NSNumber *> *)probeResizeColumnBy:(double)points steps:(NSInteger)steps {
    // F4a's lock is the fill column, so the one skip covers both.
    NSArray<ColumnDefinition *> *columns = _columnsController.columns;
    const NSInteger fillIndex = [_columnsController probeFillIndex];
    NSInteger column = -1;
    for (NSInteger i = 0; i < (NSInteger)columns.count; i++) {
        if (i != fillIndex) {
            column = i;
            break;
        }
    }
    if (column < 0 || steps <= 0) return @{@"column": @(-1)};
    const double storedBefore = [_columnsController probeStoredWidthAt:column];
    const CGFloat widthBefore = columns[column].width;
    for (NSInteger tick = 1; tick <= steps; tick++) {
        [_columnsController headerBar:_headerBar didResizeColumn:column toWidth:widthBefore + points * (double)tick / (double)steps];
        // As the header's mouseDragged: does after each move, so the window shows the divider where it went. Its
        // mouseUp: marks nothing after the drag's end, so neither does this.
        [_headerBar setNeedsDisplay:YES];
    }
    [_columnsController headerBar:_headerBar didFinishResizingColumn:column];
    return @{
        @"column": @(column),
        @"width_before": @(widthBefore),
        @"width_after": @(_columnsController.columns[column].width),
        @"stored_before": @(storedBefore),
        @"stored_after": @([_columnsController probeStoredWidthAt:column]),
    };
}

- (void)probeStylePreviewBegin:(NSInteger)index {
    if (index >= 0) {
        _stylePinFrom = SimPlaylistStylePinFromTrack;
        _stylePinTrack = index;
    }
    [self styleMenuBeginPreview];
}

- (void)probeStylePreviewChoice:(NSInteger)choice {
    [self styleMenuPreviewChoice:choice];
}

- (void)probeStylePreviewEnd:(NSInteger)commitChoice {
    if (commitChoice >= 0) {
        [self styleMenuCommitChoice:commitChoice];
    } else {
        [self styleMenuRevertPreview];
    }
    _stylePinFrom = SimPlaylistStylePinFromSelection;
    _stylePinTrack = -1;
}

- (BOOL)probeStylePreviewActive {
    return _stylePreview.active();
}

- (NSDictionary<NSString *, NSNumber *> *)probeAppliedLook {
    const simplaylist::SimPlaylistSettings &applied = [self appliedSettings];
    const long size = applied.displayStyle == simplaylist::kDisplayStyleGrid ? applied.gridTileSize
                                                                               : simplaylist::welcomeRowSize(applied.displaySize);
    const int welcome = !_stylePreview.active()                                                    ? 0
                        : _stylePreview.owner() == simplaylist::StylePreviewOwner::Welcome ? 1
                                                                                            : 2;
    return @{
        @"style": @((long)[_playlistView probeDisplayStyle]),
        @"size": @(size),
        @"welcome": @(welcome),
    };
}

- (void)probePopTrackMenuAt:(NSInteger)index {
    const NSInteger row = [_playlistView rowForPlaylistIndex:index];
    if (row < 0) return;
    const NSRect rect = [_playlistView rectForRow:row];
    const NSPoint point = NSMakePoint(NSMidX(rect), NSMidY(rect));
    // The view's delegate method, as its rightMouseDown: calls it with the row under the click selected.
    [(id<SimPlaylistViewDelegate>)self playlistView:_playlistView
                             contextMenuForIndices:[NSIndexSet indexSetWithIndex:(NSUInteger)index]
                                      clickedIndex:index
                                           atPoint:point];
}

- (NSInteger)probeStyleMenuHighlight:(NSInteger)choice {
    SimPlaylistStyleMenu *styleMenu = [self displayStyleMenu];
    NSMenu *menu = styleMenu.lastMenu;
    if (!menu) return 0;
    NSInteger result = 1;
    if (!_stylePreview.active()) {
        [styleMenu menuWillOpen:menu];
        result = 3;
    }
    NSMenuItem *target = nil;
    for (NSMenuItem *item in menu.itemArray) {
        if ([item.representedObject isKindOfClass:[NSNumber class]] && [item.representedObject integerValue] == choice) {
            target = item;
        }
    }
    [styleMenu menu:menu willHighlightItem:target];
    return result;
}

- (BOOL)probeStyleMenuCancelTracking {
    NSMenu *menu = [self displayStyleMenu].lastMenu;
    if (!menu) return NO;
    NSMenu *top = menu;
    while (top.supermenu) top = top.supermenu;
    [top cancelTracking];
    return YES;
}

- (NSDictionary<NSNumber *, NSNumber *> *)probeQueueMap {
    return [_columnsController probeQueueMap];
}

- (BOOL)probeSetBandText:(NSString *)text state:(NSString *)state {
    if (!_band) return NO;
    if (!state) {
        [self refreshBand];
        return YES;
    }
    const std::optional<simplaylist::RoleBandState> named = simplaylist::roleBandStateNamed(state.UTF8String ?: "");
    if (!named) return NO;
    const simplaylist::RoleBandText said = simplaylist::roleBandText(*named, (text ?: @"").UTF8String ?: "", true);
    _band.text = [NSString stringWithUTF8String:said.text.c_str()] ?: @"";
    [_band setButtonTitle:said.button.empty() ? nil : @(said.button.c_str())
                   action:^{
                   }];
    _bandState = *named;
    return YES;
}

- (BOOL)probeBandShows:(NSString *)text {
    return _band != nil && !_band.hidden && text != nil && [_band.text isEqualToString:text];
}

- (BOOL)probeFollowsActive {
    return _session->followsActive();
}

- (NSInteger)probeShownPlaylistIndex {
    const std::optional<simplaylist::PlaylistRef> &current = _session->current();
    if (!current) return -1;
    const t_size index = _host->indexOf(*current);
    return index == SIZE_MAX ? -1 : (NSInteger)index;
}

- (NSDictionary<NSString *, id> *)probeKindPin {
    return @{
        @"kind": @(simplaylist::kindName(_kindPin.kind)),
        @"from": @(simplaylist::stylePinFromName(_kindPin.from)),
        @"pinned": @(_kindPin.style ? (long)*_kindPin.style : -1L),
        @"style": @((long)[self appliedSettings].displayStyle),
        @"view_style": @((long)[_playlistView probeDisplayStyle]),
    };
}

- (NSDictionary<NSString *, id> *)probeStatusSummary {
    NSView *root = self.view;
    SimPlaylistStatusPill *pill = _statusPill;
    NSUInteger pillViews = 0;
    NSInteger pillIndex = -1;
    NSInteger scrollIndex = -1;
    NSArray<NSView *> *subviews = root.subviews;
    for (NSUInteger i = 0; i < subviews.count; i++) {
        if ([subviews[i] isKindOfClass:[SimPlaylistStatusPill class]]) pillViews++;
        if (subviews[i] == pill) pillIndex = (NSInteger)i;
        if (subviews[i] == _scrollView) scrollIndex = (NSInteger)i;
    }
    NSClipView *clip = _scrollView.contentView;
    // The scroll view is the root's own subview, and so is the pill (D11): their frames are in the root's coordinates.
    const NSRect clipFrame = [root convertRect:clip.frame fromView:_scrollView];
    const NSRect pillFrame = pill ? pill.frame : NSZeroRect;
    double rightMargin = 0;
    double bottomMargin = 0;
    if (pill) {
        rightMargin = NSMaxX(clipFrame) - NSMaxX(pillFrame);
        bottomMargin = root.isFlipped ? NSMaxY(clipFrame) - NSMaxY(pillFrame) : NSMinY(pillFrame) - NSMinY(clipFrame);
    }
    // The popover's rows only once it exists: its getter would make one.
    SimPlaylistStatusPopover *popover = pill.popoverShown ? pill.popover : nil;
    NSString *progress = popover.rows.count > 0 ? popover.rows[0].progress : @"";
    return @{
        @"has_pill": @(pill != nil),
        @"pill_views": @(pillViews),
        @"shown": @(pill != nil && !pill.hidden),
        @"visible": @(pill != nil && !pill.isHiddenOrHasHiddenAncestor),
        @"above": @(pillIndex >= 0 && scrollIndex >= 0 && pillIndex > scrollIndex),
        @"draws": @(pill ? pill.probeStatusDraws : 0),
        @"popover": @(pill.popoverShown),
        @"rows": @(popover ? (NSInteger)popover.rows.count : -1),
        @"stale": @(pill.stale),
        @"progress": progress ?: @"",
        @"pill_frame": [NSValue valueWithRect:pillFrame],
        @"scroll_frame": [NSValue valueWithRect:_scrollView.frame],
        @"clip_frame": [NSValue valueWithRect:clipFrame],
        @"clip_bounds": [NSValue valueWithRect:clip.bounds],
        @"doc_frame": [NSValue valueWithRect:clip.documentView ? clip.documentView.frame : NSZeroRect],
        @"right_margin": @(rightMargin),
        @"bottom_margin": @(bottomMargin),
    };
}

- (NSView *)probeStatusPill {
    return _statusPill;
}

@end

#endif  // SIMPLAYLIST_PROBE
