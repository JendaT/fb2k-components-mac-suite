//
//  PrefsPages.cpp
//  foo_simplaylist_mac
//
//  See PrefsPages.h.
//

#include "PrefsPages.h"

#include "BrowsingPrefs.h"
#include "ConfigDefaults.h"
#include "ConfigValues.h"
#include "KindStyle.h"
#include "LocalScope.h"
#include "PanelHostParams.h"
#include "PrefsControls.h"
#include "PrefsRules.h"
#include "PrefsText.h"
#include "SettingsReader.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

using namespace simplaylist_config;
using namespace prefs_text;
using Kind = SettingRow::Kind;

namespace {

PrefsRow rowOf(Kind kind, const char *id, const char *label, const char *hint = "") {
    PrefsRow out;
    out.row.kind = kind;
    out.row.id = id;
    out.row.label = label;
    out.row.help = hint;
    return out;
}

Tell tellOf(PrefsControl::Notify notify) {
    switch (notify) {
        case PrefsControl::Notify::Settings: return Tell::Settings;
        case PrefsControl::Notify::Redraw: return Tell::Redraw;
        case PrefsControl::Notify::Immediate: return Tell::SortLibrary;
        case PrefsControl::Notify::None: break;
    }
    return Tell::Nobody;
}

// A row of PrefsControls.h: its key, its default and whom it tells are from there.
PrefsRow setting(const char *id, const char *label, const char *hint = "") {
    const PrefsControl &control = *prefsControlById(id);
    PrefsRow out = rowOf(control.kind == PrefsControl::Kind::Popup      ? Kind::Choice
                         : control.kind == PrefsControl::Kind::Checkbox ? Kind::Toggle
                                                                        : Kind::Slider,
                         id, label, hint);
    out.row.key = getFullKey(control.key);
    out.row.fallback = (double)control.defaultValue;
    out.tell = tellOf(control.notify);
    return out;
}

// A pop-up whose items are the values from 0 on. A stored value outside them shows the nearest item.
PrefsRow choice(const char *id, const char *label, std::span<const char *const> items, const char *hint = "") {
    PrefsRow out = setting(id, label, hint);
    for (const char *item : items) out.row.choices.emplace_back((std::int64_t)out.row.choices.size(), item);
    out.row.read = [key = out.row.key, fallback = (std::int64_t)out.row.fallback,
                    last = (std::int64_t)items.size() - 1](SettingsStore &store) {
        return (double)std::clamp<std::int64_t>(store.getInt(key, fallback), 0, last);
    };
    return out;
}

// A pop-up that shows a stored value it doesn't know as another one.
PrefsRow choice(const char *id, const char *label, std::span<const char *const> items, const char *hint,
                std::function<std::int64_t(std::int64_t)> accepted) {
    PrefsRow out = choice(id, label, items, hint);
    out.row.read = [key = out.row.key, fallback = (std::int64_t)out.row.fallback, accepted = std::move(accepted)](SettingsStore &store) {
        return (double)accepted(store.getInt(key, fallback));
    };
    return out;
}

// The Style pop-up, or a style's options.
PrefsRow styleChoice(const char *id, const char *label, DisplayStylePrefsControl control, std::int64_t (*shown)(SettingsStore &),
                     const char *hint = "") {
    PrefsRow out = setting(id, label, hint);
    for (std::int64_t item = 0; const std::optional<DisplayStyleKeyWrite> write = prefsItemKeyWrite(control, item); item++) {
        out.row.choices.emplace_back(write->value, prefsItemTitle(control, item));
    }
    out.row.read = [shown](SettingsStore &store) { return (double)shown(store); };
    return out;
}

PrefsRow kindChoice(const char *id, const char *label, PlaylistKind kind, const char *hint = "") {
    PrefsRow out = setting(id, label, hint);
    for (std::int64_t item = 0; item < (std::int64_t)kKindPopupItemCount; item++) {
        out.row.choices.emplace_back(*kindPopupItemValue(item), kindPopupItemTitle(item));
    }
    out.row.read = [kind](SettingsStore &store) { return (double)readKindStyle(store, kind); };
    return out;
}

StyleRowsEnabled styleRowsIn(SettingsStore &store) {
    return styleRowsEnabled(kindStylesInUse(readDisplayStyle(store), readKindStyle(store, PlaylistKind::Linked),
                                            readKindStyle(store, PlaylistKind::Search), readKindStyle(store, PlaylistKind::Radio)),
                            std::clamp<std::int64_t>(readInt(store, kHeaderDisplayStyle, kDefaultHeaderDisplayStyle), 0, 3));
}

PrefsRow enabledWith(PrefsRow row, bool StyleRowsEnabled::*which) {
    row.row.enabled = [which](SettingsStore &store) { return styleRowsIn(store).*which; };
    return row;
}

PrefsRow withHelp(PrefsRow row, const char *topic, const char *markup) {
    row.helpTopic = topic;
    row.helpMarkup = markup;
    return row;
}

PrefsRow withToolTip(PrefsRow row, const char *tip) {
    row.toolTip = tip;
    return row;
}

PrefsRow withHintLines(PrefsRow row, int lines) {
    row.hintLines = lines;
    return row;
}

PrefsRow part(const char *id, const char *title) { return rowOf(Kind::Heading, id, title); }
PrefsRow button(const char *id, const char *title) { return rowOf(Kind::Button, id, title); }

// --- The group presets over a store ---

struct StoredPresets {
    std::vector<presets::Preset> list;
    std::size_t active = 0;

