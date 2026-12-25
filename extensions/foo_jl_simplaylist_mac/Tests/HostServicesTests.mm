//
//  HostServicesTests.mm
//  foo_simplaylist_mac
//
//  Unit tests for hostSettings() as a probe build has it: while the config overlay is on, no erase reaches the real store,
//  and presence says what the reads say. The overlay is the probe's own class; the store is in memory. Run by
//  Scripts/build.sh.
//
// TEST_CFLAGS: -DSIMPLAYLIST_PROBE=1 -I@PROJECT@/Tests/FakeSdk -iquote@PROJECT@/Tests/FakeSdk
// TEST_DEPS: src/Integration/HostServices.mm
// TEST_FRAMEWORKS: AppKit
//

#include "../src/Integration/HostServices.h"

#include "../src/Core/ConfigHelper.h"
#include "../src/Core/OpenPathProbeCore.h"
#include "Services.h"
#include "TestHarness.h"
#include "fb2k/SdkServices.h"

#include <memory>
#include <string>

namespace {

jl::SettingsStore &realStore() {
    static jl::SettingsStore *store = jl::makeMemorySettings().release();
    return *store;
}

spl_probe::ConfigOverlay &overlay() {
    static auto *overlay = new spl_probe::ConfigOverlay();
    return *overlay;
}

}  // namespace

namespace spl_probe {
bool configOverlayReadInt(const char *key, int64_t *out) { return overlay().readInt(key, out); }
bool configOverlayReadString(const char *key, std::string *out) { return overlay().readString(key, out); }
bool configOverlayWriteInt(const char *key, int64_t value) { return overlay().writeInt(key, value); }
bool configOverlayWriteString(const char *key, const char *value) { return overlay().writeString(key, value); }
}  // namespace spl_probe

JL_BEGIN
namespace fb2kx {
std::shared_ptr<SettingsStore> makeSettingsStore() { return {&realStore(), [](SettingsStore *) {}}; }
void setForeignCatch(ForeignCatch) {}
}  // namespace fb2kx
std::shared_ptr<Executor> makeExecutor() { return nullptr; }
JL_END

namespace {

using Presence = jl::SettingsStore::Presence;

void testKey(const std::string &key, const std::string &overlayKey) {
    jl::SettingsStore &settings = simplaylist::hostSettings();
    overlay().setOn(false);
    realStore().setString(key, "real");
    CHECK(settings.presence(key) == Presence::Present, "off: the real store's text is there");

    overlay().setOn(true);
    CHECK(settings.presence(key) == Presence::Present, "on, without the key: still the real store's");
    settings.erase(key);
    CHECK(realStore().getString(key, "") == "real", "on: an erase leaves the real store as it was");
    CHECK(settings.getString(key, "none") == "none", "and the text reads as missing");
    CHECK(settings.presence(key) == Presence::Absent, "so it is absent");
    settings.setString(key, "trial");
    CHECK(settings.presence(key) == Presence::Present, "written again, it's there");
    overlay().remove(overlayKey);

    realStore().erase(key);
    CHECK(settings.presence(key) == Presence::Absent, "nowhere: absent");
    settings.setInt(key, 0);
    CHECK(settings.presence(key) == Presence::Present, "a number the overlay holds is there, 0 too");
    CHECK(realStore().presence(key) == Presence::Absent, "and only there");
    overlay().remove(overlayKey);

    overlay().setOn(false);
    realStore().setString(key, "real");
    settings.erase(key);
    CHECK(realStore().presence(key) == Presence::Absent, "off: an erase goes to the real store");
}

void testPin() {
    g_context = "a pinned key";
    overlay().pinInt("pinned", 1);
    CHECK(simplaylist::hostSettings().presence(simplaylist_config::getFullKey("pinned")) == Presence::Present,
          "is there, whether the overlay is on or not");
}

}  // namespace

int main() {
    g_context = "a key of SimPlaylist's";
    testKey(simplaylist_config::getFullKey("some_text"), "some_text");
    g_context = "a key of the suite's";
    testKey("jl.some.text", "jl.some.text");
    testPin();
    TEST_MAIN_END();
}
