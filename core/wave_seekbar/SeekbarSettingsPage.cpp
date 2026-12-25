#include "wave_seekbar/SeekbarSettingsPage.h"
#include "common/Numbers.h"
#include "wave_seekbar/GradientBandTable.h"
#include "wave_seekbar/WaveformThemes.h"

#include <algorithm>
#include <cmath>
#include <iterator>
#include <limits>

JL_COMPONENT_BEGIN(wave_seekbar)

namespace {

using namespace settings;
using Kind = SettingRow::Kind;
using Choices = std::vector<std::pair<std::int64_t, std::string>>;

constexpr const char *kColourKeys[] = { kKeyWaveColorLight, kKeyBgColorLight, kKeyWaveColorDark, kKeyBgColorDark };

// The key without the component's prefix
std::string idOf(const char *key) {
    const std::string whole = key;
    return whole.substr(whole.find('.') + 1);
}

SettingRow card(const char *id, const char *label) {
    SettingRow row;
    row.id = id;
    row.label = label;
    return row;
}
SettingRow caption(const char *label) {
    SettingRow row;
    row.kind = Kind::Note;
    row.label = label;
    return row;
}
SettingRow hint(const char *text) {
    SettingRow row;
    row.kind = Kind::Note;
    row.help = text;
    return row;
}

SettingRow stored(Kind kind, const char *key, double fallback, const char *label, const char *help) {
    SettingRow row;
    row.kind = kind;
    row.id = idOf(key);
    row.label = label;
    row.help = help;
    row.key = key;
    row.fallback = fallback;
    return row;
}

// A stored number that isn't on offer shows as the first choice
SettingRow choice(const char *key, int fallback, const char *label, Choices choices, const char *help) {
    SettingRow row = stored(Kind::Choice, key, fallback, label, help);
    row.choices = std::move(choices);
    return row;
}
// ... as the default
SettingRow choiceOrDefault(const char *key, int fallback, const char *label, Choices choices, const char *help) {
    SettingRow row = choice(key, fallback, label, std::move(choices), help);
    row.read = [key, fallback, offered = row.choices](SettingsStore &store) {
        const std::int64_t v = store.getInt(key, fallback);
        return static_cast<double>(std::ranges::find(offered, v, &Choices::value_type::first) != offered.end() ? v : fallback);
    };
    return row;
}
// ... as the nearest end. The choices count from 0.
SettingRow choiceWithin(const char *key, int fallback, const char *label, Choices choices, const char *help) {
    SettingRow row = choice(key, fallback, label, std::move(choices), help);
    row.read = [key, fallback, last = static_cast<std::int64_t>(row.choices.size()) - 1](SettingsStore &store) {
        return static_cast<double>(std::clamp<std::int64_t>(store.getInt(key, fallback), 0, last));
    };
    return row;
}

SettingRow toggle(const char *key, bool fallback, const char *label, const char *help) {
    return stored(Kind::Toggle, key, fallback ? 1 : 0, label, help);
}

SettingRow percent(const char *key, int fallback, int low, int high, const char *label) {
    SettingRow row = stored(Kind::Slider, key, fallback, label, "");
    row.low = low;
    row.high = high;
    row.unit = "%";
    row.wholeSteps = true;
    return row;
}

SettingRow colour(const char *key, std::uint32_t fallback, const char *label) {
    SettingRow row = stored(Kind::Colour, key, fallback, label, "");
    row.sameLine = true;
    return row;
}

// The field keeps to its range; an emptied one stores 0
SettingRow amount(const char *key, int fallback, int high, const char *label, const char *unit) {
    SettingRow row = stored(Kind::Integer, key, fallback, label, "");
    row.low = 1;
    row.high = high;
    row.unit = unit;
    row.accepts = [high](SettingsStore &, double v) { return v == 0 || (v >= 1 && v <= high); };
    return row;
}

SettingRow button(const char *id, const char *label) {
    SettingRow row;
    row.kind = Kind::Button;
    row.id = id;
    row.label = label;
    row.sameLine = true;
    return row;
}

auto whileOn(const char *key, bool fallback) {
    return [key, fallback](SettingsStore &store) { return store.getBool(key, fallback); };
}

int styleOf(SettingsStore &store) {
    const std::int64_t style = store.getInt(kKeyWaveformStyle, kDefaultStyle);
    return style >= 0 && style < StyleCount ? static_cast<int>(style) : kDefaultStyle;
}
auto whileStyle(int style) {
    return [style](SettingsStore &store) { return styleOf(store) == style; };
}
int effectOf(SettingsStore &store) { return cursorEffectFromStored(store.getInt(kKeyCursorEffect, kDefaultCursorEffect)); }

// A design's params are stored in millionths
constexpr double kParamUnit = 1e6;
constexpr const char *kParamPrefix = "foo_wave_seekbar.render_param.";

SettingRow paramRow(const DesignInfo &design, const DesignParamInfo &param) {
    const std::string key = kParamPrefix + design.slug + "." + param.name;
    SettingRow row = stored(Kind::Slider, key.c_str(), param.fallback, param.label.c_str(), "");
    row.low = param.low;
    row.high = param.high;
    row.step = 1 / kParamUnit;
    const double span = row.high - row.low;
    row.decimals = span >= 50 ? 0 : span >= 5 ? 1 : span >= 0.2 ? 2 : 4;
    row.format = [decimals = row.decimals](double v) { return num::fixed(v, decimals); };
    row.read = [key, fallback = row.fallback](SettingsStore &store) {
        constexpr std::int64_t kNone = std::numeric_limits<std::int64_t>::min();
        const std::int64_t v = store.getInt(key, kNone);
        return v == kNone ? fallback : static_cast<double>(static_cast<float>(static_cast<double>(v) / kParamUnit));
    };
    row.write = [key](SettingsStore &store, double v) { store.setInt(key, std::llround(v * kParamUnit)); };
    return row;
}

void addDesign(std::vector<SettingRow> &rows, const DesignChoice &all, const DesignInfo &design) {
    Choices titles;
    for (const DesignInfo &d : all.designs) titles.emplace_back(d.number, d.title);
    const std::string key = "foo_wave_seekbar.render_design_" + all.categories[static_cast<std::size_t>(all.category)];
    SettingRow row = choice(key.c_str(), 0, "Design", std::move(titles), design.tagline.c_str());
    row.id = rowid::kDesign;
    rows.push_back(row);
    rows.push_back(choice("foo_wave_seekbar.render_quality", 0, "Quality", { { 0, "High" }, { 1, "Normal" } },
        "Normal draws fewer frames at a slightly lower resolution, to save energy."));
    for (const DesignParamInfo &param : design.params) rows.push_back(paramRow(design, param));
    SettingRow reset = button(rowid::kResetDesign, "Reset to Defaults");
    reset.sameLine = false;
    rows.push_back(reset);
}

const char *colourHint(const DesignInfo &design) {
    if (design.readsWaveColour && design.readsBackground) return "This design uses both colours, with some of its own.";
    if (design.readsWaveColour) return "This design uses the wave colour and its own background.";
    if (design.readsBackground) return "This design has its own colours over the background colour.";
    return "This design has its own colours; a light or dark background picks which.";
}

// Classic's style, tint, bands and channels
void addClassicStyle(std::vector<SettingRow> &rows) {
    rows.push_back(choiceOrDefault(kKeyWaveformStyle, kDefaultStyle, "Style",
        { { StyleLayered, "Layered — peak + loudness (dBFS)" }, { StyleTwoTone, "Simple — Two-tone" }, { StyleGlow, "Simple — Glow" },
          { StyleHeat, "Simple — Heat" }, { StyleSolid, "Classic — Solid" }, { StyleHeatMap, "Classic — Heat map" },
          { StyleRainbow, "Classic — Rainbow" } }, ""));

    SettingRow tint = choiceWithin(kKeyBodyTint, kDefaultBodyTint, "Body tint",
        { { BodyTintOff, "Off" }, { BodyTintSubtle, "Subtle" }, { BodyTintStrong, "Strong" } },
        "Layered: the body darker where bass dominates, lighter where highs do.");
    tint.enabled = whileStyle(StyleLayered);
    rows.push_back(tint);

    Choices counts;
    for (const int bands : kGradientBandValues) counts.emplace_back(bands, bands == 0 ? "None (flat)" : std::to_string(bands));
    SettingRow bands = choice(kKeyGradientBands, kDefaultGradientBands, "Gradient bands", std::move(counts),
        "Classic Solid: steps from the centre out; more steps fade more smoothly.");
    bands.enabled = whileStyle(StyleSolid);
    rows.push_back(bands);

    rows.push_back(choiceOrDefault(kKeyDisplayMode, kDefaultChannelMode, "Channels",
        { { ChannelsStereo, "Stereo (L / R)" }, { ChannelsMono, "Mono (mixed)" }, { ChannelsSplit, "Split (L up, R down)" } },
        "Left and right apart, both mixed into one waveform, or left above and right below one centre line, each at twice the height."));

}

void addAppearance(std::vector<SettingRow> &rows, const DesignChoice &designs) {
    rows.push_back(card("appearance", "Appearance"));
    const DesignInfo *design = designs.chosen();
    if (!designs.categories.empty()) {
        Choices names;
        for (const std::string &name : designs.categories) names.emplace_back(static_cast<std::int64_t>(names.size()), name);
        rows.push_back(choice("foo_wave_seekbar.render_category", 0, "Category", std::move(names),
            !designs.classic() ? "Animated designs drawn by the GPU. They show the whole track; zoom is Classic's."
                               : "The seekbar's own styles. The other categories are animated designs drawn by the GPU."));
    }
    if (design) addDesign(rows, designs, *design);
    else addClassicStyle(rows);

    // A preset sets the four colours below; it shows while they are its own
    SettingRow theme;
    theme.kind = Kind::Choice;
    theme.id = rowid::kTheme;
    theme.label = "Colours";
    for (const int index : kThemeMenuOrder) theme.choices.emplace_back(index, kThemes[index].name);
    theme.read = [](SettingsStore &store) { return static_cast<double>(matchingTheme(store)); };
    theme.write = [](SettingsStore &store, double v) { applyTheme(store, static_cast<int>(v)); };
    rows.push_back(theme);
    rows.push_back(caption("Light mode"));
    rows.push_back(colour(kKeyWaveColorLight, kDefaultWaveColorLight, "Wave"));
    rows.push_back(colour(kKeyBgColorLight, kDefaultBgColorLight, "Background"));
    rows.push_back(caption("Dark mode"));
    rows.push_back(colour(kKeyWaveColorDark, kDefaultWaveColorDark, "Wave"));
    rows.push_back(colour(kKeyBgColorDark, kDefaultBgColorDark, "Background"));
    if (design) rows.push_back(hint(colourHint(*design)));
    rows.push_back(caption("Use"));
    SettingRow use = choiceWithin(kKeyColorMode, kDefaultColorMode, "",
        { { ColorModeSystem, "System" }, { ColorModeLight, "Light mode" }, { ColorModeDark, "Dark mode" } },
        "Editing a colour switches Colours to Custom. System follows foobar2000's light or dark appearance.");
    use.sameLine = true;
    rows.push_back(use);

    if (designs.classic()) {
        rows.push_back(toggle(kKeyGlassBackground, kDefaultGlassBackground, "Glass background",
            "Translucent blur behind the waveform instead of the background colour."));
    }
    rows.push_back(toggle(kKeyLockRelative, kDefaultLockRelative, "Locked size follows the screen",
        "With Lock Width or Lock Height (right-click the seekbar), the size stays the same share of the screen on another display or resolution."));
}

void addOverlays(std::vector<SettingRow> &rows, bool haveBeatGrids) {
    rows.push_back(card("overlays", "Overlays"));
    constexpr const char *kSizeNames[] = { "Small", "Medium", "Large", "Extra large" };
    Choices sizes;
    for (std::size_t i = 0; i < std::size(kTextSizes); ++i) {
        sizes.emplace_back(kTextSizes[i], std::string(kSizeNames[i]) + " (" + std::to_string(kTextSizes[i]) + " pt)");
    }
    rows.push_back(choice(kKeyTextSize, kDefaultTextSize, "Text size", std::move(sizes), "Readout, summary, cursor time and the scales' labels."));

    // Also the cog's first choice at the bottom right
    rows.push_back(choiceWithin(kKeyControlsMode, kDefaultControlsMode, "Controls on hover",
        { { ControlsNone, "No controls" }, { ControlsMixer, "Mixer: beat jumps and loops" }, { ControlsAnalytics, "Analytics: loudness and readout" } },
        "Also on the cog at the bottom right. The mixer needs BPM Analyzer; analytics shows the readout and summary below."));
    Choices buffers;
    for (const int ms : kMixerOutputBufferChoices) buffers.emplace_back(ms, ms ? std::to_string(ms) + " ms" : "Unchanged");
    rows.push_back(choiceOrDefault(kKeyMixerOutputBufferMs, kDefaultMixerOutputBufferMs, "Output buffer with the mixer", std::move(buffers),
        "foobar2000's output buffer delays every loop and jump change. While the mixer is on it is set to this; yours comes back after "
        "(playback restarts once)."));

    rows.push_back(toggle(kKeyHoverReadout, kDefaultHoverReadout, "Readout on hover",
        "Time, LUFS-S, peak, crest, correlation, band split; with the analytics controls."));
    SettingRow position = choiceWithin(kKeyReadoutPosition, kDefaultReadoutPosition, "",
        { { ReadoutFollowsMouse, "Follows the mouse" }, { ReadoutTopRight, "Top right" }, { ReadoutBottomRight, "Bottom right, above the summary" } }, "");
    position.enabled = whileOn(kKeyHoverReadout, kDefaultHoverReadout);
    rows.push_back(position);
    rows.push_back(toggle(kKeyCursorTime, kDefaultCursorTime, "Elapsed time on the cursor", "m:ss chip beside the playback cursor."));
    rows.push_back(choiceWithin(kKeySummaryMode, kDefaultSummaryMode, "Loudness summary",
        { { SummaryOff, "Off" }, { SummaryOnHover, "On hover" }, { SummaryAlways, "Always" } },
        "Integrated, LRA, true peak, PLR, clip count; with the analytics controls."));
    rows.push_back(toggle(kKeyClipMarkers, kDefaultClipMarkers, "Clip markers",
        "Red ticks on the top edge where the audio hits full scale (0 dBFS) for 3+ samples in a row: clipping in the master."));
    SettingRow brightness = percent(kKeyClipMarkerOpacity, kDefaultClipMarkerOpacity, kMinClipMarkerOpacity, kMaxClipMarkerOpacity, "Brightness");
    brightness.enabled = whileOn(kKeyClipMarkers, kDefaultClipMarkers);
    rows.push_back(brightness);

    const auto haveGrids = [haveBeatGrids](SettingsStore &) { return haveBeatGrids; };
    const auto haveMarkers = [haveBeatGrids](SettingsStore &store) { return haveBeatGrids && store.getBool(kKeyPhraseMarkers, kDefaultPhraseMarkers); };
    SettingRow markers = toggle(kKeyPhraseMarkers, kDefaultPhraseMarkers, "Phrase markers",
        "A line every 16 or 32 beats, coloured by how well the music stays on one beat grid: amber drifting, red broken, dashed without a beat. "
        "Grids come from BPM Analyzer.");
    markers.enabled = haveGrids;
    rows.push_back(markers);
    SettingRow length = choiceOrDefault(kKeyPhraseLength, kDefaultPhraseLength, "", { { 32, "Every 32 beats" }, { 16, "Every 16 beats" } }, "");
    length.enabled = haveMarkers;
    rows.push_back(length);
    SettingRow breaks = toggle(kKeyPhraseBreakColours, kDefaultPhraseBreakColours, "Colour grid breaks", "Off draws every marker in the guide colour.");
    breaks.enabled = haveMarkers;
    rows.push_back(breaks);
    // Also for the mixer's beats and beat-synced effects, so not only with the markers
    SettingRow follow = toggle(kKeyPhraseFollowGrid, kDefaultPhraseFollowGrid, "Follow tempo changes",
        "Where a new grid begins (a tempo change, an edit), the markers move to it and count phrases from there. Off keeps them on the track's main grid.");
    follow.enabled = haveGrids;
    rows.push_back(follow);
}

void addPlayed(std::vector<SettingRow> &rows) {
    rows.push_back(card("played", "Played part"));
    const auto shaded = whileOn(kKeyShadePlayedPortion, kDefaultShadePlayedPortion);
    rows.push_back(toggle(kKeyShadePlayedPortion, kDefaultShadePlayedPortion, "Shade played portion",
        "Dim the part already played with the background colour."));
    SettingRow dimming = percent(kKeyPlayedDimming, kDefaultPlayedDimming, 0, 100, "Dimming");
    dimming.enabled = shaded;
    rows.push_back(dimming);
    // Trail (5) is retired and not offered
    SettingRow effect = choice(kKeyCursorEffect, kDefaultCursorEffect, "Cursor effect",
        { { CursorEffectNone, "None" }, { CursorEffectGradient, "Gradient" }, { CursorEffectGlow, "Glow" }, { CursorEffectScanline, "Scanline" },
          { CursorEffectPulse, "Pulse" }, { CursorEffectShimmer, "Shimmer" }, { CursorEffectParticles, "Particles (experimental)" },
          { CursorEffectFirewall, "Firewall (experimental)" }, { CursorEffectEarthcrusher, "Earthcrusher (experimental)" } },
        "How the dimming meets the cursor; all but None and Gradient animate.");
    effect.read = [](SettingsStore &store) { return static_cast<double>(effectOf(store)); };
    effect.enabled = shaded;
    rows.push_back(effect);
    SettingRow sync = toggle(kKeyBpmSync, kDefaultBpmSync, "Sync animations to track BPM",
        "Animated effects pulse on the beat with a beat grid from BPM Analyzer, else at the tempo of the track's BPM tag.");
    sync.enabled = [shaded](SettingsStore &store) { return shaded(store) && cursorEffectSyncsToBeat(effectOf(store)); };
    rows.push_back(sync);
}

void addScales(std::vector<SettingRow> &rows, bool classic) {
    rows.push_back(card("scales", "Scales"));
    rows.push_back(toggle(kKeyTimeRuler, kDefaultTimeRuler, "Time ruler below the waveform",
        "Ticks and m:ss labels; off gives the waveform full height."));
    if (!classic) return;
    rows.push_back(toggle(kKeyLevelScale, kDefaultLevelScale, "Level scale on the right",
        "dB labels in a gutter; off gives the waveform full width."));
}

void addZoom(std::vector<SettingRow> &rows) {
    rows.push_back(card("zoom", "Zoom"));
    rows.push_back(toggle(kKeyZoomEnabled, kDefaultZoomEnabled, "Zoom with pinch and scroll",
        "Over the waveform: pinch or scroll vertically to zoom, horizontally to pan."));
    SettingRow detail = toggle(kKeyZoomDetail, kDefaultZoomDetail, "Fine detail for deep zoom",
        "Keeps 7-8x finer detail per track (more for long mixes), so zoom goes that much deeper. About 1 MB of cache per track, up to 5 MB "
        "for long mixes; tracks analysed before are analysed again when played (streams download once more).");
    detail.enabled = whileOn(kKeyZoomEnabled, kDefaultZoomEnabled);
    rows.push_back(detail);
    // Also on the cog at the bottom right
    SettingRow follow = choiceWithin(kKeyZoomFollow, kDefaultZoomFollow, "",
        { { FollowNone, "Don't follow the cursor" }, { FollowCursor, "Follow the cursor" }, { FollowCentre, "Keep the cursor centred" } },
        "Zoomed in. Follow: once the cursor is in view the waveform moves under it, and panning sets where it stays. Centred: the cursor stays "
        "in the middle, with space beyond the track's ends.");
    follow.enabled = whileOn(kKeyZoomEnabled, kDefaultZoomEnabled);
    rows.push_back(follow);
}

void addCache(std::vector<SettingRow> &rows) {
    rows.push_back(card(rowid::kCache, "Cache"));
    rows.push_back(amount(kKeyCacheSizeMB, kDefaultCacheSizeMB, 10000, "Max size", "MB"));
    SettingRow days = amount(kKeyCacheRetentionDays, kDefaultCacheRetentionDays, 3650, "Keep for", "days");
    days.sameLine = true;
    rows.push_back(days);
    rows.push_back(button(rowid::kClearCache, "Clear Cache"));
    rows.push_back(button(rowid::kClearMissing, "Clear Missing Files"));
    SettingRow status = hint("Cache: Loading...");
    status.id = rowid::kCacheStatus;
    rows.push_back(status);
    rows.push_back(hint("Analysis results per track; cleared tracks are analysed again when played. Clear Missing Files removes only tracks "
                        "whose files were deleted or moved."));
}

std::string sizeText(std::uint64_t bytes) {
    const double kilobytes = static_cast<double>(bytes) / 1024.0;
    return bytes < 1024 * 1024 ? num::fixed(kilobytes, 0) + " KB" : num::fixed(kilobytes / 1024.0, 1) + " MB";
}

}  // namespace

