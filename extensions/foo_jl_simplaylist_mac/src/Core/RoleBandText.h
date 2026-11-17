//
//  RoleBandText.h
//  foo_simplaylist_mac
//
//  What a bound panel's band says (p7-design D224, 3.9): one line above the column header, which the controller sets on
//  UI/SimPlaylistRoleBand.h from UI/SimPlaylistController+Binding.mm. Each state's text, and the title of its button,
//  empty for none. W7 has a guid panel's two: the playlist's name, and "Playlist not found" once it's gone (D205). W14 has
//  a role panel's (jl_bind=role:browser, role:nowplaying): "Browsing is off" with [Turn On...] (D226), a role playlist
//  removed with [Create], and "Browser" or "Now Playing" with the label of the list it holds (K18: none once it holds
//  another). Which one a role panel is in is Core/RolePanelPlan.h's. "Playing from ..." and [Save] come with W17.
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/RoleBandTextTests.cpp.
//

#pragma once

#include <string>
#include <string_view>

namespace simplaylist {

enum class RoleBandState {
    Name,               // the panel's playlist, by its name
    NotFound,           // a guid panel's playlist is gone: an empty list under it (D205)
    Waiting,            // a role panel before the router has applied the mode, or while its playlist is being made: empty
    BrowsingOff,        // a role panel in mode 0: an empty list under it, [Turn On...] opens Preferences (D226)
    BrowserRemoved,     // the Browser's owner is recorded and gone (D211: a panel open doesn't make it again): [Create]
    NowPlayingRemoved,  // Now Playing's likewise
    Browser,            // the Browser, with its list's label when it holds that list (K18)
    NowPlaying,         // Now Playing, likewise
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
    }
    return "-";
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

// "Browser" or "Now Playing", then a middle dot and the label when there is one, kept to one line.
inline std::string roleBandTitle(std::string_view role, std::string_view label) {
    std::string text(role);
    if (!label.empty()) {
        text += " \u00b7 ";
        text += bandLine(label);
    }
    return text;
}

// What the band says in this state. text is Name's playlist name, read by the controller (one playlist_get_name), or
// Browser's and NowPlaying's label: the origin's, only while the playlist holds the list it was written with (K18), empty
// otherwise. The other states don't use it.
inline RoleBandText roleBandText(RoleBandState state, std::string_view text) {
    switch (state) {
        case RoleBandState::Name: return RoleBandText{bandLine(text), std::string()};
        case RoleBandState::NotFound: return RoleBandText{"Playlist not found", std::string()};
        case RoleBandState::Waiting: return RoleBandText{};
        case RoleBandState::BrowsingOff: return RoleBandText{"Browsing is off", kBandTurnOnTitle};
        case RoleBandState::BrowserRemoved: return RoleBandText{"Browser was removed", kBandCreateTitle};
        case RoleBandState::NowPlayingRemoved: return RoleBandText{"Now Playing was removed", kBandCreateTitle};
        case RoleBandState::Browser: return RoleBandText{roleBandTitle("Browser", text), std::string()};
        case RoleBandState::NowPlaying: return RoleBandText{roleBandTitle("Now Playing", text), std::string()};
    }
    return RoleBandText{};
}

}  // namespace simplaylist
