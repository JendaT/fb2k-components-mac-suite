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

std::string saveCommandName(SaveTarget target, std::size_t count) {
    const std::string start = count > 1 ? "Save " + std::to_string(count) + " tracks" : "Save";
    switch (target) {
        case SaveTarget::Folder: return start + " to folder...";
        case SaveTarget::Intake: return start + " to intake folder";
        case SaveTarget::Library: break;
    }
    return start + " to library (music.hq)";
}

const char *saveCommandDescription(SaveTarget target) {
    switch (target) {
        case SaveTarget::Folder:
            return "Downloads the selected TIDAL tracks into a folder you choose, one \"Artist [YYYY] Album\" folder per album.";
        case SaveTarget::Intake:
            return "Downloads the selected TIDAL tracks into the intake folder set in preferences, one \"Artist [YYYY] Album\" "
                   "folder per album, and points their playlist entries at the saved files.";
        case SaveTarget::Library: break;
    }
    return "Downloads the selected TIDAL tracks into the configured library folder using the music.hq genre/artist/release layout.";
}

std::string pickFolderMessage(std::size_t count, bool isFlat) {
    if (count == 1) return isFlat ? "Choose the folder to save the track into" : "Choose the folder to save the track's album folder into";
    const std::string tracks = std::to_string(count) + " tracks";
    return isFlat ? "Choose the folder to save " + tracks + " into, without album folders"
                  : "Choose the folder to save the album folders of " + tracks + " into";
}

JL_COMPONENT_END