std::vector<SettingRow> settingsPage(bool haveBeatGrids, const DesignChoice &designs) {
    const bool classic = designs.classic();
    std::vector<SettingRow> rows;
    addAppearance(rows, designs);
    addOverlays(rows, haveBeatGrids);
    if (classic) addPlayed(rows);
    addScales(rows, classic);
    if (classic) addZoom(rows);
    addCache(rows);
    return rows;
}

std::vector<std::vector<std::string>> cardColumns(int columns, bool classic) {
    if (!classic) {
        if (columns >= 3) return { { "appearance" }, { "overlays" }, { "scales" } };
        return { { "appearance", "scales" }, { "overlays" } };
    }
    if (columns >= 3) return { { "appearance" }, { "overlays" }, { "played", "scales", "zoom" } };
    return { { "appearance", "scales", "zoom" }, { "overlays", "played" } };
}

bool rebuildsPage(const SettingRow &row) { return row.id == rowid::kCategory || row.id == rowid::kDesign; }

bool isDesignParam(const SettingRow &row) { return row.key.starts_with(kParamPrefix); }

void resetDesign(const std::vector<SettingRow> &rows, SettingsStore &store) {
    for (const SettingRow &row : rows) {
        if (isDesignParam(row)) changeSetting(row, store, row.fallback);
    }
}

