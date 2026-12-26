//
//  SimPlaylistPanelSide.h
//  foo_simplaylist_mac
//
//  The Mac's part of what the panel does around an open or an edit of its PlaylistViewportSession: the clip view, the rows
//  and the panel's other parts, as core/simplaylist/PanelSide.h calls them in its order, with the panel's selection holder
//  (fb2k/PanelSelection.h). And the scroll view's live scroll with whether its knob is held (SimPlaylistKnobWatcher). The
//  controller owns this, the watcher and everything either holds, and sets what they hold once.
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#include "simplaylist/PanelSide.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/fb2k/PanelSelection.h"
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
class JL_HIDDEN SimPlaylistPanelSide final : public simplaylist::ViewportProbe, private simplaylist::PanelSidePort {
public:
    // The session's rows and hooks.
    simplaylist::PanelSide side;

    // From -initWithParameters:, once the session, the host, the commands and the knob watcher exist. controller: the
    // panel, by which the callbacks know what a bound panel shows.
    void bind(SimPlaylistController *controller, simplaylist::PlaylistViewportSession *session,
              simplaylist::SdkPlaylistHost *host, PlaylistCommands *commands, SimPlaylistKnobWatcher *knobWatcher,
              const simplaylist::SimPlaylistSettings *settings);
    // From -loadView, once the view and the rows exist. Nil before, as the controller's properties were.
    void attach(SimPlaylistView *view, SimPlaylistRowProvider *rows);
    // First in the controller's -dealloc: what was queued for a later turn doesn't come any more.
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

    // The number the host has for the playlist on screen right now. -1 if there's none or it's gone.
    NSInteger currentPlaylistIndex();
    // What the selection holder is told at this moment, from what this panel and the bound panels read now.
    void followSelection(simplaylist::SelectionMoment moment) override;

private:
    void setLayout(const simplaylist::DisplayLayout &layout) override;
    size_t groupCount() override;
    simplaylist::IndexRange detectedGroups() override;
    void setDurations(const std::optional<simplaylist::SharedList<double>> &seconds) override;
    void reload() override;
    void redraw() override;
    void setSelection(const jl::IndexSet &selection) override;
    void setFocus(int64_t track) override;
    void setPlaying(int64_t track) override;
    void setEcho(int64_t track) override;
    void tracksMayHaveChanged() override;
    void closeTagEdit() override;
    void setPlaylist(const std::optional<simplaylist::PlaylistRef> &ref) override;
    void rowsGroupsChanged() override;
    void rowsReplaced() override;
    void rowsMayHaveMoved() override;
    void rowsEdited() override;
    void rowsLeft() override;
    void rowsAtPlace() override;
    void rowsTagged(const simplaylist::TrackList &tracks, const std::vector<simplaylist::IndexRange> &positions,
                    bool byTrack) override;
    void adoptStyle(const std::optional<simplaylist::PlaylistRef> &ref) override;
    void headerSortShows(const std::optional<simplaylist::PlaylistRef> &ref) override;
    void linksShow(const std::optional<simplaylist::PlaylistRef> &ref) override;
    void findShows() override;
    void boundShows(const std::optional<simplaylist::PlaylistRef> &ref) override;
    void openWillBegin() override;
    void openBegan(const std::optional<simplaylist::PlaylistRef> &ref) override;
    void landed() override;
    void flushNoted() override;
    void watchKnobRelease() override;
    std::optional<size_t> playing(const simplaylist::PlaylistRef &ref) override;
    std::optional<size_t> echo(const simplaylist::PlaylistRef &ref) override;

    __unsafe_unretained SimPlaylistController *m_controller = nil;
    simplaylist::PlaylistViewportSession *m_session = nullptr;
    simplaylist::SdkPlaylistHost *m_host = nullptr;
    __unsafe_unretained SimPlaylistKnobWatcher *m_knobWatcher = nil;
    __unsafe_unretained SimPlaylistView *m_view = nil;
    __unsafe_unretained SimPlaylistRowProvider *m_rows = nil;
    std::optional<simplaylist::PanelSelection> m_selection;
};
