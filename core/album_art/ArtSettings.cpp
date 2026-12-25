#include "album_art/ArtSettings.h"

#include <limits>

JL_COMPONENT_BEGIN(album_art)

namespace {

std::string full(const std::string& key) { return kSettingsPrefix + key; }

std::optional<long long> storedNumber(SettingsStore& store, const char* key) {
    constexpr std::int64_t kAbsent = std::numeric_limits<std::int64_t>::min();
    const std::int64_t value = store.getInt(full(key), kAbsent);
    return value == kAbsent ? std::nullopt : std::optional<long long>(value);
}

}  // namespace

std::optional<std::string> storedView(SettingsStore& store, HostSlot slot) {
    std::string view = store.getString(full(viewKey(slot)), "");
    return view.empty() ? std::nullopt : std::optional(std::move(view));
}

void storeView(SettingsStore& store, HostSlot slot, ViewChoice view) { store.setString(full(viewKey(slot)), viewStoredName(view)); }

Slideshow storedSlideshow(SettingsStore& store) {
    return {slideshowOn(storedNumber(store, kSlideshowKey)), slideshowSeconds(storedNumber(store, kSlideshowSecondsKey))};
}

void storeSlideshowOn(SettingsStore& store, bool on) { store.setInt(full(kSlideshowKey), on ? 1 : 0); }
void storeSlideshowSeconds(SettingsStore& store, int seconds) { store.setInt(full(kSlideshowSecondsKey), seconds); }

JL_COMPONENT_END
