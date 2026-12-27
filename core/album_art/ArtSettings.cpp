#include "album_art/ArtSettings.h"
#include "common/Json.h"

#include <algorithm>
#include <limits>

JL_COMPONENT_BEGIN(album_art)

namespace {

std::optional<long long> storedNumber(SettingsStore& store, const char* key) {
    constexpr std::int64_t kAbsent = std::numeric_limits<std::int64_t>::min();
    const std::int64_t value = store.getInt(settingKey(key), kAbsent);
    return value == kAbsent ? std::nullopt : std::optional<long long>(value);
}

}  // namespace

std::optional<std::string> storedView(SettingsStore& store, HostSlot slot) {
    std::string view = store.getString(settingKey(viewKey(slot)), "");
    return view.empty() ? std::nullopt : std::optional(std::move(view));
}

void storeView(SettingsStore& store, HostSlot slot, ViewChoice view) { store.setString(settingKey(viewKey(slot)), viewStoredName(view)); }

Slideshow storedSlideshow(SettingsStore& store) {
    return {slideshowOn(storedNumber(store, kSlideshowKey)), slideshowSeconds(storedNumber(store, kSlideshowSecondsKey))};
}

void storeSlideshowOn(SettingsStore& store, bool on) { store.setInt(settingKey(kSlideshowKey), on ? 1 : 0); }
void storeSlideshowSeconds(SettingsStore& store, int seconds) { store.setInt(settingKey(kSlideshowSecondsKey), seconds); }

bool storedSourceOn(SettingsStore& store, const std::string& id) { return store.getBool(sourceKey(id), true); }

SaveManual storedSaveManual(SettingsStore& store) {
    const std::int64_t value = store.getInt(settingKey(kSaveManualKey), 0);
    return value >= 0 && value <= 3 ? static_cast<SaveManual>(value) : SaveManual::Ask;
}
void storeSaveManual(SettingsStore& store, SaveManual where) { store.setInt(settingKey(kSaveManualKey), static_cast<int>(where)); }

CoverName storedCoverName(SettingsStore& store) {
    const std::int64_t value = store.getInt(settingKey(kSaveNameKey), 0);
    return value >= 0 && value <= 2 ? static_cast<CoverName>(value) : CoverName::Cover;
}

AutoMode storedAutoMode(SettingsStore& store) {
    const std::int64_t value = store.getInt(settingKey(kAutoModeKey), 0);
    return value == 1 || value == 2 ? static_cast<AutoMode>(value) : AutoMode::Off;
}

int storedSmallest(SettingsStore& store) {
    const std::int64_t value = store.getInt(settingKey(kSmallestKey), kSmallestDefault);
    return std::ranges::find(kSmallestChoices, value) != std::end(kSmallestChoices) ? static_cast<int>(value) : kSmallestDefault;
}

std::optional<std::vector<std::string>> storedSkipFolders(SettingsStore& store) {
    const std::string key = settingKey(kSkipFoldersKey);
    const SettingsStore::Presence presence = store.presence(key);
    if (presence == SettingsStore::Presence::Absent) return std::vector<std::string>{};
    if (presence == SettingsStore::Presence::Unreadable) return std::nullopt;
    const Result<Json> read = parseJson(store.getString(key, ""));
    const Json::Array* const all = read ? read.value().asArray() : nullptr;
    if (!all) return std::nullopt;
    std::vector<std::string> folders;
    for (const Json& one : *all) {
        const std::string* const folder = one.asString();
        if (!folder || folder->empty()) return std::nullopt;
        folders.push_back(*folder);
    }
    return folders;
}

void storeSkipFolders(SettingsStore& store, const std::vector<std::string>& folders) {
    Json all = Json::array();
    for (const std::string& folder : folders) all.push(Json::string(folder));
    store.setString(settingKey(kSkipFoldersKey), writeJson(all, {.escapeSlashes = false}));
}

void importSaveChoice(SettingsStore& store, const std::function<OldSaveChoice()>& old) {
    if (store.presence(settingKey(kSaveManualKey)) != SettingsStore::Presence::Absent) return;
    const OldSaveChoice choice = old();
    storeSaveManual(store, choice.asks.value_or(true) ? SaveManual::Ask : static_cast<SaveManual>(choice.options & 3));   // nothing to do: asks
}

JL_COMPONENT_END
