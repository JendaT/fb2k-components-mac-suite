//
//  SelectionHolderPolicy.h
//  foo_simplaylist_mac
//
//  What a panel tells its selection holder, which is what Selection Properties shows (D209, K10; p7-design 3.4). A
//  panel on the active playlist tells it to track that playlist's selection (set_playlist_selection_tracking), as it
//  always has: at its load, at a switch and at every new track, meant to take back tracking another component's set ended
//  (on the core a call after the first does nothing; see below).
//  A bound panel never tracks, as tracking follows the active playlist: it sets its own playlist's selected tracks
//  (set_selection) when its view becomes first responder, and again on a change of its selection or a new track while it
//  is. While a bound panel exists a panel on the active playlist takes tracking back when its view becomes first
//  responder, lets go of it when a bound panel sets its tracks, and while a bound panel's view is first responder the
//  others leave Properties to it. With no bound panel every answer is today's, but for a panel that let go of tracking
//  while one existed: it takes tracking back at its next first responder or selection change (BC-F, D248), as the last
//  bound panel can go (its controller detached) while it stays, and nothing else would.
//
//  The take-back goes to a holder acquired then (TrackAnew), not the panel's own (W6f, docs/DEVLOG.md 2026-11-17). The SDK
//  says a set on any holder ends tracking and set_playlist_selection_tracking stores the playlist's selection at once
//  (ui.h). The core (2.26, read from its code) keeps a tracking flag on each holder instead: the first call sets it and
//  stores the selection, a call on a holder whose flag is set returns at once, and a set on another holder clears no flag.
//  A panel on the active playlist has tracked since its load, so a second call on its own holder changed nothing and
//  Properties kept the bound panel's tracks. A new holder has no flag, so its first call stores the selection.
//  The let-go (LetGo) is the other side of it: while any holder's flag is set, the core stores the active playlist's
//  selection again after every change in the active playlist and every switch, over a bound panel's set. Only a
//  holder's last release clears its flag, so a panel lets go by giving up its holder for one acquired then.
//
//  SimPlaylistPanelSide reads the scene and is the holder (UI/SimPlaylistPanelSide.h). Pure C++, no SDK; unit tested
//  over a fake holder in tests/SelectionHolderPolicyTests.cpp. Main thread only.
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(simplaylist)

// When a panel may tell its holder something.
enum class SelectionMoment {
    Loaded,                // its -loadView, after the first open
    ActiveOpened,          // a panel on the active playlist opened another one (PanelHooks::activeOpened)
    NewTrack,              // playback went to a new track
    BecameFirstResponder,  // its view is becoming its window's first responder
    SelectionChanged,      // its own selection changed: through the host, in the playlist it shows, or by an edit there
                           // (an edit's refresh, or the open of one the session can't build on, as Cmd+Z's)
    BoundPanelSet,         // a bound panel has just set its tracks; told to every panel on the active playlist
};

// What the panel reads around it at that moment.
struct SelectionScene {
    bool bound = false;                // this panel shows a playlist by jl_bind, whichever one is active
    bool firstResponder = false;       // this panel's view is its window's first responder
    bool boundPanels = false;          // a bound panel exists, this one included
    bool boundFirstResponder = false;  // a bound panel's view is its window's first responder, this one included
    bool letGo = false;                // this panel let go of tracking at a bound panel's set and hasn't taken it back;
                                       // read with or without a bound panel (BC-F)
};

// What the holder hears: nothing, set_playlist_selection_tracking, set_playlist_selection_tracking on a holder acquired
// now that then takes the panel's holder's place, set_selection with the tracks selected in the playlist the panel
// shows, or a let-go: a holder that tracks gives up its place to one acquired now that doesn't.
enum class SelectionHolderCall { None, Track, TrackAnew, Set, LetGo };

constexpr SelectionHolderCall selectionHolderCall(SelectionMoment moment, const SelectionScene &scene) {
    if (scene.bound) {
        switch (moment) {
            case SelectionMoment::BecameFirstResponder:
                return SelectionHolderCall::Set;
            case SelectionMoment::SelectionChanged:
            case SelectionMoment::NewTrack:
                // The new track's is the reclaim a panel on the active playlist makes, for its own tracks.
                return scene.firstResponder ? SelectionHolderCall::Set : SelectionHolderCall::None;
            case SelectionMoment::Loaded:
            case SelectionMoment::ActiveOpened:
            case SelectionMoment::BoundPanelSet:
                return SelectionHolderCall::None;
        }
        return SelectionHolderCall::None;
    }
    switch (moment) {
        case SelectionMoment::Loaded:
        case SelectionMoment::ActiveOpened:
        case SelectionMoment::NewTrack:
            return scene.boundFirstResponder ? SelectionHolderCall::None : SelectionHolderCall::Track;
        case SelectionMoment::BecameFirstResponder:
            // On a holder of its own: the core ignores the call on one that already tracks (see the top). Also once the
            // last bound panel has gone, for a panel that let go (BC-F).
            return scene.boundPanels || scene.letGo ? SelectionHolderCall::TrackAnew : SelectionHolderCall::None;
        case SelectionMoment::SelectionChanged:
            // Tracking follows it by itself. A panel that let go takes it back here (BC-F), anew as at first responder,
            // unless a bound panel's view is first responder, which keeps Properties.
            return scene.letGo && !scene.boundFirstResponder ? SelectionHolderCall::TrackAnew : SelectionHolderCall::None;
        case SelectionMoment::BoundPanelSet:
            // Whatever the first responder reads: inside a bound view's -becomeFirstResponder the window hasn't moved it
            // yet. Tracking comes back at this panel's first responder (TrackAnew) or, with no bound view first
            // responder, at a selection change in its playlist (TrackAnew) or a load, a switch or a new track (Track on
            // the holder it let go to, whose first call stores the selection), with or without a bound panel then.
            return scene.boundPanels ? SelectionHolderCall::LetGo : SelectionHolderCall::None;
    }
    return SelectionHolderCall::None;
}

// The panel's holder, as the policy reaches it.
class SelectionHolderPort {
public:
    virtual ~SelectionHolderPort() = default;
    // set_playlist_selection_tracking.
    virtual void trackPlaylistSelection() = 0;
    // set_playlist_selection_tracking on a holder acquired now, which then takes the place of the panel's holder: the old
    // one is let go after the call, so a holder is held throughout.
    virtual void trackPlaylistSelectionAnew() = 0;
    // set_selection with the tracks selected in the playlist the panel shows; nothing when it shows none. After a set, the
    // panels on the active playlist hear BoundPanelSet.
    virtual void setOwnSelection() = 0;
    // When the panel's holder tracks: a holder acquired now, which doesn't, takes its place, and the old one is let go
    // after, so a holder is held throughout and tracking ends with the old one's last release. Nothing otherwise.
    virtual void letGoOfTracking() = 0;
};

inline void followSelection(SelectionMoment moment, const SelectionScene &scene, SelectionHolderPort &holder) {
    switch (selectionHolderCall(moment, scene)) {
        case SelectionHolderCall::Track:
            holder.trackPlaylistSelection();
            break;
        case SelectionHolderCall::TrackAnew:
            holder.trackPlaylistSelectionAnew();
            break;
        case SelectionHolderCall::Set:
            holder.setOwnSelection();
            break;
        case SelectionHolderCall::LetGo:
            holder.letGoOfTracking();
            break;
        case SelectionHolderCall::None:
            break;
    }
}

JL_COMPONENT_END