    presets::Preset *current() { return active < list.size() ? &list[active] : nullptr; }
};

StoredPresets loadPresets(SettingsStore &store) {
    presets::Store stored(configIOOver(store));
    StoredPresets out{stored.read(), 0};
    out.active = activePreset(out.list, stored.loadActiveIndex());
    return out;
}

void editPreset(SettingsStore &store, const std::function<void(presets::Preset &)> &edit) {
    StoredPresets stored = loadPresets(store);
    presets::Preset *const preset = stored.current();
    if (!preset) return;
    edit(*preset);
    presets::Store(configIOOver(store)).save(stored.list, (std::int64_t)stored.active);
}

bool groupPatternUsed(const presets::Preset &preset) {
    return groupPatternOn(preset.groupingPatternEnabled, !preset.groupingPattern.empty());
}

std::function<bool(SettingsStore &)> whenPreset(bool (*allowed)(const presets::Preset &)) {
    return [allowed](SettingsStore &store) {
        StoredPresets stored = loadPresets(store);
        const presets::Preset *const preset = stored.current();
        return preset && allowed(*preset);
    };
}

PrefsRow pattern(const char *id, const char *label, const char *placeholder, std::string (*read)(const presets::Preset &),
                 void (*write)(presets::Preset &, const std::string &)) {
    PrefsRow out = rowOf(Kind::Text, id, label);
    out.row.prompt = placeholder;
    out.pattern = PatternUse::Grouping;
    out.tell = Tell::Settings;
    out.readPattern = [read](SettingsStore &store) {
        StoredPresets stored = loadPresets(store);
        const presets::Preset *const preset = stored.current();
        return preset ? read(*preset) : std::string();
    };
    out.writePattern = [write](SettingsStore &store, const std::string &value) {
        editPreset(store, [&](presets::Preset &preset) { write(preset, value); });
    };
    return out;
}

PrefsRow presetRow(const std::vector<std::string> &names) {
    PrefsRow out = rowOf(Kind::Choice, prefs_row::kPreset, kPresetHeading);
    for (const std::string &name : names) out.row.choices.emplace_back((std::int64_t)out.row.choices.size(), name);
    out.tell = Tell::Settings;
    out.row.read = [](SettingsStore &store) { return (double)loadPresets(store).active; };
    out.row.write = [](SettingsStore &store, double value) {
        const StoredPresets stored = loadPresets(store);
        presets::Store(configIOOver(store)).save(stored.list, num::toInt64(value));
    };
    return out;
}

PrefsRow groupPatternBox() {
    PrefsRow out = withHelp(rowOf(Kind::Toggle, prefs_row::kGroupPatternOn, kGroupPatternCheckbox), kGroupPatternTopic, kGroupPatternHelp);
    out.tell = Tell::Settings;
    out.row.enabled = whenPreset([](const presets::Preset &p) { return groupPatternCheckboxEnabled(!p.headerPattern.empty()); });
    out.row.read = [](SettingsStore &store) {
        StoredPresets stored = loadPresets(store);
        const presets::Preset *const preset = stored.current();
        return preset && groupPatternUsed(*preset) ? 1.0 : 0.0;
    };
    out.row.write = [](SettingsStore &store, double value) {
        editPreset(store, [&](presets::Preset &preset) { preset.tickGroupingPattern(value != 0); });
    };
    return out;
}

// --- The cards ---

PrefsCard groupingCard(const std::vector<std::string> &presetNames) {
    PrefsCard card{prefs_card::kGrouping, kGroupingCard, {}, {}, {0, 0, 0}, {}};
    card.rows.push_back(presetRow(presetNames));
    card.rows.push_back(withHelp(
        pattern(prefs_row::kHeaderPattern, kHeaderPatternHeading, kHeaderPatternPlaceholder,
                [](const presets::Preset &p) { return p.headerPattern; },
                [](presets::Preset &p, const std::string &value) { p.headerPattern = value; }),
        kPatternSyntaxTopic, kPatternSyntaxHelp));
    card.rows.push_back(groupPatternBox());
    PrefsRow group = pattern(prefs_row::kGroupPattern, "", kGroupPatternPlaceholder,
                             [](const presets::Preset &p) { return p.groupingPattern; },
                             [](presets::Preset &p, const std::string &value) {
                                 p.groupingPattern = value;
                                 p.groupingPatternEnabled = groupPatternUsed(p);
                             });
    group.under = true;
    group.row.spokenName = kGroupPatternTopic;
    group.row.enabled = whenPreset([](const presets::Preset &p) {
        return groupPatternFieldEnabled(!p.headerPattern.empty(), groupPatternUsed(p));
    });
    card.rows.push_back(std::move(group));
    card.rows.push_back(pattern(prefs_row::kSubgroupPattern, kSubgroupPatternHeading, kSubgroupPatternPlaceholder,
                                [](const presets::Preset &p) { return p.subgroupPattern(); },
                                [](presets::Preset &p, const std::string &value) { p.setSubgroupPattern(value); }));
    card.rows.push_back(setting("show_first_subgroup_header", kShowFirstSubgroupCheckbox));
    card.rows.push_back(setting("hide_single_subgroup", kHideSingleSubgroupCheckbox));
    return card;
}

PrefsCard displayStyleCard() {
    using Control = DisplayStylePrefsControl;
    PrefsCard card{prefs_card::kDisplayStyle, kDisplayStyleCard, {}, {}, {1, 1, 1}, {}};
    std::vector<const char *> headers;   // the Display Style menu's List options, the same titles at the same values
    for (const DisplayStyleChoice &each : kDisplayStyleChoices) {
        if (each.style == kDisplayStyleList) headers.push_back(each.title);
    }
    card.rows = {
        styleChoice("display_style", kStyleHeading, Control::Style, [](SettingsStore &s) { return (std::int64_t)readDisplayStyle(s); }),
        kindChoice("linked_display_style", kLinkedStyleHeading, PlaylistKind::Linked),
        kindChoice("search_display_style", kSearchStyleHeading, PlaylistKind::Search),
        withHintLines(kindChoice("radio_display_style", kRadioStyleHeading, PlaylistKind::Radio, kKindStyleHint), 3),
        enabledWith(styleChoice("rows_group_headers", kRowsHeading, Control::RowsGroupHeaders,
                                [](SettingsStore &s) {
                                    return (std::int64_t)acceptedRowsGroupHeaders(readInt(s, kRowsGroupHeaders, kDefaultRowsGroupHeaders));
                                }),
                    &StyleRowsEnabled::rowsGroupHeaders),
        enabledWith(styleChoice("grid_tile_size", kGridHeading, Control::GridTileSize,
                                [](SettingsStore &s) {
                                    return (std::int64_t)acceptedGridTileSize(readInt(s, kGridTileSize, kDefaultGridTileSize));
                                },
                                kDisplayStyleHint),
                    &StyleRowsEnabled::gridTileSize),

        part("part.group_headers", kGroupHeadersSubsection),
        enabledWith(choice("header_display_style", kHeaderDisplayHeading, headers, kHeaderDisplayHint), &StyleRowsEnabled::headerDisplay),
        enabledWith(choice("group_header_spacing", kGroupHeaderSpacingHeading, kGroupHeaderSpacingItems), &StyleRowsEnabled::headerSpacing),
        withToolTip(enabledWith(choice("inline_album_spacing", kAlbumSpacingHeading, kAlbumSpacingItems), &StyleRowsEnabled::albumSpacing),
                    kAlbumSpacingTooltip),
        setting("show_group_duration", kShowGroupDurationCheckbox),

        part("part.column_header", kColumnHeaderSubsection),
        choice("column_header_size", kColumnHeaderSizeHeading, kSizeItems),
        choice("header_accent_color", kAccentHeading, kAccentItems),

        part("part.panel", kPanelSubsection),
        setting("glass_background", kGlassBackgroundCheckbox, kGlassBackgroundHint),
        setting("album_colors", kAlbumColorsCheckbox, kAlbumColorsHint),
        button(prefs_row::kWelcomeSheet, kWelcomeSheetButtonTitle),
    };
    return card;
}

PrefsCard trackLinesCard() {
    return {prefs_card::kTrackLines, kTrackLinesCard, {}, {}, {0, 2, 2},
            {choice("display_size", kRowSizeHeading, kSizeItems), setting("now_playing_shading", kNowPlayingShadingCheckbox),
             setting("dim_parentheses", kDimParenthesesCheckbox), choice("queue_display_style", kQueueColumnHeading, kQueueColumnItems)}};
}

PrefsCard albumArtCard() {
    PrefsRow size = setting("album_art_size", kAlbumArtSizeHeading);
    size.row.low = 40;
    size.row.high = 300;
    size.row.wholeSteps = true;
    size.row.unit = " px";
    size.row.write = [](SettingsStore &store, double value) {
        storeAlbumArtSize(store, num::toInt64(value), readGroupColumnWidth(store));
    };
    PrefsRow clear = withToolTip(button(prefs_row::kClearArtCache, kClearButton), kCoverCacheHint);
    clear.row.help = kCoverCacheHint;
    clear.status = true;
    return {prefs_card::kAlbumArt, kAlbumArtCard, {}, {}, {0, 0, 0}, {std::move(size), std::move(clear)}};
}

PrefsCard layoutLinesCard(const std::vector<std::string> &playlistNames) {
    PrefsRow playlist = rowOf(Kind::Choice, prefs_row::kLayoutLinePlaylist, "");
    for (const std::string &name : playlistNames) playlist.row.choices.emplace_back((std::int64_t)playlist.row.choices.size(), name);
    PrefsRow copy = button(prefs_row::kCopyLayoutLine, kCopyLineButton);
    copy.row.sameLine = true;
    return {prefs_card::kLayoutLines, kLayoutLinesCard, kTryALineTopic, kTryALineHelp, {0, 0, 3},
            {rowOf(Kind::Note, prefs_row::kLayoutLinesNote, "", kLayoutLinesNote), std::move(playlist), std::move(copy)}};
}

PrefsCard behaviorCard() {
    PrefsRow sortPattern = rowOf(Kind::Text, prefs_row::kLibrarySortPattern, "", kLibrarySortNote);
    sortPattern.row.key = getFullKey(kLibrarySelectionSortPattern);
    sortPattern.row.textFallback = kDefaultLibrarySelectionSortPattern;
    sortPattern.row.prompt = kDefaultLibrarySelectionSortPattern;
    sortPattern.row.spokenName = kSortLibraryCheckbox;
    sortPattern.row.enabled = [](SettingsStore &store) { return librarySortFieldEnabled(readSortLibrarySelection(store)); };
    sortPattern.under = true;
    sortPattern.pattern = PatternUse::Sorting;
    sortPattern.tell = Tell::SortLibrary;
    sortPattern.readPattern = readLibrarySelectionSortPattern;
    // An empty one is no stored value, which brings the default back.
    sortPattern.writePattern = [](SettingsStore &store, const std::string &value) {
        store.setString(getFullKey(kLibrarySelectionSortPattern), value);
    };
    PrefsRow drag = setting("drag_to_finder_move", kDragToFinderMoveCheckbox, kDragToFinderMoveWarning);
    drag.warns = true;
    return {prefs_card::kBehavior, kBehaviorCard, {}, {}, {0, 0, 0},
            {part("part.playback", kPlaybackSubsection),
             setting("doubleclick_preserves_queue", kPreserveQueueCheckbox),
             withHelp(setting("keep_playing_playlist", kKeepPlayingCheckbox, kKeepPlayingNote), kKeepPlayingTopic, kKeepPlayingHelp),
             part("part.clicks", kClicksSubsection),
             withHintLines(choice("link_click", kLinkClickHeading, kLinkClickItems, kLinkClickHint, acceptedLinkClick), 3),
             part("part.library", kLibrarySubsection),
             setting("sort_library_selection", kSortLibraryCheckbox),
             std::move(sortPattern),
             part("part.finder", kFinderSubsection),
             choice("finder_open_behavior", kOpenFromFinderHeading, kFinderOpenItems),
             std::move(drag),
             part("part.troubleshooting", kTroubleshootingSubsection),
             setting("debug_rendering", kDebugRenderingCheckbox)}};
}

PrefsCard browsingSearchCard() {
    PrefsRow browsing = rowOf(Kind::Toggle, prefs_row::kBrowsing, kBrowsingCheckboxTitle, kBrowsingNote);
    browsing.row.key = prefs_row::kBrowsing;
    browsing.row.read = [](SettingsStore &store) { return browsingBoxChecked(store.getInt(prefs_row::kBrowsing, 0)) ? 1.0 : 0.0; };
    browsing.row.write = [](SettingsStore &store, double value) { store.setInt(prefs_row::kBrowsing, browsingModeOfBox(value != 0)); };
    browsing.tell = Tell::Browsing;
    return {prefs_card::kBrowsingSearch, kBrowsingSearchCardTitle, {}, {}, {1, 1, 1},
            {std::move(browsing),
             choice("search_engine", kSearchEngineHeading, kSearchEngineItems, kSearchEngineHint, searchEngineItem),
             choice("search_mode", kSearchModeHeading, kSearchModeItems, kSearchModeHint,
                    [](std::int64_t value) { return (std::int64_t)searchModeOf(value); }),
             withToolTip(setting("search_split_local", kSplitLocalTitle, kSplitLocalHint), kSplitLocalToolTip),
             withHelp(rowOf(Kind::Note, prefs_row::kPanelLines, kPanelLinesHeading, kPanelLinesHint), kPanelLinesTopic, kPanelLinesHelp),
             button(prefs_row::kCopySearchLine, kCopySearchLineTitle),
             button(prefs_row::kCopyBrowserLine, kCopyBrowserLineTitle),
             button(prefs_row::kCopyNowPlayingLine, kCopyNowPlayingLineTitle),
             button(prefs_row::kCopyFileInfoLine, kCopyFileInfoLineTitle)}};
}

std::string withNumber(std::string format, std::string_view place, const std::string &number) {
    return format.replace(format.find(place), place.size(), number);
}

// The most columns, from two on, that all have a card.
int mostColumnsOf(const PrefsPage &page) {
    int most = prefs_layout::kMinColumns;
    for (int n = most + 1; n <= page.mostColumns; n++) {
        for (int column = 0; column < n; column++) {
            const std::size_t at = (std::size_t)(n - prefs_layout::kMinColumns);
            if (std::none_of(page.cards.begin(), page.cards.end(), [&](const PrefsCard &card) { return card.column[at] == column; })) return most;
        }
        most = n;
    }
    return most;
}

}  // namespace

