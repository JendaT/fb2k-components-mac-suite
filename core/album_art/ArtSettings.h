#pragma once

#include "album_art/CoverWriter.h"
#include "album_art/HeroSettings.h"
#include "common/Settings.h"

JL_COMPONENT_BEGIN(album_art)

// HeroSettings.h's keys and these, in foobar2000's store behind the prefix.
inline constexpr const char* kSettingsPrefix = "foo_jl_album_art.";
inline constexpr const char *kSaveManualKey = "save.manual", *kSaveNameKey = "save.name";
inline std::string settingKey(const std::string& name) { return kSettingsPrefix + name; }
inline std::string sourceKey(const std::string& id) { return settingKey("source." + id); }   // id: ArtworkSource::id

// As it was stored; parseView says whether it is a choice.
std::optional<std::string> storedView(SettingsStore& store, HostSlot slot);
void storeView(SettingsStore& store, HostSlot slot, ViewChoice view);

struct Slideshow { bool on = true; int seconds = kSlideshowSecondsDefault; bool operator==(const Slideshow&) const = default; };
Slideshow storedSlideshow(SettingsStore& store);
void storeSlideshowOn(SettingsStore& store, bool on);
void storeSlideshowSeconds(SettingsStore& store, int seconds);

bool storedSourceOn(SettingsStore& store, const std::string& id);  // whether a source may be asked. Absent: yes

// Where a cover goes that the user saves: kSaveManualKey. The numbers are stored.
enum class SaveManual : int { Ask = 0, Folder = 1, Tags = 2, Both = 3 };
SaveManual storedSaveManual(SettingsStore& store);
void storeSaveManual(SettingsStore& store, SaveManual where);
CoverName storedCoverName(SettingsStore& store);

// What happens when the album that plays has no cover: kAutoModeKey. The numbers are stored; any other is Off.
inline constexpr const char *kAutoModeKey = "auto.mode", *kSmallestKey = "auto.min_pixels", *kSkipFoldersKey = "auto.skip_folders";
enum class AutoMode : int { Off = 0, Show = 1, Save = 2 };           // Show: from CoverCache, and nothing is saved
AutoMode storedAutoMode(SettingsStore& store);
inline constexpr int kSmallestChoices[] = {300, 500, 1000, 1400}, kSmallestDefault = 500;   // pixels of the shorter side
int storedSmallest(SettingsStore& store);

// The folders that automatic covers leave alone with all that is in them, as the host names them. Nothing if they can't be read:
// that is never the same as none.
std::optional<std::vector<std::string>> storedSkipFolders(SettingsStore& store);
void storeSkipFolders(SettingsStore& store, const std::vector<std::string>& folders);

// The choice as versions up to 1.2 kept it, each platform in a store of its own, under these names. It is taken over once and stays there.
struct OldSaveChoice {
    static constexpr const char *kOptionsKey = "ArtworkDefaultSaveOptions", *kAskKey = "ArtworkShowSaveConfirmation";
    std::optional<bool> asks;
    std::int64_t options = 0;                                      // 1: folder, 2: tags
};
void importSaveChoice(SettingsStore& store, const std::function<OldSaveChoice()>& old);

JL_COMPONENT_END
