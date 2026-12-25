#include "queue_manager/QueuePreferences.h"
#include "queue_manager/AboutText.h"
#include "queue_manager/QueueConfig.h"
#include "queue_manager/QueueSettings.h"
JL_COMPONENT_BEGIN(queue_manager)

namespace {
SettingRow heading(const char* label) { return {.kind = SettingRow::Kind::Heading, .label = label}; }
SettingRow toggle(const char* key, bool fallback, const char* label, const char* help) {
    return {.kind = SettingRow::Kind::Toggle, .id = key, .label = label, .help = help, .key = storedName(key), .fallback = fallback ? 1.0 : 0.0};
}
}

PreferencesPage preferencesPage(std::function<void(bool on)> setStopAfterQueue) {
    SettingRow stop = toggle(kKeyStopAfterQueue, kDefaultStopAfterQueue, "Stop after queue", "Playback stops when the last queued track finishes");
    stop.write = [set = std::move(setStopAfterQueue)](SettingsStore&, double on) { set(on != 0); };
    SettingRow once = toggle(kKeyStopAfterQueueOnce, kDefaultStopAfterQueueOnce, "Turn off after it stops playback once", "");
    once.enabled = [key = stop.key](SettingsStore& store) { return store.getBool(key, kDefaultStopAfterQueue); };

    PreferencesPage page{.title = kComponentName, .size = {450, 330}, .titleBox = {20, 20, 400, 20}, .rows = {}};
    page.rows = {
        {heading("Appearance"), {20, 48, 200, 17}, {}},
        {toggle(kKeyTransparentBackground, kDefaultTransparentBackground, "Transparent background (glass effect)", "Requires restart to take effect"),
         {36, 70, 350, 20}, {56, 94, 300, 14}},
        {heading("Behavior"), {20, 122, 200, 17}, {}},
        {toggle(kKeyPersistQueue, kDefaultPersistQueue, "Restore queue after restart", "Queued tracks are saved on quit and re-added on launch"),
         {36, 144, 350, 20}, {56, 168, 350, 14}},
        {std::move(stop), {36, 192, 350, 20}, {56, 216, 350, 14}, true},
        {std::move(once), {56, 236, 330, 20}, {}},
    };
    return page;
}

JL_COMPONENT_END