// --- The pages ---

PrefsPage mainPrefsPage(const std::vector<std::string> &presetNames, const std::vector<std::string> &playlistNames) {
    PrefsPage page{kPageTitle, prefs_layout::kMaxColumns, {}};
    page.cards = {groupingCard(presetNames), displayStyleCard(), trackLinesCard(), albumArtCard(), layoutLinesCard(playlistNames)};
    return page;
}

PrefsPage behaviorPrefsPage() {
    return {kBehaviorPageTitle, prefs_layout::kMinColumns, {behaviorCard(), browsingSearchCard()}};
}

void leaveOut(PrefsPage &page, std::span<const std::string_view> ids) {
    const auto out = [&](const std::string &id) { return std::find(ids.begin(), ids.end(), id) != ids.end(); };
    for (PrefsCard &card : page.cards) {
        std::vector<PrefsRow> kept;
        for (PrefsRow &row : card.rows) {
            if (out(row.row.id)) continue;
            if (row.row.kind == Kind::Heading && !kept.empty() && kept.back().row.kind == Kind::Heading) kept.pop_back();
            kept.push_back(std::move(row));
        }
        if (!kept.empty() && kept.back().row.kind == Kind::Heading) kept.pop_back();
        card.rows = std::move(kept);
    }
    std::erase_if(page.cards, [&](const PrefsCard &card) { return card.rows.empty() || out(card.id); });
    page.mostColumns = mostColumnsOf(page);
}

