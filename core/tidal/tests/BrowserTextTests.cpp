// What the scenarios of the browser panel (fb2k/tests/BrowserScenarios.h) leave out of its texts.
#include "tidal/BrowserText.h"
#include "common/tests/Check.h"
#include "tidal/TidalSettings.h"
#include <set>

using namespace jl;
using namespace jl::tidal;

TEST(columns) {
    for (const auto list : {BrowserList::Tracks, BrowserList::AlbumTracks, BrowserList::Albums, BrowserList::Artists, BrowserList::Playlists}) {
        std::set<std::string> ids;
        for (const BrowserColumn &column : browserColumns(list)) {
            ids.insert(column.id);
            CHECK(column.minWidth <= column.width && (column.maxWidth == 0 || column.width <= column.maxWidth));
        }
        CHECK_EQ(ids.size(), browserColumns(list).size());
        CHECK_EQ(std::string(browserColumns(list).front().id), browser::kPictureColumn);
    }
}

TEST(durations) {
    const auto shown = [](std::int64_t seconds) {
        Track track;
        track.duration = seconds;
        return browserCell(track, BrowserField::Duration).words;
    };
    CHECK_EQ(shown(0), "0:00");
    CHECK_EQ(shown(61), "1:01");
    CHECK_EQ(shown(36'000), "600:00");
}

TEST(emptyCells) {
    CHECK_EQ(browserCell(Album{}, BrowserField::Year).words, "");
    CHECK_EQ(browserCell(Album{}, BrowserField::Duration).words, "");
    CHECK_EQ(browserCell(Track{}, BrowserField::Year).words, "");
    CHECK_EQ(browserCell(Artist{}, BrowserField::TrackCount).words, "");
    CHECK_EQ(browserCell(Playlist{}, BrowserField::TrackCount).words, "0");
}

TEST(counts) {
    CHECK_EQ(countText(0, "track"), "0 tracks");
    CHECK_EQ(countText(1, "track", true), "1 track (scroll for more)");
    CHECK_EQ(countText(2, "top track"), "2 top tracks");
}

TEST(signedIn) {
    CHECK_EQ(signedInText(SignInDisplayEmail, nullptr), "Signed in as Tidal User");
    CHECK_EQ(signedInText(SignInDisplayHidden, nullptr), "");
}

TEST(menuIds) {
    std::set<int> ids;
    int commands = 0;
    const std::function<void(const std::vector<MenuItem> &)> look = [&](const std::vector<MenuItem> &items) {
        for (const MenuItem &item : items) {
            look(item.children);
            if (item.kind != MenuItem::Kind::Command) continue;
            ++commands;
            ids.insert(item.id);
            CHECK(!item.enabled);
        }
    };
    look(browserMenu(std::nullopt, true));
    CHECK_EQ(commands, 13);
    CHECK_EQ(ids.size(), 13u);
    CHECK(!pinnedQuality(BrowserCommand::Add));
    CHECK(pinnedQuality(BrowserCommand::AddLow) == Quality::Low);
}