bool isUnder(const SettingRow &row) {
    static constexpr const char *kUnder[] = { kKeyMixerOutputBufferMs, kKeyReadoutPosition, kKeyClipMarkerOpacity, kKeyPhraseLength,
                                              kKeyPhraseBreakColours, kKeyPhraseFollowGrid, kKeyZoomDetail, kKeyZoomFollow };
    return std::ranges::find(kUnder, row.key) != std::end(kUnder);
}

bool showsInSeekbars(const SettingRow &row) { return row.key != kKeyCacheSizeMB && row.key != kKeyCacheRetentionDays; }

std::vector<std::string> alsoChanged(const SettingRow &row) {
    if (row.kind == Kind::Colour) return { rowid::kTheme };
    if (row.id != rowid::kTheme) return {};
    // Itself too: Custom sets nothing, so the preset stays the one that shows
    std::vector<std::string> ids = { rowid::kTheme };
    for (const char *key : kColourKeys) ids.push_back(idOf(key));
    return ids;
}

std::string styleHint(SettingsStore &store) {
    switch (styleOf(store)) {
        case StyleLayered: return "Peak envelope around a loudness body tinted by the music's spectral balance, on a dBFS axis.";
        case StyleTwoTone: return "Split L/R lanes, linear peak at 50 % with an RMS core.";
        case StyleGlow: return "Split L/R lanes, peaks fade to the tips, hot RMS core.";
        case StyleHeat: return "Split L/R lanes, colour by amplitude: deep → accent → hot.";
        case StyleSolid: return "The original style: the theme colour fading from the centre out in steps.";
        case StyleHeatMap: return "The original style: each column coloured by its peak, blue → green → yellow → red.";
        case StyleRainbow: return "The original style: colour runs through the rainbow across the track.";
        default: return {};
    }
}

std::string cacheStatus(std::uint64_t bytes, std::uint64_t tracks, std::uint64_t withDetail) {
    std::string text = "Cache: " + sizeText(bytes) + ", " + std::to_string(tracks) + " tracks";
    if (withDetail > 0) text += " (" + std::to_string(withDetail) + " with fine detail)";
    return text;
}

Prompt clearCachePrompt() {
    return { .title = "Clear Waveform Cache",
             .message = "Are you sure you want to clear all cached waveforms? They will be regenerated as needed.",
             .buttons = { "Clear", "Cancel" },
             .cancel = 1,
             .warning = true };
}

Prompt missingFilesPrompt(std::uint64_t removed, std::uint64_t bytes) {
    Prompt p{ .title = "Clear Missing Files", .message = "No missing files found.", .buttons = { "OK" }, .cancel = 0, .warning = true };
    if (removed > 0) {
        p.message = "Removed " + std::to_string(removed) + (removed == 1 ? " track" : " tracks") + " whose files are gone, freeing " + sizeText(bytes) + ".";
    }
    return p;
}

JL_COMPONENT_END