const PrefsRow *findRow(const PrefsPage &page, std::string_view id) {
    for (const PrefsCard &card : page.cards) {
        for (const PrefsRow &row : card.rows) {
            if (row.row.id == id) return &row;
        }
    }
    return nullptr;
}

std::vector<SettingRow> settingRows(const PrefsPage &page) {
    std::vector<SettingRow> out;
    for (const PrefsCard &card : page.cards) {
        SettingRow heading;
        heading.id = card.id;
        heading.label = card.title;
        heading.column = card.column[0];
        out.push_back(std::move(heading));
        for (const PrefsRow &row : card.rows) {
            const bool ofPresets = row.row.key.empty() && (row.row.read || row.readPattern);
            if (!ofPresets) out.push_back(row.row);
        }
    }
    return out;
}

// --- Storing ---

bool changeRow(const PrefsRow &row, SettingsStore &store, double value) {
    // The search strip's menu stores these two in the same way.
    const bool onlyIfOther = row.row.id == kSearchMode || row.row.id == kSearchSplitLocal;
    if (onlyIfOther && settingValue(row.row, store) == value) return false;
    return changeSetting(row.row, store, value);
}

std::vector<std::string> resetPage(const PrefsPage &page, SettingsStore &store) {
    std::vector<std::string> changed;
    const double width = readGroupColumnWidth(store);
    for (const PrefsCard &card : page.cards) {
        for (const PrefsRow &row : card.rows) {
            if (row.row.key.empty()) continue;
            if (row.writePattern) {
                if (row.readPattern(store) == row.row.textFallback) continue;
                row.writePattern(store, "");
            } else {
                if (storedSetting(row.row, store) == row.row.fallback) continue;
                changeSetting(row.row, store, row.row.fallback);
            }
            changed.push_back(row.row.key);
        }
    }
    if (readGroupColumnWidth(store) != width) changed.push_back(getFullKey(kGroupColumnWidth));
    return changed;
}

