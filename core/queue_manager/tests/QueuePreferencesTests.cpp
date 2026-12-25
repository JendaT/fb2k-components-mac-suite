#include "queue_manager/QueuePreferences.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::queue_manager;

namespace {
struct Fixture {
    std::unique_ptr<SettingsStore> store = makeMemorySettings();
    std::vector<bool> told;
    PreferencesPage page = preferencesPage([this](bool on) { told.push_back(on); store->setBool("foo_jl_queue_manager.stop_after_queue", on); });
    const SettingRow& row(std::size_t i) const { return page.rows.at(i).row; }
    double value(std::size_t i) { return settingValue(row(i), *store); }
    bool enabled(std::size_t i) { return !row(i).enabled || row(i).enabled(*store); }
};
enum : std::size_t { Glass = 1, Persist = 3, Stop = 4, Once = 5 };
bool same(const Rect& a, const Rect& b) { return a.x == b.x && a.y == b.y && a.w == b.w && a.h == b.h; }
}

TEST(textsAndPlaces) {
    using Kind = SettingRow::Kind;
    struct Expected { Kind kind; const char* label; const char* help; Rect box, helpBox; };
    const std::vector<Expected> expected = {
        {Kind::Heading, "Appearance", "", {20, 48, 200, 17}, {}},
        {Kind::Toggle, "Transparent background (glass effect)", "Requires restart to take effect", {36, 70, 350, 20}, {56, 94, 300, 14}},
        {Kind::Heading, "Behavior", "", {20, 122, 200, 17}, {}},
        {Kind::Toggle, "Restore queue after restart", "Queued tracks are saved on quit and re-added on launch", {36, 144, 350, 20}, {56, 168, 350, 14}},
        {Kind::Toggle, "Stop after queue", "Playback stops when the last queued track finishes", {36, 192, 350, 20}, {56, 216, 350, 14}},
        {Kind::Toggle, "Turn off after it stops playback once", "", {56, 236, 330, 20}, {}},
    };
    Fixture f;
    CHECK_EQ(f.page.title, "Queue Manager");
    CHECK(f.page.size.w == 450 && f.page.size.h == 330);
    CHECK(same(f.page.titleBox, {20, 20, 400, 20}));
    CHECK_EQ(f.page.rows.size(), expected.size());
    for (std::size_t i = 0; i < expected.size(); ++i) {
        CHECK_EQ(f.row(i).kind, expected[i].kind);
        CHECK_EQ(f.row(i).label, expected[i].label);
        CHECK_EQ(f.row(i).help, expected[i].help);
        CHECK(same(f.page.rows[i].box, expected[i].box));
        CHECK(same(f.page.rows[i].help, expected[i].helpBox));
    }
}

TEST(aNewProfile) {
    Fixture f;
    CHECK_EQ(f.value(Glass), 1.0);
    CHECK_EQ(f.value(Persist), 1.0);
    CHECK_EQ(f.value(Stop), 0.0);
    CHECK_EQ(f.value(Once), 0.0);
    CHECK(f.enabled(Glass) && f.enabled(Persist) && f.enabled(Stop));
    CHECK(!f.enabled(Once));
}

TEST(switchesStoreIntegers) {
    Fixture f;
    CHECK(changeSetting(f.row(Glass), *f.store, 0));
    CHECK(changeSetting(f.row(Persist), *f.store, 0));
    CHECK(changeSetting(f.row(Once), *f.store, 1));
    CHECK_EQ(f.store->getInt("foo_jl_queue_manager.transparent_background", -1), 0);
    CHECK_EQ(f.store->getInt("foo_jl_queue_manager.persist_queue", -1), 0);
    CHECK_EQ(f.store->getInt("foo_jl_queue_manager.stop_after_queue_once", -1), 1);
    CHECK_EQ(f.value(Glass), 0.0);
    CHECK_EQ(f.value(Persist), 0.0);
    CHECK_EQ(f.value(Once), 1.0);
    CHECK(f.told.empty());
    CHECK_EQ(f.store->keys("foo_jl_queue_manager.").size(), 3);
}

// Stop After Queue turned on in a menu while the page is open: another switch must not enable "Once" below a switch that
// still shows off.
TEST(onlyStopAfterQueueDecidesWhatIsEnabled) {
    Fixture f;
    for (std::size_t i = 0; i < f.page.rows.size(); ++i) CHECK_EQ(f.page.rows[i].decidesEnabled, i == Stop);
}

TEST(stopAfterQueueGoesThroughItsOwner) {
    Fixture f;
    CHECK(changeSetting(f.row(Stop), *f.store, 1));
    CHECK(f.told == std::vector<bool>({true}));
    CHECK_EQ(f.value(Stop), 1.0);
    CHECK(f.enabled(Once));
    CHECK(changeSetting(f.row(Once), *f.store, 1));
    CHECK(changeSetting(f.row(Stop), *f.store, 0));
    CHECK(f.told == std::vector<bool>({true, false}));
    CHECK(!f.enabled(Once));
    CHECK_EQ(f.value(Once), 1.0);                                  // stays ticked while it's greyed out
}
