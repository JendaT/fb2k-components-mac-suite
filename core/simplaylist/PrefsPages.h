//
//  PrefsPages.h
//  foo_simplaylist_mac
//
//  SimPlaylist's preferences page, what the list looks like, and the Behavior page under it, what it does: their cards,
//  rows, texts, what each row shows and stores, when it takes input, and who has to hear of a change. The platform adds
//  controls. Rows work on any store, so also on a draft that waits for an Apply button.
//
//  Of a row's SettingRow: the label is the heading above a pop-up, field or slider, or the title of a checkbox or button; the help is the hint under
//  it; a Text's prompt is its placeholder. A Heading within a card opens a part of it. The ids of settings are their keys
//  without the prefix (PrefsControls.h).
//
//  A row with an empty key stores no setting of its own, and a reset leaves it alone: the group presets are the user's.
//  What a row shows and whether it takes input is only read: asking writes nothing, on a damaged list of presets neither.
//
//  Unit tested in tests/PrefsPagesTests.cpp.
//

#pragma once

#include "ConfigIO.h"
#include "DisplayStyleOptions.h"
#include "GroupPresets.h"
#include "PatternWarnings.h"
#include "PlaylistRef.h"
#include "PrefsLayout.h"
#include "common/Settings.h"

#include <array>
#include <span>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// Rows that aren't settings of PrefsControls.h
namespace prefs_row {
inline constexpr const char *kPreset = "preset";
inline constexpr const char *kHeaderPattern = "header_pattern";
inline constexpr const char *kGroupPatternOn = "grouping_pattern_enabled";
inline constexpr const char *kGroupPattern = "grouping_pattern";
inline constexpr const char *kSubgroupPattern = "subgroup_pattern";
inline constexpr const char *kLibrarySortPattern = "library_selection_sort_pattern";
inline constexpr const char *kClearArtCache = "clear_art_cache";            // its status is coverCacheText
inline constexpr const char *kWelcomeSheet = "welcome_sheet";
inline constexpr const char *kLayoutLinesNote = "layout_lines";
inline constexpr const char *kLayoutLinePlaylist = "layout_line_playlist";
inline constexpr const char *kCopyLayoutLine = "copy_layout_line";
inline constexpr const char *kBrowsing = "jl.browsing.enabled";             // the suite's key, whole
inline constexpr const char *kPanelLines = "panel_lines";
inline constexpr const char *kCopySearchLine = "copy_search_line";
inline constexpr const char *kCopyBrowserLine = "copy_browser_line";
inline constexpr const char *kCopyNowPlayingLine = "copy_nowplaying_line";
inline constexpr const char *kCopyFileInfoLine = "copy_fileinfo_line";
}  // namespace prefs_row
namespace prefs_card {
inline constexpr const char *kGrouping = "card.grouping";
inline constexpr const char *kDisplayStyle = "card.display_style";
inline constexpr const char *kTrackLines = "card.track_lines";
inline constexpr const char *kAlbumArt = "card.album_art";
inline constexpr const char *kLayoutLines = "card.layout_lines";
inline constexpr const char *kBehavior = "card.behavior";
inline constexpr const char *kBrowsingSearch = "card.browsing_search";
}  // namespace prefs_card

enum class Tell {
    Nobody,       // it's read where it's used
    Settings,     // the panels: settings changed
    Redraw,       // the panels: draw again
    SortLibrary,  // the library selection is sorted again
    Browsing,     // the play router, which stores the switch itself on the Mac
};

struct PrefsRow {
    SettingRow row;
    Tell tell = Tell::Nobody;
    std::string helpTopic, helpMarkup;         // of a (?) after the label, in HelpMarkup.h's markup; none if empty
    std::string toolTip;
    int hintLines = 1;                         // the height kept for the hint
    bool warns = false;                        // the hint is a warning
    bool under = false;                        // belongs to the checkbox above it
    bool status = false;                       // a button with a text left of it that the page fills in
    std::optional<PatternUse> pattern;         // a Text with a line under it: patternLine
    std::function<std::string(SettingsStore &)> readPattern;
    std::function<void(SettingsStore &, const std::string &)> writePattern;
};

struct PrefsCard {
    std::string id, title;
    std::string helpTopic, helpMarkup;
    std::array<int, prefs_layout::kMaxColumns - prefs_layout::kMinColumns + 1> column{};   // on a page of two, three and four
    std::vector<PrefsRow> rows;
};

