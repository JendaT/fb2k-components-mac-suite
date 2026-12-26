//
//  RoleBandText.h
//  foo_simplaylist_mac
//
//  What a bound panel's band says (p7-design D224, 3.9): one line above the column header, which the controller sets on
//  UI/SimPlaylistRoleBand.h from fb2k/PanelControllerBand.cpp. Each state's text, and the title of its button,
//  empty for none. W7 has a guid panel's two: the playlist's name, and "Playlist not found" once it's gone (D205). W14 has
//  a role panel's (jl_bind=role:browser, role:nowplaying): "Browsing is off" with [Turn On...] (D226), a role playlist
//  removed with [Create], and "Browser" or "Now Playing" with the label of the list it holds (K18: none once it holds
//  another). Which one a role panel is in is Core/RolePanelPlan.h's. W17 has "Playing from ..." while Now Playing plays,
//  [Save] on the Browser's and Now Playing's states while their playlist has tracks, and "Saved as ..." for 3 s after one.
//  D250 (p9-design P9-1, P9-D4): while Browsing isn't offered (Core/BrowsingOffered.h) the mode-0 band says "Browsing
//  isn't available yet" with no button, as there is nothing to turn on.
//
//  Pure C++: no SDK, no Foundation. Tested by tests/RoleBandTextTests.cpp.
//

#pragma once

#include "BrowsingOffered.h"
#include "common/Base.h"

#include <optional>
#include <string>
#include <string_view>

JL_COMPONENT_BEGIN(simplaylist)

enum class RoleBandState {
    Name,               // the panel's playlist, by its name
    NotFound,           // a guid panel's playlist is gone: an empty list under it (D205)
    Waiting,            // a role panel before the router has applied the mode, or while its playlist is being made: empty
    BrowsingOff,        // a role panel in mode 0: an empty list under it; [Turn On...] opens Preferences (D226) only while
                        // Browsing is offered (D250: none while it isn't)
    BrowserRemoved,     // the Browser's owner is recorded and gone (D211: a panel open doesn't make it again): [Create]
    NowPlayingRemoved,  // Now Playing's likewise
    Browser,            // the Browser, with its list's label when it holds that list (K18)
    NowPlaying,         // Now Playing, likewise, while it isn't the playlist playing
    PlayingFrom,        // Now Playing while it is (D224): "Playing from" and its list's label, plain "Now Playing" with none
    Saved,              // after [Save], for 3 s: "Saved as" and the new playlist's name (W17)
};

struct RoleBandText {
    std::string text;    // one line
    std::string button;  // the button's title; empty for no button
};

// The state's name on the probe's "# panel" line (band=, docs/OPEN_PATH_PROBE.md): never the text, which names a playlist.
inline const char *roleBandStateName(RoleBandState state) {
    switch (state) {
        case RoleBandState::Name: return "name";
        case RoleBandState::NotFound: return "not_found";
        case RoleBandState::Waiting: return "waiting";
        case RoleBandState::BrowsingOff: return "browsing_off";
        case RoleBandState::BrowserRemoved: return "browser_removed";
        case RoleBandState::NowPlayingRemoved: return "nowplaying_removed";
        case RoleBandState::Browser: return "browser";
        case RoleBandState::NowPlaying: return "nowplaying";
        case RoleBandState::PlayingFrom: return "playing_from";
        case RoleBandState::Saved: return "saved";
    }
    return "-";
}

// The state by its probe name, for the probe's reference shots (probeSetBandText); none for any other text.
inline std::optional<RoleBandState> roleBandStateNamed(std::string_view name) {
    for (RoleBandState state : {RoleBandState::Name, RoleBandState::NotFound, RoleBandState::Waiting,
                                RoleBandState::BrowsingOff, RoleBandState::BrowserRemoved, RoleBandState::NowPlayingRemoved,
                                RoleBandState::Browser, RoleBandState::NowPlaying, RoleBandState::PlayingFrom,
                                RoleBandState::Saved}) {
        if (name == roleBandStateName(state)) return state;
    }
    return std::nullopt;
}

