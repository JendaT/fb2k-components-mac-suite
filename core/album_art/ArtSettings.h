#pragma once

#include "album_art/CoverWriter.h"
#include "album_art/HeroSettings.h"
#include "common/Settings.h"

JL_COMPONENT_BEGIN(album_art)

// HeroSettings.h's keys in foobar2000's store, behind this prefix.
inline constexpr const char* kSettingsPrefix = "foo_jl_album_art.";

// As it was stored; parseView says whether it is a choice.
std::optional<std::string> storedView(SettingsStore& store, HostSlot slot);
void storeView(SettingsStore& store, HostSlot slot, ViewChoice view);

struct Slideshow { bool on = true; int seconds = kSlideshowSecondsDefault; bool operator==(const Slideshow&) const = default; };
Slideshow storedSlideshow(SettingsStore& store);
void storeSlideshowOn(SettingsStore& store, bool on);
void storeSlideshowSeconds(SettingsStore& store, int seconds);

// Where a cover goes that the user saves: "save.manual". The numbers are stored.
enum class SaveManual : int { Ask = 0, Folder = 1, Tags = 2, Both = 3 };
SaveManual storedSaveManual(SettingsStore& store);
void storeSaveManual(SettingsStore& store, SaveManual where);
CoverName storedCoverName(SettingsStore& store);                   // "save.name"

// The choice as versions up to 1.2 kept it, each platform in a store of its own, under these names. It is taken over once and stays there.
struct OldSaveChoice {
    static constexpr const char *kOptionsKey = "ArtworkDefaultSaveOptions", *kAskKey = "ArtworkShowSaveConfirmation";
    std::optional<bool> asks;
    std::int64_t options = 0;                                      // 1: folder, 2: tags
};
void importSaveChoice(SettingsStore& store, const std::function<OldSaveChoice()>& old);

JL_COMPONENT_END
