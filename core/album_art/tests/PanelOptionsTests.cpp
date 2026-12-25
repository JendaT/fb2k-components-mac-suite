#include "album_art/PanelOptions.h"
#include "common/tests/Check.h"

using namespace jl::album_art;
using jl::HostSlot;

TEST(nothingGiven) {
    const PanelOptions o = panelOptions({});
    CHECK(o.type == ArtworkType::Front && !o.typeGiven && !o.view && !o.square && !o.zoomable && o.slot == HostSlot::Classic);
}

TEST(allGiven) {
    const PanelOptions o = panelOptions({{"type", "BACK"}, {"view", "Hero"}, {"square", ""}, {"zoomable", "no"}, {"jl_host", "shell"}, {"jl_slot", "page"}});
    CHECK(o.type == ArtworkType::Back && o.typeGiven && o.square && o.zoomable && o.slot == HostSlot::Page);
    CHECK_EQ(o.view, std::optional<std::string>("Hero"));
}

TEST(aTypeCountsUnlessEmpty) {
    CHECK(!panelOptions({{"type", ""}}).typeGiven);
    CHECK(panelOptions({{"type", "poster"}}).typeGiven);
    CHECK(panelOptions({{"type", "poster"}}).type == ArtworkType::Front);
}

TEST(namesAreExact) {
    const PanelOptions o = panelOptions({{"Type", "back"}, {"Square", ""}});
    CHECK(o.type == ArtworkType::Front && !o.square);
}
