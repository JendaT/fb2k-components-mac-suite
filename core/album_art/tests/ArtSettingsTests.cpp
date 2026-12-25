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

}  // namespace