std::vector<Tell> tellsFor(std::span<const std::string> keys) {
    std::vector<Tell> out;
    for (const std::string &key : keys) {
        const std::string_view own = key.starts_with(kPrefix) ? std::string_view(key).substr(std::string_view(kPrefix).size()) : std::string_view();
        const PrefsControl *const control = prefsControlById(own);
        Tell tell = control ? tellOf(control->notify) : Tell::Nobody;
        if (own == kGroupPresets || own == kGroupColumnWidth) tell = Tell::Settings;
        if (own == kLibrarySelectionSortPattern) tell = Tell::SortLibrary;
        if (key == prefs_row::kBrowsing) tell = Tell::Browsing;
        if (tell != Tell::Nobody && std::find(out.begin(), out.end(), tell) == out.end()) out.push_back(tell);
    }
    std::sort(out.begin(), out.end());
    return out;
}

StyleRowsEnabled styleRowsEnabled(StylesInUse styles, std::int64_t headerDisplayStyle) {
    StyleRowsEnabled out;
    out.rowsGroupHeaders = prefsControlEnabled(DisplayStylePrefsControl::RowsGroupHeaders, styles);
    out.gridTileSize = prefsControlEnabled(DisplayStylePrefsControl::GridTileSize, styles);
    out.headerDisplay = out.albumSpacing = prefsListHeaderSettingsEnabled(styles);
    out.headerSpacing = out.headerDisplay && groupHeaderSpacingEnabled(headerDisplayStyle);
    return out;
}

