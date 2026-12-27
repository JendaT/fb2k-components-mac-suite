#include "album_art/ArtSettings.h"
#include "common/tests/Check.h"

using namespace jl::album_art;
using jl::HostSlot;

namespace {

using Text = std::optional<std::string>;

// The full keys and values are in the users' stores.
TEST(view) {
    const auto store = jl::makeMemorySettings();
    CHECK(!storedView(*store, HostSlot::Classic));
    storeView(*store, HostSlot::Classic, ViewChoice::Classic);
    CHECK_EQ(store->getString("foo_jl_album_art.view.layout", ""), "classic");
    CHECK(storedView(*store, HostSlot::Classic) == Text("classic"));
    CHECK(!storedView(*store, HostSlot::Page));                    // each kind of slot has its own
    storeView(*store, HostSlot::Page, ViewChoice::Hero);
    CHECK_EQ(store->getString("foo_jl_album_art.view.shell.page", ""), "hero");
    storeView(*store, HostSlot::Other, ViewChoice::Hero);
    CHECK_EQ(store->getString("foo_jl_album_art.view.shell.shell", ""), "hero");
    store->setString("foo_jl_album_art.view.layout", "");
    CHECK(!storedView(*store, HostSlot::Classic));
    store->setString("foo_jl_album_art.view.layout", "wide");
    CHECK(storedView(*store, HostSlot::Classic) == Text("wide"));
    CHECK(resolveView(std::nullopt, false, storedView(*store, HostSlot::Classic)) == ViewChoice::Hero);
}

TEST(slideshow) {
    const auto store = jl::makeMemorySettings();
    CHECK(storedSlideshow(*store) == Slideshow{});
    CHECK((storedSlideshow(*store) == Slideshow{true, 10}));
    storeSlideshowOn(*store, false);
    storeSlideshowSeconds(*store, 30);
    CHECK_EQ(store->getInt("foo_jl_album_art.hero.slideshow", -1), 0);
    CHECK_EQ(store->getInt("foo_jl_album_art.hero.slideshow_seconds", -1), 30);
    CHECK((storedSlideshow(*store) == Slideshow{false, 30}));
    storeSlideshowOn(*store, true);
    CHECK_EQ(store->getInt("foo_jl_album_art.hero.slideshow", -1), 1);
    store->setInt("foo_jl_album_art.hero.slideshow", 7);
    store->setInt("foo_jl_album_art.hero.slideshow_seconds", 7);
    CHECK((storedSlideshow(*store) == Slideshow{true, 10}));
}

TEST(saving) {
    const auto store = jl::makeMemorySettings();
    CHECK(storedSaveManual(*store) == SaveManual::Ask);
    CHECK(storedCoverName(*store) == CoverName::Cover);
    storeSaveManual(*store, SaveManual::Both);
    CHECK_EQ(store->getInt("foo_jl_album_art.save.manual", -1), 3);
    CHECK(storedSaveManual(*store) == SaveManual::Both);
    store->setInt("foo_jl_album_art.save.name", 2);
    CHECK(storedCoverName(*store) == CoverName::Folder);
    for (const int other : {-1, 4}) {                              // from a newer version
        store->setInt("foo_jl_album_art.save.manual", other);
        store->setInt("foo_jl_album_art.save.name", other);
        CHECK(storedSaveManual(*store) == SaveManual::Ask);
        CHECK(storedCoverName(*store) == CoverName::Cover);
    }
}

TEST(automaticCovers) {
    const auto store = jl::makeMemorySettings();
    CHECK(storedAutoMode(*store) == AutoMode::Off);
    CHECK_EQ(storedSmallest(*store), 500);
    store->setInt("foo_jl_album_art.auto.mode", 2);
    CHECK(storedAutoMode(*store) == AutoMode::Save);
    store->setInt("foo_jl_album_art.auto.mode", 1);
    CHECK(storedAutoMode(*store) == AutoMode::Show);
    store->setInt("foo_jl_album_art.auto.min_pixels", 1400);
    CHECK_EQ(storedSmallest(*store), 1400);
    for (const int other : {-1, 3}) {                           // from a newer version: never more than was asked for
        store->setInt("foo_jl_album_art.auto.mode", other);
        store->setInt("foo_jl_album_art.auto.min_pixels", other);
        CHECK(storedAutoMode(*store) == AutoMode::Off);
        CHECK_EQ(storedSmallest(*store), 500);
    }
}

TEST(foldersToLeaveAlone) {
    const auto store = jl::makeMemorySettings();
    const char* const key = "foo_jl_album_art.auto.skip_folders";
    using Folders = std::vector<std::string>;
    CHECK(storedSkipFolders(*store) == Folders{});
    const Folders two = {"mac-volume://ID/In/Sigur R\xC3\xB3s \"x\"", "file:///Users/me/Income"};
    storeSkipFolders(*store, two);
    CHECK_EQ(store->getString(key, ""), "[\"mac-volume://ID/In/Sigur R\xC3\xB3s \\\"x\\\"\",\"file:///Users/me/Income\"]");
    CHECK(storedSkipFolders(*store) == two);
    storeSkipFolders(*store, {});
    CHECK(storedSkipFolders(*store) == Folders{});
    for (const char* bad : {"", "nonsense", "{}", "[1]", "[\"\"]", "[\"/a\""}) {   // that is never "none"
        store->setString(key, bad);
        CHECK(!storedSkipFolders(*store));
    }
}

TEST(theOldChoiceIsTakenOverOnce) {
    const auto taken = [](OldSaveChoice old) {
        const auto store = jl::makeMemorySettings();
        importSaveChoice(*store, [&] { return old; });
        importSaveChoice(*store, [&] { CHECK(false); return old; });
        return store->getInt("foo_jl_album_art.save.manual", -1);
    };
    CHECK_EQ(taken({}), 0);
    CHECK_EQ(taken({.asks = true, .options = 1}), 0);
    CHECK_EQ(taken({.asks = std::nullopt, .options = 1}), 0);
    CHECK_EQ(taken({.asks = false, .options = 0}), 0);
    CHECK_EQ(taken({.asks = false, .options = 1}), 1);
    CHECK_EQ(taken({.asks = false, .options = 2}), 2);
    CHECK_EQ(taken({.asks = false, .options = 3}), 3);
    CHECK_EQ(taken({.asks = false, .options = 8}), 0);

    const auto store = jl::makeMemorySettings();
    storeSaveManual(*store, SaveManual::Ask);                      // reset since
    importSaveChoice(*store, [] { return OldSaveChoice{.asks = false, .options = 1}; });
    CHECK(storedSaveManual(*store) == SaveManual::Ask);
}

}  // namespace