// Text as one line: every ASCII control character, line breaks and tabs among them, and DEL become a space. Other bytes
// are kept, so UTF-8 passes through whole: no byte of a multibyte sequence is below 0x80.
inline std::string bandLine(std::string_view text) {
    std::string line(text);
    for (char &c : line) {
        const unsigned char byte = (unsigned char)c;
        if (byte < 0x20 || byte == 0x7F) c = ' ';
    }
    return line;
}

// The buttons' titles, which the controller tells apart by state, not by text.
inline constexpr const char *kBandTurnOnTitle = "Turn On\u2026";
inline constexpr const char *kBandCreateTitle = "Create";
inline constexpr const char *kBandSaveTitle = "Save as Playlist";
inline constexpr const char *kBandSaveToolTip = "Keeps these tracks in a new playlist, before the next search or play replaces them.";

// The name of the Browser's button at the left end (S52), which has a picture: its tooltip, with the window's key, and what a
// screen reader says.
inline constexpr const char *kBandBackTitle = "Back";

// The states [Save] goes with: the role playlists' own, which hold a list a user may keep (D224).
inline bool roleBandSaves(RoleBandState state) {
    return state == RoleBandState::Browser || state == RoleBandState::NowPlaying || state == RoleBandState::PlayingFrom;
}

// "Browser" or "Now Playing", then a middle dot and the label when there is one, kept to one line.
inline std::string roleBandTitle(std::string_view role, std::string_view label) {
    std::string text(role);
    if (!label.empty()) {
        text += " \u00b7 ";
        text += bandLine(label);
    }
    return text;
}

// What the band says in this state. text is Name's playlist name, read by the controller (one playlist_get_name);
// Browser's, NowPlaying's and PlayingFrom's label: the origin's, only while the playlist holds the list it was written
// with (K18), empty otherwise; or Saved's new playlist name. The other states don't use it. canSave puts [Save] on the
// states roleBandSaves names (Core/RolePanelPlan.h's save: the playlist has tracks); no other state has it.
inline RoleBandText roleBandText(RoleBandState state, std::string_view text, bool canSave = false) {
    const std::string save = canSave && roleBandSaves(state) ? kBandSaveTitle : "";
    switch (state) {
        case RoleBandState::Name: return RoleBandText{bandLine(text), std::string()};
        case RoleBandState::NotFound: return RoleBandText{"Playlist not found", std::string()};
        case RoleBandState::Waiting: return RoleBandText{};
        case RoleBandState::BrowsingOff:
            // D250, P9-D4: with Browsing hidden there is nothing to turn on, so no button and no "off".
            if (!kBrowsingOffered) return RoleBandText{"Browsing isn't available yet", std::string()};
            return RoleBandText{"Browsing is off", kBandTurnOnTitle};
        case RoleBandState::BrowserRemoved: return RoleBandText{"Browser was removed", kBandCreateTitle};
        case RoleBandState::NowPlayingRemoved: return RoleBandText{"Now Playing was removed", kBandCreateTitle};
        case RoleBandState::Browser: return RoleBandText{roleBandTitle("Browser", text), save};
        case RoleBandState::NowPlaying: return RoleBandText{roleBandTitle("Now Playing", text), save};
        case RoleBandState::PlayingFrom:
            return RoleBandText{text.empty() ? std::string("Now Playing") : "Playing from " + bandLine(text), save};
        case RoleBandState::Saved: return RoleBandText{"Saved as " + bandLine(text), std::string()};
    }
    return RoleBandText{};
}

// What [Save] names the new playlist (p7-design section 12, item 11): the label the band shows, kept to one line, or
// with none (no origin, or K18's other list) "Browser copy" or "Now Playing copy". Empty for a state with no [Save].
inline std::string roleSaveName(RoleBandState state, std::string_view label) {
    if (!roleBandSaves(state)) return std::string();
    if (!label.empty()) return bandLine(label);
    return state == RoleBandState::Browser ? "Browser copy" : "Now Playing copy";
}

JL_COMPONENT_END
