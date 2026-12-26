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