struct PrefsPage {
    std::string title;
    int mostColumns = prefs_layout::kMinColumns;
    std::vector<PrefsCard> cards;              // in reading order; in a column they stack in it
};

// The pop-ups' items are asked for once. A page that fills them itself, or has none, gives nothing; changeRow then refuses
// every preset, so such a page switches with PresetEditor::choose, or puts the names into the row's choices.
PrefsPage mainPrefsPage(const std::vector<std::string> &presetNames = {}, const std::vector<std::string> &playlistNames = {});
PrefsPage behaviorPrefsPage();
// Without the rows and cards of these ids: what a platform lacks. A part or a card that loses all its rows goes too.
void leaveOut(PrefsPage &page, std::span<const std::string_view> ids);

const PrefsRow *findRow(const PrefsPage &page, std::string_view id);
// All in one list, each card behind a Heading of its own, for a page that draws a plain one. Not the rows of the group
// presets: a plain reset would switch the preset and untick its group pattern. They are for a part of the page of its own,
// from the PrefsPage's rows and PresetEditor.
std::vector<SettingRow> settingRows(const PrefsPage &page);

// Stores a value as the row's control gives it. Whether the row's Tell has to hear of it: not if it was refused, nor for
// the rows that leave a setting alone which has the value already.
bool changeRow(const PrefsRow &row, SettingsStore &store, double value);
// The settings of the page at their defaults, but not the group presets. The keys that were written: also the group
// column's width if the art needed more. A width that a larger art left behind stays, as after the slider: it's a column's,
// which the user may have dragged there.
std::vector<std::string> resetPage(const PrefsPage &page, SettingsStore &store);
// Who has to hear of these full keys, each once: for a page that stores them all at the end.
std::vector<Tell> tellsFor(std::span<const std::string> keys);

// Which of Display Style's rows take input: Rows' and Grid's options while a panel can show that style, List's settings while one can
// show List, and the header spacing only for the headers with a height of their own.
struct StyleRowsEnabled {
    bool rowsGroupHeaders = false, gridTileSize = false, headerDisplay = false, headerSpacing = false, albumSpacing = false;
    bool operator==(const StyleRowsEnabled &) const = default;
};
StyleRowsEnabled styleRowsEnabled(StylesInUse styles, std::int64_t headerDisplayStyle);

// The cards' places, from each one's height.
struct PlacedCards {
    std::vector<Point> at;                     // each card's top left corner
    std::vector<double> bottoms;               // each column's; a column with no card ends where a first card's gap would start
    double lowest = 0;
};
PlacedCards placeCards(const PrefsPage &page, std::span<const double> heights, int columns);

// The line under a pattern's field and what goes below it: a typo's warning with a button that replaces it, or the row's
// help, its fixed line, or the preview, with a note on a field in it. Nothing under a grouping pattern that isn't in use.
struct PatternLine {
    std::string line;
    bool warning = false;
    std::string note, replaceTitle;            // at most one of them
    bool operator==(const PatternLine &) const = default;
};
PatternLine patternLine(PatternUse use, std::string_view fixedLine, std::string_view pattern, std::string_view preview, bool enabled);
// Every line but a preview that can show there, for the height to keep.
std::vector<std::string> fixedPatternLines(const PrefsRow &row);
// A pattern's text for a track as the preview shows it: in one line, cut behind 200 UTF-16 units.
std::string previewOf(std::string_view formatted);

// The playlists of Layout Lines' pop-up, in tab order.
struct LinePlaylist {
    std::string name, line;                    // the name as it shows; the line that Copy Line copies
};
LinePlaylist linePlaylist(std::string_view name, const PlaylistRef &playlist);

std::string coverCacheText(std::uint64_t bytes);
std::string artSizeText(std::int64_t size);   // right of the slider's heading

// The album art's slider: during a drag the group column's width goes by the width from before it, so that the column
// comes back with the art instead of staying at the widest the drag reached.
class ArtSizeDrag {
public:
    void change(SettingsStore &store, std::int64_t size, bool dragging);

private:
    std::optional<double> m_before;
};

// The group presets' config over a store such as a draft. It can't tell a lost write.
simplaylist_config::ConfigIO configIOOver(SettingsStore &store);
// The active preset's number, 0 for a stored one out of range.
std::size_t activePreset(const std::vector<presets::Preset> &list, std::int64_t stored);

JL_COMPONENT_END