// --- Places ---

PlacedCards placeCards(const PrefsPage &page, std::span<const double> heights, int columns) {
    using namespace prefs_layout;
    const int n = std::clamp(columns, kMinColumns, page.mostColumns);
    PlacedCards out;
    out.bottoms.assign((std::size_t)n, kCardsTop - kCardGap);
    for (std::size_t i = 0; i < page.cards.size() && i < heights.size(); i++) {
        const int column = page.cards[i].column[(std::size_t)(n - kMinColumns)];
        double &bottom = out.bottoms[(std::size_t)column];
        out.at.push_back({columnX(column), bottom + kCardGap});
        bottom += kCardGap + heights[i];
    }
    out.lowest = *std::max_element(out.bottoms.begin(), out.bottoms.end());
    return out;
}

// --- Texts that change ---

PatternLine patternLine(PatternUse use, std::string_view fixedLine, std::string_view pattern, std::string_view preview, bool enabled) {
    PatternLine out;
    if (use == PatternUse::Grouping && !enabled) return out;
    out.line = patternTypoWarning(pattern);
    out.warning = !out.line.empty();
    if (out.warning) {
        // A sort pattern that isn't in use keeps its warning.
        if (enabled) out.replaceTitle = patternTypoFixTitle(*patternTypoFix(pattern).typo);
        return out;
    }
    out.line = !fixedLine.empty() ? std::string(fixedLine) : preview.empty() ? std::string() : kPreviewPrefix + std::string(preview);
    out.note = patternFieldNote(pattern, use);
    return out;
}

