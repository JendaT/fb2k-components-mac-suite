#include "vectorscope/ScopePage.h"
#include "common/Numbers.h"
#include "vectorscope/ScopeThemes.h"
#include <algorithm>

JL_COMPONENT_BEGIN(vectorscope)
namespace {
using Kind = SettingRow::Kind;
using Rule = std::function<bool(SettingsStore&)>;
constexpr std::string_view kThemeId = "theme";
constexpr int kDotStep = 5;                                        // tenths of a point: the slider goes by half points

bool dots(SettingsStore& s) { return s.getInt(kKeyDrawMode, kDefaultDrawMode) == DrawModeDots; }
bool fixedGain(SettingsStore& s) { return !s.getBool(kKeyAutoGain, kDefaultAutoGain); }
bool bandTrace(SettingsStore& s) { return s.getInt(kKeyTraceColorMode, kDefaultTraceColorMode) == TraceColorBands; }
bool meter(SettingsStore& s) { return s.getBool(kKeyShowCorrelation, kDefaultShowCorrelation); }
// The crossovers split both the band meters and the band-coloured trace.
bool bands(SettingsStore& s) {
    return bandTrace(s) || (meter(s) && s.getInt(kKeyCorrelationMode, kDefaultCorrelationMode) == CorrelationBands);
}

SettingRow text(Kind kind, const char* id, const char* label) {
    SettingRow r;
    r.kind = kind; r.id = id; r.label = label;
    return r;
}
SettingRow stored(Kind kind, const char* key, double fallback, const char* label, const char* help, Rule enabled = {}) {
    SettingRow r = text(kind, key, label);
    r.key = key; r.fallback = fallback; r.help = help; r.enabled = std::move(enabled);
    return r;
}
SettingRow toggle(const char* key, bool fallback, const char* label, const char* help) {
    return stored(Kind::Toggle, key, fallback ? 1 : 0, label, help);
}
SettingRow choice(const char* key, int fallback, const char* label, const char* help, std::initializer_list<const char*> names, Rule enabled = {}) {
    SettingRow r = stored(Kind::Choice, key, fallback, label, help, std::move(enabled));
    for (const char* name : names) r.choices.emplace_back(static_cast<std::int64_t>(r.choices.size()), name);
    return r;
}
SettingRow slider(const char* key, int fallback, int low, int high, const char* unit, const char* label, const char* help, Rule enabled = {}) {
    SettingRow r = stored(Kind::Slider, key, fallback, label, help, std::move(enabled));
    r.low = low; r.high = high; r.unit = unit; r.wholeSteps = true;
    return r;
}
SettingRow crossover(const char* key, int fallback, int low, int high, const char* label, const char* help) {
    SettingRow r = stored(Kind::Integer, key, fallback, label, help, bands);
    r.low = low; r.high = high;
    r.accepts = [low, high](SettingsStore&, double v) { return v == 0 || (v >= low && v <= high); };   // 0: the field was emptied
    return r;
}
void colours(std::vector<SettingRow>& rows, const ColourKeys& keys, const ColourSet& fallback) {
    const auto add = [&](const char* key, std::uint32_t colour, const char* label, bool sameLine, Rule enabled) {
        SettingRow r = stored(Kind::Colour, key, colour, label, "", std::move(enabled));
        r.sameLine = sameLine;
        rows.push_back(std::move(r));
    };
    add(keys.trace, fallback.trace, "Trace:", false, {});
    add(keys.background, fallback.background, "Background:", true, {});
    add(keys.grid, fallback.grid, "Grid:", true, {});
    add(keys.bands[0], fallback.bands[0], "Low:", false, bandTrace);
    add(keys.bands[1], fallback.bands[1], "Mid:", true, bandTrace);
    add(keys.bands[2], fallback.bands[2], "High:", true, bandTrace);
}

// In steps of the slider, from 1, which is auto.
SettingRow dotSize() {
    SettingRow r = slider(kKeyDotSize, 1, 1, kMaxDotSize / kDotStep, "pt", "Dot size:", "Size of each dot in Dots mode; Auto grows gently with the scope", dots);
    r.read = [](SettingsStore& s) {
        const std::int64_t tenths = std::clamp<std::int64_t>(s.getInt(kKeyDotSize, kDefaultDotSize), 0, kMaxDotSize);
        return tenths < kMinDotSize ? 1.0 : static_cast<double>(tenths) / kDotStep;
    };
    r.write = [](SettingsStore& s, double v) {
        const int tenths = static_cast<int>(v) * kDotStep;
        s.setInt(kKeyDotSize, tenths < kMinDotSize ? 0 : tenths);
    };
    r.format = [](double v) { return v * kDotStep < kMinDotSize ? std::string("Auto") : num::fixed(v * kDotStep / 10, 1) + "pt"; };
    return r;
}
SettingRow gain() {
    SettingRow r = slider(kKeyGainDb, kDefaultGainDb, 0, kMaxGainDb, "dB", "Gain:", "Fixed gain used when auto gain is off (0 dB: full scale touches the outline)", fixedGain);
    r.format = [](double v) { return "+" + num::fixed(v, 0) + "dB"; };
    return r;
}
SettingRow rangeHold() {
    SettingRow r = slider(kKeyRangeHoldMs, kDefaultRangeHoldMs, 0, kMaxRangeHoldMs, "s", "Range hold:",
                          "A dim band shows how far the reading has swung recently; each end is held this long. 0 turns it off", meter);
    r.step = 100;
    r.format = [](double v) { return v > 0 ? num::fixed(v / 1000, 1) + "s" : std::string("Off"); };
    return r;
}
SettingRow theme() {
    SettingRow r = text(Kind::Choice, kThemeId.data(), "Theme:");
    r.help = "Apply a color preset to trace, background, grid, and band colors";
    for (const int index : kThemeMenuOrder) r.choices.emplace_back(index, kThemes[index].name);
    r.read = [](SettingsStore& s) { return static_cast<double>(matchingTheme(s)); };
    r.write = [](SettingsStore& s, double v) { applyTheme(s, static_cast<int>(v)); };
    return r;
}
}

