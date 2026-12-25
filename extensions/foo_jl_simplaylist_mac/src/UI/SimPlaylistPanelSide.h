//
//  SimPlaylistPanelSide.h
//  foo_simplaylist_mac
//
//  The controller's side of its PlaylistViewportSession (SimPlaylistPanelSide): the clip view, the rows, and what the
//  panel does around an open or an edit, with the host's selection, focus and playing row it puts on the view. And the
//  knob watch (SimPlaylistKnobWatcher): the scroll view's live scroll and whether its knob is held (S23). Moved from
//  SimPlaylistController.mm (BX1, docs/DEVLOG.md): the bodies are the controller's methods', in the same order, with
//  the same marks. The controller owns this, the watcher and everything either holds, and sets what they hold once.
//
//  Uses the SDK (the playing item, the selection holder), so it has no unit tests; the session's side of these
//  interfaces is tested with fakes in core/simplaylist/tests/PlaylistViewportSessionTests.cpp, and what the holder is told when
//  (core/simplaylist/SelectionHolderPolicy.h) over a fake holder in Tests/SelectionHolderPolicyTests.cpp.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/SelectionHolderPolicy.h"
#include "../Core/CoreNames.h"

#include <memory>
#include <optional>
#include <vector>

namespace simplaylist {
class SdkPlaylistHost;
}  // namespace simplaylist
JL_COMPONENT_BEGIN(simplaylist)
struct SimPlaylistSettings;
JL_COMPONENT_END

@class PlaylistCommands;
@class SimPlaylistController;
@class SimPlaylistRowProvider;
@class SimPlaylistView;

// The scroller's knob (S23): between the scroll view's will-start and did-end live scroll notifications, and while an
// answer waits for the knob, a timer that looks for the button up without relying on the did-end coming (FX4). Made in
// the controller's -initWithParameters:, after the session it tells.
@interface SimPlaylistKnobWatcher : NSObject

- (instancetype)initWithSession:(simplaylist::PlaylistViewportSession *)session NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

// From -loadView, where the controller observed them: the scroll view's will-start and did-end live scroll notifications.
- (void)observeLiveScrollOf:(NSScrollView *)scrollView;
// From the controller's -dealloc, where it removed its own observers.
- (void)stopObserving;

// The scroller's knob is held: a live scroll with the left button down, in a window.
- (BOOL)isKnobHeld;
// The session has an answer waiting for the knob: looks, ten times a second, whether the knob still reads held.
- (void)watchKnobRelease;
- (void)stopKnobWatch;

#if SIMPLAYLIST_PROBE
// The knob trial's stand-in for a held knob, which the controller's -probeSetKnobHeld: forwards here.
- (void)probeSetKnobHeld:(BOOL)held;
#endif

@end

