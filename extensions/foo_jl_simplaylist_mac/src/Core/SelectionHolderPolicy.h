//
//  SelectionHolderPolicy.h
//  foo_simplaylist_mac
//
//  What a panel tells its selection holder, which is what Selection Properties shows (D209, K10; p7-design 3.4). A
//  panel on the active playlist tells it to track that playlist's selection (set_playlist_selection_tracking), as it
//  always has: at its load, at a switch and at every new track, which takes back tracking another component's set ended.
//  A bound panel never tracks, as tracking follows the active playlist: it sets its own playlist's selected tracks
//  (set_selection) when its view becomes first responder, and again on a change of its selection or a new track while it
//  is. A set on any holder ends tracking (SDK ui.h), so while a bound panel exists a panel on the active playlist takes
//  tracking back when its view becomes first responder, and while a bound panel's view is first responder the others
//  leave Properties to it. With no bound panel every answer is today's.
//
//  SimPlaylistPanelSide reads the scene and is the holder (UI/SimPlaylistPanelSide.h). Pure C++, no SDK; unit tested
//  over a fake holder in Tests/SelectionHolderPolicyTests.cpp. Main thread only.
//

#pragma once

namespace simplaylist {

// When a panel may tell its holder something.
enum class SelectionMoment {
    Loaded,                // its -loadView, after the first open
    ActiveOpened,          // a panel on the active playlist opened another one (PanelHooks::activeOpened)
    NewTrack,              // playback went to a new track
    BecameFirstResponder,  // its view is becoming its window's first responder
    SelectionChanged,      // its own selection changed: through the host, in the playlist it shows, or by an edit there
                           // (an edit's refresh, or the open of one the session can't build on, as Cmd+Z's)
};

// What the panel reads around it at that moment.
struct SelectionScene {
    bool bound = false;                // this panel shows a playlist by jl_bind, whichever one is active
    bool firstResponder = false;       // this panel's view is its window's first responder
    bool boundPanels = false;          // a bound panel exists, this one included
    bool boundFirstResponder = false;  // a bound panel's view is its window's first responder, this one included
};

// What the holder hears: nothing, set_playlist_selection_tracking, or set_selection with the tracks selected in the
// playlist the panel shows.
enum class SelectionHolderCall { None, Track, Set };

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
            return scene.boundPanels ? SelectionHolderCall::Track : SelectionHolderCall::None;
        case SelectionMoment::SelectionChanged:
            // Tracking follows it by itself.
            return SelectionHolderCall::None;
    }
    return SelectionHolderCall::None;
}

// The panel's holder, as the policy reaches it.
class SelectionHolderPort {
public:
    virtual ~SelectionHolderPort() = default;
    // set_playlist_selection_tracking.
    virtual void trackPlaylistSelection() = 0;
    // set_selection with the tracks selected in the playlist the panel shows; nothing when it shows none.
    virtual void setOwnSelection() = 0;
};

inline void followSelection(SelectionMoment moment, const SelectionScene &scene, SelectionHolderPort &holder) {
    switch (selectionHolderCall(moment, scene)) {
        case SelectionHolderCall::Track:
            holder.trackPlaylistSelection();
            break;
        case SelectionHolderCall::Set:
            holder.setOwnSelection();
            break;
        case SelectionHolderCall::None:
            break;
    }
}

}  // namespace simplaylist
