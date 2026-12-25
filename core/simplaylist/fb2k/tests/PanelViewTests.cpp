//
//  PanelViewTests.cpp
//  foo_simplaylist_mac
//
//  What the border's values decide by themselves: where a panel counts as shown, and what planDrop leaves of a drop whose
//  data only the host can read; and the parts handed on beside it (PanelParts.h).
//

#include "common/tests/Check.h"
#include "fb2k/tests/FakeHost.h"
#include "simplaylist/fb2k/PanelParts.h"
#include "simplaylist/fb2k/PanelView.h"

using namespace jl;
using namespace jl::simplaylist;

namespace {

struct HostDrop : PanelDrop {
    std::optional<drag::OrderedDrop> carried;
    bool ours() const override { return false; }
    bool hasEntities() const override { return carried.has_value(); }
    bool hasTracks() const override { return true; }
    bool hasFiles() const override { return false; }
    std::optional<drag::OrderedDrop> entities() override { return carried; }
};

}  // namespace

TEST(scene_a_tab_in_the_background_is_not_shown) {
    PanelScene scene{.inWindow = true, .windowShown = true, .hasArea = true};
    CHECK(scene.shown() && scene.onScreen());
    scene.hidden = true;
    CHECK(!scene.shown() && !scene.onScreen());
}

TEST(scene_one_wholly_cut_off_is_shown_and_not_on_screen) {
    const PanelScene scene{.inWindow = true, .windowShown = true};
    CHECK(scene.shown());
    CHECK(!scene.onScreen());
    CHECK(!PanelScene{}.shown());
}

TEST(scene_a_minimised_window_shows_nothing) {
    PanelScene scene{.inWindow = true, .windowShown = true, .windowMinimised = true, .hasArea = true};
    CHECK(!scene.shown() && !scene.onScreen());
    scene.windowMinimised = false;
    CHECK(scene.shown() && scene.onScreen());
}

TEST(drop_of_the_hosts_own_formats_is_left_to_the_host) {
    host();
    HostDrop drop;
    CHECK(!planDrop(drop, false, false));
    CHECK_EQ(drop.tracks().get_count(), size_t(0));
    CHECK(!drop.resolveFiles([](metadb_handle_list) {}));
}

TEST(drop_with_entities_is_planned_without_the_host) {
    host();
    HostDrop drop;
    drop.carried = drag::OrderedDrop{{"file:///m/a.flac"}, {0}, true, 0};
    const std::optional<DropPlan> plan = planDrop(drop, false, false);
    CHECK(plan.has_value());
    if (!plan) return;
    CHECK(plan->kind == DropPlan::Kind::Locations);
    CHECK(plan->paths == std::vector<std::string>{"file:///m/a.flac"});
}

TEST(parts_can_be_handed_on_by_the_borders_own_pointer) {
    Notices notices;
    PanelParts made;
    made.notices = &notices;
    const std::shared_ptr<const PanelParts> parts = std::make_shared<PanelParts>(std::move(made));
    int heard = 0;
    const Notices::Token token = parts->notices->observe(Notice::Kind::Columns, [&](const Notice &) { heard++; });
    parts->notices->post({.kind = Notice::Kind::Columns});
    CHECK_EQ(heard, 1);
    CHECK_EQ(parts->copiesDrop, unsigned(ModAlt));
}
