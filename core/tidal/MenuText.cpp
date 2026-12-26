//
//  MenuText.cpp
//

#include "tidal/MenuText.h"

JL_COMPONENT_BEGIN(tidal)

const char *syncCommandName(SyncDirection direction) {
    return direction == SyncDirection::Push ? "Push to TIDAL\xE2\x80\xA6" : "Pull from TIDAL\xE2\x80\xA6";
}

const char *syncCommandDescription(SyncDirection direction) {
    return direction == SyncDirection::Push
        ? "Sends the local TIDAL playlists to your TIDAL account (new playlists and added tracks), after a preview."
        : "Updates the TIDAL playlists in foobar2000 from your TIDAL account, after a preview.";
}

std::string_view syncTitle(SyncDirection direction) {
    return direction == SyncDirection::Push ? "Push to TIDAL" : "Pull from TIDAL";
}

std::string shareLinkCommandName(std::size_t count) {
    return count > 1 ? "Copy " + std::to_string(count) + " TIDAL share links" : "Copy TIDAL share link";
}

JL_COMPONENT_END
