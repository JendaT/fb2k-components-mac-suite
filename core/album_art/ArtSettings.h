#pragma once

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

JL_COMPONENT_END
