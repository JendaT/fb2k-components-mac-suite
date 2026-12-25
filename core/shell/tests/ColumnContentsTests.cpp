//
//  ColumnContentsTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/ColumnContents.h"

using namespace jl;
using namespace jl::shell;

namespace {

using Names = std::vector<std::string>;

/// "-1 a0 b+ ~2": removed, reused, new, parked.
std::string plan(const Names& existing, const Names& elements, const Names& keep) {
    const PanePlan p = planPane(existing, elements, keep);
    std::string out;
    const auto add = [&](const std::string& t) { out += (out.empty() ? "" : " ") + t; };
    for (const std::size_t i : p.remove) add("-" + std::to_string(i));
    for (const auto& panel : p.panels) add(panel.element + (panel.existing ? std::to_string(*panel.existing) : "+"));
    for (const std::size_t i : p.park) add("~" + std::to_string(i));
    return out;
}

struct Fixture {
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    ShellConfig config{store};
    ColumnContents column{config, {"spectrum"}, {}, ""};
    std::string folds() const { return config.loadString(keys::kPaneOpenPages, "absent"); }
};

const Names kPages{"simplaylist", "jl_search", "albumart_ext"};

}  // namespace

TEST(panelsStayComeGoAndPark) {
    CHECK_EQ(plan({}, {"a", "b"}, {}), "a+ b+");
    CHECK_EQ(plan({"a", "b"}, {"b", "c"}, {}), "-0 b1 c+");
    CHECK_EQ(plan({"a", "b"}, {"b"}, {"a", "b"}), "b1 ~0");
    CHECK_EQ(plan({"b", "a"}, {"a", "b"}, {"b", "a"}), "a1 b0");  // a was parked
    CHECK_EQ(plan({"a", "b", "c"}, {}, {"c", "a"}), "-1 ~2 ~0");
    CHECK_EQ(plan({"a"}, {}, {"b"}), "-0");  // nothing is created to be parked
    CHECK_EQ(plan({"a"}, {}, {}), "-0");
}

TEST(aRepeatedNameUsesAPanelOnce) {
    CHECK_EQ(plan({"a"}, {"a", "a"}, {"a"}), "a0 a+");
    CHECK_EQ(plan({"a", "a"}, {"a", "a"}, {}), "-1 a0 a+");
    CHECK_EQ(plan({"a", "b"}, {}, {"a", "a", "b"}), "~0 ~1");
}

TEST(kindsFollowTheElement) {
    const PanePlan p = planPane({}, {"spectrum", "vectorscope"}, {});
    CHECK(p.panels[0].kind == paneKindOf("spectrum") && p.panels[1].kind == paneKindOf("vectorscope"));
    CHECK(p.panels[0].kind != p.panels[1].kind);
}

TEST(changesAndTheOverlay) {
    Fixture f;
    CHECK(!f.column.set({"spectrum"}, {}, "").any());
    CHECK(f.column.set({"spectrum"}, {"vectorscope"}, "").pane);
    const auto change = f.column.set({"spectrum"}, {"vectorscope"}, "spectrogram");
    CHECK(!change.pane && change.overlay);
    CHECK(f.column.overlayShown(true) && !f.column.overlayShown(false));
    CHECK(f.column.set({}, {}, "spectrogram").pane);
    CHECK(f.column.hasPane());
    f.column.set({}, {}, "");
    CHECK(!f.column.hasPane() && !f.column.overlayShown(true));
}

TEST(theOverlaySlot) {
    using Slot = ColumnContents::OverlaySlot;
    Fixture f;
    CHECK(f.column.overlaySlot(std::nullopt) == Slot::Keep);
    CHECK(f.column.overlaySlot("spectrogram") == Slot::Keep);
    f.column.set({}, {}, "spectrogram");
    CHECK(f.column.overlaySlot(std::nullopt) == Slot::Create);
    CHECK(f.column.overlaySlot("spectrogram") == Slot::Keep);
    CHECK(f.column.overlaySlot("spectrum") == Slot::Replace);
}

TEST(foldsFollowPagesOnlyBesideABrowserPage) {
    Fixture f;
    f.config.saveBool(keys::kPaneOpen, true);
    CHECK(f.column.foldForPage(kPages, "simplaylist") == true);
    CHECK(f.column.foldForPage(kPages, "jl_search") == false);
    CHECK(!f.column.foldForPage({"simplaylist", "albumart_ext"}, "simplaylist"));
    CHECK(!f.column.foldForPage({}, "simplaylist"));
    f.column.set({"spectrum"}, {}, "spectrogram");
    CHECK(!f.column.foldForPage(kPages, "simplaylist"));
    f.column.set({}, {}, "");
    CHECK(!f.column.foldForPage(kPages, "simplaylist"));
    CHECK_EQ(f.folds(), "absent");
}

TEST(aToggleMovesNoOtherPage) {
    Fixture f;
    f.config.saveBool(keys::kPaneOpen, true);
    const bool shared = f.column.sharedOpen();
    f.config.saveBool(keys::kPaneOpen, false);  // the toggle
    f.column.rememberFold(kPages, "simplaylist", false, shared);
    CHECK_EQ(f.folds(), "albumart_ext=1,jl_search=0,simplaylist=0");
    CHECK(f.column.foldForPage(kPages, "albumart_ext") == true);
    CHECK(f.column.foldForPage(kPages, "simplaylist") == false);
}

TEST(aToggleThatIsNotRemembered) {
    Fixture f;
    f.column.rememberFold(kPages, "", true, false);
    f.column.rememberFold({"simplaylist"}, "simplaylist", true, false);
    f.column.set({}, {}, "spectrogram");
    f.column.rememberFold(kPages, "simplaylist", true, false);
    CHECK_EQ(f.folds(), "absent");
}
