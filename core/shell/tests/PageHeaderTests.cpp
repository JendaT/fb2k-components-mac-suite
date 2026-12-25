//
//  PageHeaderTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/PageHeader.h"

using namespace jl;
using namespace jl::shell;

namespace {
using Names = std::vector<std::string>;
using Span = HeaderDrawing::Span;
}  // namespace

TEST(titlesInOrderOfPreference) {
    const auto display = [](const std::string& element) { return element == "tidal" ? std::string("TIDAL") : std::string(); };
    CHECK(pageTitles({"simplaylist", "albumart_ext", "tidal", "other"}, {}, display) == (Names{"Playlist", "Now Playing", "TIDAL", "other"}));
    CHECK(pageTitles({"simplaylist", "tidal"}, {"", "Mine", "extra"}, display) == (Names{"Playlist", "Mine"}));
    CHECK(pageTitles({"playlist", "jl_search", "spectrum", "vectorscope", "biography", "jl_fileinfo", "queue_manager", "plorg", "playlist-picker"}, {}, display) ==
          (Names{"Playlist", "Browser", "Spectrum", "Vectorscope", "Biography", "File Info", "Queue", "Playlists", "Playlists"}));
    CHECK(pageTitles({}, {"a"}, display).empty());
    CHECK_EQ(kNoPagesText, "No pages configured");
}

TEST(aSinglePageIsNamedInSidesAndDrawersOnly) {
    for (const char* slot : {"sidebar", "inspector", "drawer"}) {
        const auto label = singlePageLabel(slot, {"biography"}, {"Biography"});
        CHECK(label && label->title == "Biography" && label->icon == PageIcon::Person);
        CHECK(!singlePageLabel(slot, {"a", "b"}, {"A", "B"}));
        CHECK(!singlePageLabel(slot, {}, {}));
    }
    CHECK(!singlePageLabel("page", {"biography"}, {"Biography"}));
    CHECK(singlePageLabel("drawer", {"jl_fileinfo"}, {"x"})->icon == PageIcon::Info);
    CHECK(singlePageLabel("drawer", {"plorg"}, {"x"})->icon == PageIcon::Playlists);
    CHECK(singlePageLabel("drawer", {"playlist-picker"}, {"x"})->icon == PageIcon::Playlists);
    CHECK(singlePageLabel("drawer", {"queue_manager"}, {"x"})->icon == PageIcon::None);
}

TEST(whenTheHeaderShows) {
    CHECK(!headerShown(0, false, false, false));
    CHECK(!headerShown(1, false, false, false));
    CHECK(headerShown(2, false, false, false));
    CHECK(headerShown(1, true, false, false) && headerShown(1, false, true, false) && headerShown(1, false, false, true));
}

TEST(marginsAndRooms) {
    CHECK_EQ(switcherMargin(0), 8.0);
    CHECK_EQ(switcherMargin(80), 80.0);
    CHECK_EQ(accessoryInset(false, 0), 8.0);
    CHECK_EQ(accessoryInset(true, 0), 58.0);
    CHECK_EQ(accessoryInset(true, 70), 70.0);
    CHECK_EQ(accessoryRoom(8, std::nullopt), 8.0);
    CHECK_EQ(accessoryRoom(58, 30), 96.0);
}

TEST(whatTheHeaderPaints) {
    HeaderDrawing d = headerDrawing(200, {0, 0, 8}, true, true, false);
    CHECK(d.sheen);
    CHECK(d.separator == (Span{0, 200}));
    CHECK(d.icon == (Span{12, 15}));
    CHECK(d.title == (Span{33, 157}));
    d = headerDrawing(200, {80, 20, 58}, true, false, false);
    CHECK(!d.sheen && !d.icon);
    CHECK(d.separator == (Span{80, 100}));
    CHECK(d.title == (Span{80, 62}));
    CHECK(!headerDrawing(200, {}, true, true, true).sheen);
    CHECK(!headerDrawing(200, {}, false, true, false).icon);
    CHECK(headerDrawing(50, {40, 30, 0}, false, false, false).separator == (Span{40, 0}));
}

TEST(theTitleGoesBeforeTheIcon) {
    CHECK(!headerDrawing(39, {}, true, true, false).icon);
    CHECK(headerDrawing(40, {}, true, true, false).icon.has_value());
    CHECK(!headerDrawing(84, {}, true, true, false).title);
    CHECK(headerDrawing(85, {}, true, true, false).title == (Span{33, 42}));
    CHECK(!headerDrawing(63, {}, true, false, false).title);
    CHECK(headerDrawing(64, {}, true, false, false).title.has_value());
    CHECK_EQ(headerTitleStart(32, 15), 8.0);
}

TEST(switcherIcons) {
    CHECK(switcherMayHaveIcons("page", {"simplaylist", "albumart_ext"}) && switcherMayHaveIcons("page", {"playlist", "albumart_ext"}));
    CHECK(!switcherMayHaveIcons("drawer", {"simplaylist", "albumart_ext"}));
    CHECK(!switcherMayHaveIcons("page", {"albumart_ext", "simplaylist"}));
    CHECK(!switcherMayHaveIcons("page", {"simplaylist", "jl_search", "albumart_ext"}));
    CHECK(switcherIconsFit(246, 0, 8, 120));
    CHECK(!switcherIconsFit(245.5, 0, 8, 120));
    CHECK(!switcherIconsFit(246, 9, 8, 120));
}
