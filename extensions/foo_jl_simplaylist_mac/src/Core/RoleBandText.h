//
//  RoleBandText.h
//  foo_simplaylist_mac
//
//  What a bound panel's band says (p7-design D224, 3.9): one line above the column header, which the controller sets on
//  UI/SimPlaylistRoleBand.h from UI/SimPlaylistController+Binding.mm. Each state's text, and the title of its button,
//  empty for none. W7 has a guid panel's two: the playlist's name, and "Playlist not found" once it's gone (D205). The
//  role states (Browsing is off, a role playlist removed, Browser and Now Playing with their labels) come with W14 and
//  W17, and so do the buttons.
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/RoleBandTextTests.cpp.
//

#pragma once

#include <string>
#include <string_view>

namespace simplaylist {

enum class RoleBandState {
    Name,      // the panel's playlist, by its name
    NotFound,  // a guid panel's playlist is gone: an empty list under it (D205)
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

// What the band says in this state. name is the playlist's, read by the controller (one playlist_get_name); only Name
// uses it.
inline RoleBandText roleBandText(RoleBandState state, std::string_view name) {
    switch (state) {
        case RoleBandState::Name: return RoleBandText{bandLine(name), std::string()};
        case RoleBandState::NotFound: return RoleBandText{"Playlist not found", std::string()};
    }
    return RoleBandText{};
}

}  // namespace simplaylist