std::vector<std::string> fixedPatternLines(const PrefsRow &row) {
    std::vector<std::string> out;
    for (const PatternTypo &typo : kPatternTypos) out.push_back(patternTypoWarning(typo.typo));
    if (!row.row.help.empty()) out.push_back(row.row.help);
    return out;
}

std::string previewOf(std::string_view formatted) {
    static constexpr std::size_t kMostUnits = 200;
    // Corrupt tags are no text at all.
    if (!jl::text::isValidUtf8(formatted) || jl::text::trim(formatted).empty()) return "(empty \xE2\x80\x94 fields may be missing on this track)";
    if (jl::text::utf16Length(formatted) <= kMostUnits) return std::string(formatted);
    // To the end of the character that the cut would split.
    std::size_t end = 0;
    for (std::size_t units = 0; units < kMostUnits;) {
        const std::size_t next = jl::text::nextCharacter(formatted, end);
        units += jl::text::utf16Length(formatted.substr(end, next - end));
        end = next;
    }
    return std::string(formatted.substr(0, end)) + "...";
}

LinePlaylist linePlaylist(std::string_view name, const PlaylistRef &playlist) {
    return {name.empty() || !jl::text::isValidUtf8(name) ? std::string("(no name)") : std::string(name), bindLayoutLine(playlist)};
}

std::string coverCacheText(std::uint64_t bytes) {
    return withNumber(kCoverCacheFormat, "%llu", std::to_string(bytes >> 20));
}

std::string artSizeText(std::int64_t size) {
    return withNumber(kAlbumArtSizeFormat, "%lld", std::to_string(size));
}

void ArtSizeDrag::change(SettingsStore &store, std::int64_t size, bool dragging) {
    if (dragging && !m_before) m_before = readGroupColumnWidth(store);
    storeAlbumArtSize(store, size, m_before ? *m_before : readGroupColumnWidth(store));
    if (!dragging) m_before.reset();
}

// --- The group presets' config ---

simplaylist_config::ConfigIO configIOOver(SettingsStore &store) {
    ConfigIO io;
    io.read = [&store](const char *key, std::string &out) {
        const std::string full = getFullKey(key);
        if (store.presence(full) == SettingsStore::Presence::Unreadable) return ConfigRead::Unreadable;
        std::string value = store.getString(full, "");
        if (value.empty()) return ConfigRead::Missing;
        out = std::move(value);
        return ConfigRead::Value;
    };
    io.write = [&store](const char *key, const std::string &value) {
        if (value.empty()) return false;
        store.setString(getFullKey(key), value);
        return true;
    };
    io.readInt = [&store](const char *key, std::int64_t fallback) { return readInt(store, key, fallback); };
    io.writeIntConfirmed = [&store](const char *key, std::int64_t value) {
        writeInt(store, key, value);
        return readInt(store, key, value ^ 1) == value;
    };
    io.log = [](const std::string &) {};
    return io;
}

std::size_t activePreset(const std::vector<presets::Preset> &list, std::int64_t stored) {
    return stored < 0 || stored >= (std::int64_t)list.size() ? 0 : (std::size_t)stored;
}

JL_COMPONENT_END
