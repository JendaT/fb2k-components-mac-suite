#include "common/tests/Check.h"
#include "vectorscope/ScopeThemes.h"
#include <algorithm>
#include <memory>
#include <vector>

using namespace jl;
using namespace jl::vectorscope;

namespace {
std::vector<const char*> colourKeys() {
    std::vector<const char*> all;
    for (const ColourKeys* k : {&kKeysLight, &kKeysDark}) {
        all.insert(all.end(), {k->trace, k->background, k->grid});
        all.insert(all.end(), k->bands.begin(), k->bands.end());
    }
    return all;
}
}

TEST(everyThemeIsFoundByItsColours) {
    for (int i = 1; i < kThemeCount; ++i) {
        const auto store = makeMemorySettings();
        applyTheme(*store, i);
        CHECK_EQ(store->keys("foo_jl_vectorscope.").size(), 12);
        CHECK_EQ(matchingTheme(*store), i);
        const ScopeSettings s = loadSettings(*store);
        CHECK(s.light == kThemes[i].light && s.dark == kThemes[i].dark);
    }
}

TEST(oneColourOffIsCustom) {
    for (const char* key : colourKeys()) {
        const auto store = makeMemorySettings();
        applyTheme(*store, 1);
        store->setInt(key, store->getInt(key, 0) ^ 1);
        CHECK_EQ(matchingTheme(*store), 0);
        store->setInt(key, store->getInt(key, 0) ^ 1);
        CHECK_EQ(matchingTheme(*store), 1);
        // The colour alone counts, not the bits above it.
        store->setInt(key, store->getInt(key, 0) - (std::int64_t{1} << 32));
        CHECK_EQ(matchingTheme(*store), 1);
    }
}

TEST(emptyStoreIsP4White) {
    const auto store = makeMemorySettings();
    CHECK_EQ(kThemes[matchingTheme(*store)].name, "P4 white");
    CHECK(kThemes[13].light == kDefaultLight && kThemes[13].dark == kDefaultDark);
}

TEST(customAndUnknownThemesStoreNothing) {
    const auto store = makeMemorySettings();
    for (const int i : {-1, 0, kThemeCount, 1000}) applyTheme(*store, i);
    CHECK(store->keys("foo_jl_vectorscope.").empty());
}

TEST(menuHasEveryThemeOnce) {
    std::vector<int> order(std::begin(kThemeMenuOrder), std::end(kThemeMenuOrder));
    CHECK_EQ(order.front(), 0);
    std::sort(order.begin(), order.end());
    CHECK_EQ(order.size(), kThemeCount);
    for (int i = 0; i < kThemeCount; ++i) CHECK_EQ(order[static_cast<std::size_t>(i)], i);
}
