//
//  DecorationCacheTests.cpp
//  foo_simplaylist_mac
//
//  The decorations' cache: handles, index bindings, groups, and what each invalidation drops.
//

#include "simplaylist/DecorationCache.h"
#include "TestHarness.h"

#include <cstdint>
#include <optional>
#include <string>

using namespace jl::simplaylist;

static RowDecorationData makeTint(uint32_t rgba) {
    RowDecorationData d;
    d.tintRGBA = rgba;
    return d;
}

int main() {
    // --- RowDecoration.isEmpty() ---
    RowDecorationData empty;
    CHECK(empty.isEmpty(), "default RowDecoration is empty");
    CHECK(!makeTint(0x336699FF).isEmpty(), "tinted decoration is not empty");
    RowDecorationData struck;
    struck.strikethrough = true;
    CHECK(!struck.isEmpty(), "strikethrough-only decoration is not empty");
    RowDecorationData tipped;
    tipped.tooltip = "hi";
    CHECK(!tipped.isEmpty(), "tooltip-only decoration is not empty");

    DecorationCache<> store;

    // --- Unbound index lookups are nil ---
    CHECK(!store.row(0), "unbound index -> nil");
    CHECK(!store.isBound(0), "index not bound initially");

    // --- Bound but unresolved handle -> nil ---
    store.bind(0, 0x1000);
    CHECK(store.isBound(0), "index bound after bind");
    CHECK(!store.hasEntry(0x1000), "no cache entry yet");
    CHECK(!store.row(0), "bound+unresolved -> nil");

    // --- Resolved with decoration ---
    store.set(0x1000, makeTint(0x112233FF));
    CHECK(store.hasEntry(0x1000), "entry present after set");
    CHECK(store.row(0)->tintRGBA == 0x112233FF, "lookup returns decoration");

    // --- Resolved-empty renders as nil but stays cached ---
    store.bind(1, 0x2000);
    store.set(0x2000, RowDecorationData());
    CHECK(store.hasEntry(0x2000), "empty entry cached (no re-query)");
    CHECK(!store.row(1), "resolved-empty -> nil for drawing");

    // --- Two indices sharing one handle (duplicate track in playlist) ---
    store.bind(2, 0x1000);
    CHECK(store.row(2)->tintRGBA == 0x112233FF, "shared handle decorates both indices");

    // --- Handle invalidation drops entries, keeps bindings ---
    uintptr_t gone[] = {0x1000};
    store.invalidate(gone, 1);
    CHECK(!store.hasEntry(0x1000), "entry dropped on invalidate");
    CHECK(store.hasEntry(0x2000), "other entries survive");
    CHECK(store.isBound(0), "bindings survive handle invalidate");
    CHECK(!store.row(0), "invalidated handle -> nil");

    // --- Global handle invalidation ---
    store.set(0x1000, makeTint(0xFF0000FF));
    store.invalidateAll();
    CHECK(store.entryCount() == 0, "all handle entries dropped");
    CHECK(store.bindingCount() == 3, "bindings survive global invalidate");

    // --- Index bindings clear (playlist changed) ---
    store.set(0x1000, makeTint(0xFF0000FF));
    store.clearBindings();
    CHECK(store.bindingCount() == 0, "bindings cleared");
    CHECK(store.hasEntry(0x1000), "handle cache survives binding clear");
    CHECK(!store.row(0), "cleared binding -> nil");

    // --- Group decorations, including resolved-empty via nil ---
    GroupDecorationData badge;
    badge.badgeText = "-> [Psychill] 0.91";
    store.setGroup(7, badge);
    store.setGroup(8, std::nullopt);
    CHECK(store.isGroupResolved(7), "group 7 resolved");
    CHECK(store.isGroupResolved(8), "group 8 resolved (empty)");
    CHECK(!store.isGroupResolved(9), "group 9 unresolved");
    CHECK(store.group(7) && store.group(7)->badgeText == badge.badgeText, "group badge retrievable");
    CHECK(!store.group(8), "resolved-empty group -> nil");
    store.clearGroups();
    CHECK(!store.isGroupResolved(7), "group cache cleared");

    // --- Icon-only decoration is not empty ---
    RowDecorationData iconOnly;
    iconOnly.iconId = 1;
    CHECK(!iconOnly.isEmpty(), "icon-only decoration is not empty");

    // --- handle() of an index: success and failure ---
    DecorationCache<> store2;
    CHECK(!store2.handle(0), "no handle when unbound");
    store2.bind(0, 0xAAA0);
    CHECK(store2.handle(0) == uintptr_t{0xAAA0},
          "the bound handle");

    // --- Rebinding an index to a different key wins ---
    store2.set(0xAAA0, makeTint(0x11111100));
    store2.bind(0, 0xBBB0);
    store2.set(0xBBB0, makeTint(0x22222200));
    CHECK(store2.row(0)->tintRGBA == 0x22222200,
          "rebound index resolves via the new key");

    // --- Multi-key invalidation drops exactly the given keys ---
    store2.bind(1, 0xCCC0);
    store2.set(0xCCC0, makeTint(0x33333300));
    uintptr_t doomed[] = {0xAAA0, 0xBBB0};
    store2.invalidate(doomed, 2);
    CHECK(!store2.hasEntry(0xAAA0), "multi-invalidate drops first key");
    CHECK(!store2.hasEntry(0xBBB0), "multi-invalidate drops second key");
    CHECK(store2.hasEntry(0xCCC0), "multi-invalidate keeps other keys");

    // --- clearIndexBindings also clears the group cache ---
    store2.setGroup(3, GroupDecorationData());
    CHECK(store2.isGroupResolved(3), "group resolved before binding clear");
    store2.clearBindings();
    CHECK(!store2.isGroupResolved(3), "binding clear drops group cache too");

    TEST_MAIN_END();
}
