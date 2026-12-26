#pragma once
#include "biography/BiographyRules.h"
#include "biography/ShownTrack.h"
#include "common/Input.h"
#include "common/Settings.h"
JL_COMPONENT_BEGIN(biography)
// What the user has set, and the preferences page. The keys and the numbers of the choices are stored: neither ever changes.
inline constexpr const char* kKeyFollow = "foo_jl_biography.follow";
inline constexpr const char* kKeyTextFirst = "foo_jl_biography.text_first";
inline constexpr const char* kKeyTextWikipedia = "foo_jl_biography.text_wikipedia";
inline constexpr const char* kKeyTextLastFm = "foo_jl_biography.text_lastfm";
inline constexpr const char* kKeyTextAudioDb = "foo_jl_biography.text_audiodb";
inline constexpr const char* kKeyLanguage = "foo_jl_biography.language";
inline constexpr const char* kKeyPictures = "foo_jl_biography.pictures";
inline constexpr const char* kKeyPicturesFanartTv = "foo_jl_biography.pictures_fanarttv";
inline constexpr const char* kKeyPicturesAudioDb = "foo_jl_biography.pictures_audiodb";
inline constexpr const char* kKeyPicturesCommons = "foo_jl_biography.pictures_commons";
inline constexpr const char* kKeyPicturesDeezer = "foo_jl_biography.pictures_deezer";
inline constexpr const char* kKeyLogos = "foo_jl_biography.logos";
inline constexpr const char* kKeyTags = "foo_jl_biography.tags";
inline constexpr const char* kKeySimilar = "foo_jl_biography.similar";
inline constexpr const char* kKeyTextSize = "foo_jl_biography.text_size";
inline constexpr const char* kKeyKeepDays = "foo_jl_biography.keep_days";
inline constexpr const char* kKeyPictureLimit = "foo_jl_biography.picture_limit_mb";
inline constexpr const char* kKeyChoices = "foo_jl_biography.choices";   // JSON; empty: none

// A stored number that isn't on offer counts as the default, here and on the page.
Rules readRules(SettingsStore& store, std::span<const std::string> system);   // system: its languages, the best first, as "cs-CZ"
Follow readFollow(SettingsStore& store);
double readTextSize(SettingsStore& store);                         // in points
std::uint64_t readPictureLimit(SettingsStore& store);              // in bytes
std::optional<Follow> followNamed(std::string_view name);          // in a layout: last, playing or selection. Nothing for others

// The page, from top to bottom. A Note is a text of its own, or the label of the switches that follow it on the same line.
struct PageActions { std::function<void()> clearSaved, forgetCorrections; };   // asked for already
inline constexpr std::string_view kRowUsed = "used";               // the Note that says how much is saved: usedText()
std::vector<SettingRow> preferencesRows(PageActions actions);
Prompt questionBefore(const SettingRow& button);                   // the first of its buttons goes on
std::string usedText(std::uint64_t bytes);
JL_COMPONENT_END
