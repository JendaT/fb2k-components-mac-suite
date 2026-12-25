#include "common/tests/Check.h"
#include "playback_controls/VolumeMemory.h"
#include <limits>

using namespace jl;
using namespace jl::playback_controls;

namespace {
const std::string kKey = "foo_jl_playback_controls.last_audible_volume";
struct Setup {
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    VolumeMemory memory{store};
};
}

TEST(nothingKnown) {
    Setup s;
    CHECK_EQ(s.memory.audible(), -20.0f);
    s.memory.heard(-100);                                      // silent at start
    s.memory.heard(-120);
    s.memory.heard(std::numeric_limits<float>::quiet_NaN());
    CHECK_EQ(s.memory.audible(), -20.0f);
    s.memory.save();
    CHECK(s.store->keys("foo_jl_playback_controls.").empty());
}

TEST(theLastOneHeard) {
    Setup s;
    s.memory.heard(-10);
    s.memory.heard(-60);
    s.memory.heard(-100);                                      // muted elsewhere
    CHECK_EQ(s.memory.audible(), -60.0f);
    s.memory.heard(0);
    CHECK_EQ(s.memory.audible(), 0.0f);
    s.memory.heard(3);
    CHECK_EQ(s.memory.audible(), 0.0f);
}

TEST(drags) {
    Setup s;
    s.memory.heard(-40);
    s.memory.dragBegan();
    for (const float db : {-60.0f, -95.0f, -100.0f}) s.memory.heard(db);
    CHECK_EQ(s.memory.audible(), -40.0f);
    s.memory.dragEnded(-100);
    s.memory.heard(-100);
    CHECK_EQ(s.memory.audible(), -40.0f);

    s.memory.dragBegan();
    s.memory.heard(-90);
    s.memory.dragEnded(-30);
    CHECK_EQ(s.memory.audible(), -30.0f);
    s.memory.heard(-25);
    CHECK_EQ(s.memory.audible(), -25.0f);
}

TEST(afterARestart) {
    Setup s;
    s.memory.heard(-35);
    CHECK(s.store->keys("foo_jl_playback_controls.").empty());   // not at every report
    s.memory.save();
    VolumeMemory next(s.store);
    next.heard(-100);
    CHECK_EQ(next.audible(), -35.0f);
    next.save();                                               // nothing heard: what is saved stays
    CHECK_EQ(s.store->getFloat(kKey, 7), -35.0);

    const std::pair<double, float> rows[] = {{-100, -20.0f}, {-300, -20.0f}, {40, 0.0f}, {-1.5, -1.5f}};
    for (const auto& [saved, expected] : rows) {
        s.store->setFloat(kKey, saved);
        CHECK_EQ(VolumeMemory(s.store).audible(), expected);
    }
}
