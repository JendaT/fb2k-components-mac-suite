//
//  SimPlaylistController+Status.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+Status.h.
//

#import "SimPlaylistController+Status.h"
#import "SimPlaylistController+Private.h"
#include "../fb2k_sdk.h"
#import "SimPlaylistView.h"
#include "simplaylist/PanelHostParams.h"
#include "../Core/CoreNames.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "../Integration/SDKGuard.h"
#import "../Integration/StatusHost.h"

namespace {

// The last draw order given (statusDrawOrder): a global counter, as the registry of panels is unordered (D7). Main thread,
// as the view's draws are.
simplaylist::status::PanelId g_lastStatusDrawOrder = simplaylist::status::kNoPanel;

}  // namespace

@implementation SimPlaylistController (Status)

#pragma mark - The first draw

// The view's first draw has ended (SimPlaylistViewDelegate's one optional method): the panel takes its draw order, and
// queues the one hop that tells the host only when the host wants it (C7): for the process's first draw, which
// enumerates the providers, and for every panel once there are providers. With none, nothing more.
- (void)playlistViewDidFirstDraw:(SimPlaylistView *)view {
    if (_statusDrawOrder != simplaylist::status::kNoPanel) return;
    _statusDrawOrder = ++g_lastStatusDrawOrder;
    if (!simplaylistStatusWantsFirstDraw()) return;
    __weak SimPlaylistController *weakSelf = self;
    simplaylist::dispatchAsyncGuarded(dispatch_get_main_queue(), "Status first draw", ^{
        simplaylistStatusPanelDrew(weakSelf);
    });
}

#pragma mark - What the host reads

- (simplaylist::status::PanelId)statusDrawOrder {
    return _statusDrawOrder;
}

- (simplaylist::status::PanelFacts)statusFactsWithActive:(const std::optional<simplaylist::PlaylistRef> &)active {
    simplaylist::status::PanelFacts facts;
    facts.drawOrder = _statusDrawOrder;
    SimPlaylistView *view = _playlistView;
    NSWindow *window = view.window;
    facts.visible = window != nil && window.isVisible && !view.isHiddenOrHasHiddenAncestor;
    facts.chromeNone = _hostParams.chrome == simplaylist::PanelChrome::None;
    facts.followsActive = _session->followsActive();
    facts.showsActive = facts.followsActive || (active.has_value() && _session->current() == active);
    facts.keyWindow = window != nil && window.isKeyWindow;
    return facts;
}

#pragma mark - What the host does

- (void)statusShowLine:(const simplaylist::status::Line &)line stale:(BOOL)stale {
    if (!_statusPill) {
        _statusPill = [SimPlaylistStatusPill pillAboveScrollView:_scrollView forwardingTo:_playlistView];
        _statusPill.delegate = self;
    }
    [_statusPill showLine:line stale:stale];
}

- (void)statusHidePill {
    [_statusPill hidePill];
}

- (SimPlaylistStatusPill *)statusPillView {
    return _statusPill;
}

#pragma mark - SimPlaylistStatusPillDelegate

// Each from AppKit's event handling, which an exception mustn't reach.

- (void)statusPillWillOpenPopover:(SimPlaylistStatusPill *)pill {
    simplaylist::runGuarded("Status popover open", ^{
        simplaylistStatusPillWillOpen(self);
    });
}

- (void)statusPillPopoverDidClose:(SimPlaylistStatusPill *)pill {
    simplaylist::runGuarded("Status popover close", ^{
        simplaylistStatusPillDidClose(self);
    });
}

- (void)statusPillPanelDidGoAway:(SimPlaylistStatusPill *)pill {
    simplaylist::runGuarded("Status panel gone", ^{
        simplaylistStatusPillPanelGone(self);
    });
}

@end