// The controller's side of its PlaylistViewportSession. The controller holds this and the session, and hands this what
// it reads: itself, its view, rows, commands, settings, host, selection holder and knob watcher. They are the
// controller's, set once and never retained here; nothing calls this once the controller's -dealloc has run.
class SimPlaylistPanelSide final : public simplaylist::ViewportProbe,
                                   public simplaylist::LayoutSink,
                                   public simplaylist::PanelHooks,
                                   public simplaylist::SelectionHolderPort {
public:
    // From -initWithParameters:, once the session, the host, the commands and the knob watcher exist. controller: the
    // panel, by which the callbacks know what a bound panel shows (showing).
    void bind(SimPlaylistController *controller, simplaylist::PlaylistViewportSession *session,
              simplaylist::SdkPlaylistHost *host, PlaylistCommands *commands, SimPlaylistKnobWatcher *knobWatcher,
              const simplaylist::SimPlaylistSettings *settings, ui_selection_holder::ptr *selectionHolder);
    // From -loadView, once the view and the rows exist. Nil before, as the controller's properties were.
    void attach(SimPlaylistView *view, SimPlaylistRowProvider *rows);
    // First in the controller's -dealloc: what was queued for a later turn finds this gone from then on, as it found the
    // controller gone when it held that weakly.
    void detach();

    // ViewportProbe: the clip-view bodies are the view's (SimPlaylistView.h, the viewport by playlist index).
    std::optional<simplaylist::ScrollAnchor> capture() override;
    void apply(const simplaylist::ScrollAnchor &anchor) override;
    void center(size_t index) override;
    double viewportHeight() override;
    double screenHeight() override;
    double rowHeight() override;
    bool isDragSession() override;
    bool frameIsReal() override;
    bool isKnobHeld() override;
    std::optional<double> offsetOf(size_t index) override;

    // LayoutSink
    void push(const simplaylist::GroupLayout &raw, size_t estimatedK, bool groupsChanged) override;
    void pushDurations(const simplaylist::GroupLayout &raw) override;
    void reload() override;
    void redraw() override;
    size_t groupCount() override;

    // PanelHooks
    simplaylist::GroupSpec groupSpec() override;
    void openWillBegin() override;
    void openBegan(const std::optional<simplaylist::PlaylistRef> &active) override;
    void leftPlaylist() override;
    void rowsMayHaveMoved() override;
    void showing(const std::optional<simplaylist::PlaylistRef> &ref, bool switching) override;
    void landed() override;
    void restoreEnded() override;
    void scheduleSecondRun(const simplaylist::PlaylistRef &target) override;
    void activeOpened(const std::optional<simplaylist::PlaylistRef> &left) override;
    void editFinished() override;
    void tracksChanged(const simplaylist::TrackList &tracks, const std::vector<simplaylist::IndexRange> &positions,
                       bool byTrack) override;
    void flushNoted() override;
    void watchKnobRelease() override;

    // SelectionHolderPort: the panel's selection holder, acquired at its first call, and acquired again for a take-back
    // (trackPlaylistSelectionAnew: at first responder while a bound panel exists, and at first responder or a selection
    // change after a let-go, whether or not one is left) and for a let-go when a bound panel sets its tracks
    // (letGoOfTracking).
    void trackPlaylistSelection() override;
    void trackPlaylistSelectionAnew() override;
    void setOwnSelection() override;
    void letGoOfTracking() override;

    // What the controller's handlers call too.
    NSInteger currentPlaylistIndex();
    void syncSelectionFromPlaylist();
    void updatePlayingIndicator();
    // The echo (W17, D225): the Browser row Now Playing is playing, in a panel showing the Browser
    // (Integration/PlayRouterService.h's browserEchoAt); -1 everywhere else. With Browsing off nothing is read, and the
    // view's echoIndex stays -1. Wherever updatePlayingIndicator() runs, and on a flush that names another playlist.
    void updateEchoIndicator();
    // What the selection holder is told at this moment (core/simplaylist/SelectionHolderPolicy.h, D209, K10), from what this panel
    // and the bound panels read now.
    void followSelection(simplaylist::SelectionMoment moment);

private:
    bool viewIsFirstResponder() const;
    simplaylist::SelectionScene selectionScene() const;

    __unsafe_unretained SimPlaylistController *m_controller = nil;
    simplaylist::PlaylistViewportSession *m_session = nullptr;
    simplaylist::SdkPlaylistHost *m_host = nullptr;
    __unsafe_unretained PlaylistCommands *m_commands = nil;
    __unsafe_unretained SimPlaylistKnobWatcher *m_knobWatcher = nil;
    const simplaylist::SimPlaylistSettings *m_settings = nullptr;
    ui_selection_holder::ptr *m_selectionHolder = nullptr;
    __unsafe_unretained SimPlaylistView *m_view = nil;
    __unsafe_unretained SimPlaylistRowProvider *m_rows = nil;
    // What a block queued for a later turn checks before it reaches this: reset by detach().
    std::shared_ptr<char> m_alive = std::make_shared<char>(0);
    // This panel shows a playlist by jl_bind (its session has a target): set by bind(), which then counts it among the
    // bound panels every panel's selectionScene() reads, until detach(). Otherwise bind() counts it among the panels on
    // the active playlist, which a bound panel's set tells (setOwnSelection).
    bool m_bound = false;
    // The holder in *m_selectionHolder was told to track: set by trackPlaylistSelection() and trackPlaylistSelectionAnew(),
    // cleared by letGoOfTracking(), which does nothing without it.
    bool m_tracks = false;
    // letGoOfTracking() gave up a tracking holder and nothing has told the new one to track yet: set there, cleared by
    // trackPlaylistSelection() and trackPlaylistSelectionAnew(). selectionScene() passes it on with or without a bound
    // panel (BC-F). Never set in a panel that has never seen a bound panel's set, so classic never reads it as set.
    bool m_letGo = false;
};
