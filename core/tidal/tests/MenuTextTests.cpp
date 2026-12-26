//
//  MenuTextTests.cpp
//

#include "tidal/MenuText.h"
#include "common/tests/Check.h"

using namespace jl::tidal;

TEST(sync) {
    CHECK_EQ(std::string(syncCommandName(SyncDirection::Pull)), "Pull from TIDAL\xE2\x80\xA6");
    CHECK_EQ(std::string(syncCommandName(SyncDirection::Push)), "Push to TIDAL\xE2\x80\xA6");
    CHECK_EQ(syncTitle(SyncDirection::Pull), "Pull from TIDAL");
    CHECK_EQ(syncTitle(SyncDirection::Push), "Push to TIDAL");
    CHECK_EQ(std::string(syncCommandDescription(SyncDirection::Pull)),
             "Updates the TIDAL playlists in foobar2000 from your TIDAL account, after a preview.");
    CHECK_EQ(std::string(syncCommandDescription(SyncDirection::Push)),
             "Sends the local TIDAL playlists to your TIDAL account (new playlists and added tracks), after a preview.");
}

TEST(shareLinks) {
    CHECK_EQ(shareLinkCommandName(1), "Copy TIDAL share link");
    CHECK_EQ(shareLinkCommandName(2), "Copy 2 TIDAL share links");
    CHECK_EQ(shareLinkCommandName(1000), "Copy 1000 TIDAL share links");
}

TEST(saving) {
    using enum SaveTarget;
    CHECK_EQ(saveCommandName(Library, 1), "Save to library (music.hq)");
    CHECK_EQ(saveCommandName(Folder, 1), "Save to folder...");
    CHECK_EQ(saveCommandName(Intake, 1), "Save to intake folder");
    CHECK_EQ(saveCommandName(Library, 2), "Save 2 tracks to library (music.hq)");
    CHECK_EQ(saveCommandName(Folder, 30), "Save 30 tracks to folder...");
    CHECK_EQ(saveCommandName(Intake, 1000), "Save 1000 tracks to intake folder");
    CHECK_EQ(std::string(saveCommandDescription(Library)),
             "Downloads the selected TIDAL tracks into the configured library folder using the music.hq genre/artist/release layout.");
    CHECK_EQ(std::string(saveCommandDescription(Folder)),
             "Downloads the selected TIDAL tracks into a folder you choose, one \"Artist [YYYY] Album\" folder per album.");
    CHECK_EQ(std::string(saveCommandDescription(Intake)),
             "Downloads the selected TIDAL tracks into the intake folder set in preferences, one \"Artist [YYYY] Album\" folder per album, "
             "and points their playlist entries at the saved files.");
}

TEST(pickingAFolder) {
    CHECK_EQ(pickFolderMessage(1, false), "Choose the folder to save the track's album folder into");
    CHECK_EQ(pickFolderMessage(1, true), "Choose the folder to save the track into");
    CHECK_EQ(pickFolderMessage(12, false), "Choose the folder to save the album folders of 12 tracks into");
    CHECK_EQ(pickFolderMessage(12, true), "Choose the folder to save 12 tracks into, without album folders");
}