std::vector<SettingRow> scopePage() {
    std::vector<SettingRow> rows{
        text(Kind::Heading, "scope", "Scope"),
        choice(kKeyScopeStyle, kDefaultScopeStyle, "Style:", "Goniometer draws mono upright; Lissajous plots left against right, so mono is a diagonal",
               { "Goniometer (Mid / Side)", "Lissajous (Left / Right)" }),
        choice(kKeyDrawMode, kDefaultDrawMode, "Trace:", "Lines join the samples and draw fast movement dimmer, like an oscilloscope tube", { "Lines", "Dots" }),
        dotSize(),
        choice(kKeyTraceColorMode, kDefaultTraceColorMode, "Trace color:", "Color the trace by frequency band, split at the crossovers below",
               { "Single", "Low / Mid / High" }),
        slider(kKeyPersistenceMs, kDefaultPersistenceMs, kMinPersistenceMs, kMaxPersistenceMs, "ms", "Afterglow:", "How long the trace takes to fade"),
        slider(kKeyBrightness, kDefaultBrightness, 0, 100, "%", "Brightness:", ""),
        toggle(kKeyAutoGain, kDefaultAutoGain, "Auto gain", "Scale the picture so quiet and loud tracks both fill the scope"),
        gain(),

        text(Kind::Heading, "correlation", "Correlation Meter"),
        toggle(kKeyShowCorrelation, kDefaultShowCorrelation, "Show correlation meter", "+1 = mono, 0 = wide or unrelated, below 0 = out of phase"),
        choice(kKeyCorrelationMode, kDefaultCorrelationMode, "Bands:", "Three bands show which part of the spectrum is out of phase",
               { "Single", "Low / Mid / High" }, meter),
        choice(kKeyMeterPosition, kDefaultMeterPosition, "Position:", "Auto puts the meter below or to the right, whichever leaves the larger scope",
               { "Auto", "Bottom", "Top", "Left", "Right" }, meter),   // as scope_layout::MeterPosition
        slider(kKeyBarThickness, kDefaultBarThickness, kMinBarThickness, kMaxBarThickness, "pt", "Bar thickness:", "", meter),
        slider(kKeyIntegrationMs, kDefaultIntegrationMs, kMinIntegrationMs, kMaxIntegrationMs, "ms", "Response time:",
               "Time window the reading is averaged over", meter),
        rangeHold(),
        crossover(kKeyLowHz, kDefaultLowHz, kMinLowHz, kMaxLowHz, "Crossovers (Hz):", "Low / mid split for the band meters and the band-colored trace"),
        crossover(kKeyHighHz, kDefaultHighHz, kMinHighHz, kMaxHighHz, "and", "Mid / high split for the band meters and the band-colored trace"),

        text(Kind::Heading, "appearance", "Appearance"),
        theme(),
        toggle(kKeyShowGrid, kDefaultShowGrid, "Show grid", "Full-scale outline, inner level guides, and the mid / side and left / right axes"),
        toggle(kKeyShowLabels, kDefaultShowLabels, "Show labels", "L / R / M / S around the scope and the correlation meter's scale and readouts"),
        toggle(kKeyGlassBackground, kDefaultGlassBackground, "Glass background", "Translucent blur background instead of a solid color"),
        slider(kKeyGridOpacity, kDefaultGridOpacity, 0, 100, "%", "Grid opacity:", ""),
    };
    std::find_if(rows.begin(), rows.end(), [](const SettingRow& r) { return r.id == kKeyHighHz; })->sameLine = true;

    rows.push_back(text(Kind::Note, "light", "Colors (Light Mode)"));
    colours(rows, kKeysLight, kDefaultLight);
    rows.push_back(text(Kind::Note, "dark", "Colors (Dark Mode)"));
    colours(rows, kKeysDark, kDefaultDark);
    rows.push_back(choice(kKeyColorMode, kDefaultColorMode, "Use:",
                          "Light mode or Dark mode keeps those colors whatever the appearance; "
                          "System follows foobar2000's light or dark appearance",
                          { "System", "Light mode", "Dark mode" }));
    return rows;
}

bool showsAgain(const SettingRow& row, const SettingRow& changed) {
    if (changed.id == kThemeId) return row.id == kThemeId || row.kind == Kind::Colour;
    return changed.kind == Kind::Colour && row.id == kThemeId;
}
bool storedTogether(const SettingRow& a, const SettingRow& b) { return a.kind == Kind::Integer && b.kind == Kind::Integer; }
JL_COMPONENT_END
