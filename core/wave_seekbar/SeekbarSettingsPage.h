//
//  SeekbarSettingsPage.h
//  foo_wave_seekbar_mac
//
//  The preferences page as data, and the texts of its cache card.
//
//  A Heading opens a card. A Note with a label names the rows on its line, or
//  else the lines below it; one with only a help text is a hint of its own.
//  The help of any other row is the hint below its line.
//

#pragma once

#include "common/Input.h"
#include "common/Settings.h"

JL_COMPONENT_BEGIN(wave_seekbar)

// The rows that a page treats apart
namespace rowid {
inline constexpr const char *kCategory = "render_category";     // like kDesign it has room for two lines of hint
inline constexpr const char *kDesign = "design";
inline constexpr const char *kResetDesign = "reset_design";
inline constexpr const char *kStyle = "waveform_style";         // its hint is styleHint
inline constexpr const char *kTheme = "theme";
inline constexpr const char *kPhraseMarkers = "phrase_markers"; // BPM Analyzer's gate comes after the rows under it
inline constexpr const char *kPhraseFollowGrid = "phrase_follow_grid";
inline constexpr const char *kCache = "cache";                  // the card, across the page
inline constexpr const char *kClearCache = "clear_cache";
inline constexpr const char *kClearMissing = "clear_missing";
inline constexpr const char *kCacheStatus = "cache_status";
}

// The GPU designs, from the platform that has them
struct DesignParamInfo {
    std::string name, label;
    float low = 0, high = 1, fallback = 0;
};
struct DesignInfo {
    std::string slug;
    int number = 0;
    std::string title, tagline;
    std::vector<DesignParamInfo> params;
    bool readsWaveColour = false, readsBackground = false;
};
struct DesignChoice {
    std::vector<std::string> categories;        // by their stored number; the first is Classic, the seekbar's own drawing
    int category = 0;                           // the chosen one
    std::vector<DesignInfo> designs;            // of that category
    std::size_t design = 0;                     // the chosen one of these
    bool classic() const { return category == 0; }
    const DesignInfo *chosen() const { return category > 0 && design < designs.size() ? &designs[design] : nullptr; }
};

// Without beat grids (BPM Analyzer) their group can't be changed. A design in
// place of Classic has its own params, and no use for the played part and the
// zoom. No categories: only Classic, which then needn't be chosen.
std::vector<SettingRow> settingsPage(bool haveBeatGrids, const DesignChoice &designs = {});

// The cards by id, column by column from the left; the cache comes below all.
// The columns come out about equally tall either way.
std::vector<std::vector<std::string>> cardColumns(int columns, bool classic = true);

// It goes with the row before it, a step in from the edge
bool isUnder(const SettingRow &row);
// A change of it gives the page other rows: build it again
bool rebuildsPage(const SettingRow &row);
// One of a design's sliders: only the design shows it, so its change is told
// to designParamsChanged and not to all that reads the settings
bool isDesignParam(const SettingRow &row);
void resetDesign(const std::vector<SettingRow> &rows, SettingsStore &store);
// A change of it is told to the seekbars
bool showsInSeekbars(const SettingRow &row);
// The rows that show another value after a change of `row`, by id. What they
// let the user do may change with any row.
std::vector<std::string> alsoChanged(const SettingRow &row);

// What the style looks like, below its menu
std::string styleHint(SettingsStore &store);

// The cache card
std::string cacheStatus(std::uint64_t bytes, std::uint64_t tracks, std::uint64_t withDetail);
Prompt clearCachePrompt();                  // button 0 clears
Prompt missingFilesPrompt(std::uint64_t removed, std::uint64_t bytes);

JL_COMPONENT_END
