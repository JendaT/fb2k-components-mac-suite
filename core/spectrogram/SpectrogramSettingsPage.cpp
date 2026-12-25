#include "spectrogram/SpectrogramSettingsPage.h"
#include "common/Numbers.h"
#include "spectrogram/SpectrogramThemes.h"
#include <algorithm>

JL_COMPONENT_BEGIN(spectrogram)

namespace {
using namespace config;
using Kind = SettingRow::Kind;
using Choices = std::vector<std::pair<std::int64_t, std::string>>;

// The key without the component's prefix.
std::string idOf(const char* key) {
    const std::string whole = key;
    return whole.substr(whole.find('.') + 1);
}

SettingRow card(const char* label, int column) { return {.kind = Kind::Heading, .label = label, .column = column}; }
SettingRow caption(const char* label) { return {.kind = Kind::Note, .label = label}; }
SettingRow hint(const char* text) { return {.kind = Kind::Note, .help = text}; }

SettingRow stored(Kind kind, const char* key, double fallback, const char* label, const char* help) {
    return {.kind = kind, .id = idOf(key), .label = label, .help = help, .key = key, .fallback = fallback};
}

// A stored number that isn't on offer shows the default.
SettingRow choice(const char* key, int fallback, const char* label, Choices choices, const char* help = "") {
    SettingRow row = stored(Kind::Choice, key, fallback, label, help);
    row.read = [key, fallback, choices](SettingsStore& store) {
        const std::int64_t v = store.getInt(key, fallback);
        const bool offered = std::any_of(choices.begin(), choices.end(), [v](const auto& c) { return c.first == v; });
        return static_cast<double>(offered ? v : fallback);
    };
    row.choices = std::move(choices);
    return row;
}

SettingRow toggle(const char* key, bool fallback, const char* label, const char* help) {
    return stored(Kind::Toggle, key, fallback ? 1 : 0, label, help);
}

SettingRow slider(const char* key, int fallback, int low, int high, const char* unit, const char* label, const char* help) {
    SettingRow row = stored(Kind::Slider, key, fallback, label, help);
    row.low = low;
    row.high = high;
    row.unit = unit;
    row.wholeSteps = true;
    return row;
}

SettingRow colour(const char* key, uint32_t fallback, const char* label) {
    SettingRow row = stored(Kind::Colour, key, fallback, label, "");
    row.sameLine = true;
    return row;
}

int lowest(SettingsStore& store) { return static_cast<int>(store.getInt(kKeyMinHz, kDefaultMinHz)); }
int highest(SettingsStore& store) { return static_cast<int>(store.getInt(kKeyMaxHz, kDefaultMaxHz)); }

void addAnalysis(std::vector<SettingRow>& rows) {
    rows.push_back(card("Analysis", 0));
    rows.push_back(choice(kKeyAnalysisMode, kDefaultAnalysisMode, "Resolution",
        {{SpectrogramEngine::ModeReassigned, "Reassigned"}, {SpectrogramEngine::ModeMultiRes, "Multi-resolution"},
         {SpectrogramEngine::ModeStandard, "Standard"}},
        "Reassigned: thin tonal lines and short kicks together. Multi-resolution: a 4x window "
        "for bass, sharper lines but smeared kicks. Standard: one window everywhere."));

    SettingRow fft = choice(kKeyFftSize, kDefaultFftSize, "FFT size",
        {{1024, "1024"}, {2048, "2048"}, {4096, "4096"}, {8192, "8192"}, {16384, "16384"}},
        "At 44.1/48 kHz, scaled up at higher rates. Larger: finer pitch, blurrier timing.");
    // An unknown size shows the first one, not the default.
    fft.read = [](SettingsStore& store) { return static_cast<double>(static_cast<int>(store.getInt(kKeyFftSize, kDefaultFftSize))); };
    rows.push_back(fft);

    rows.push_back(choice(kKeyWindow, kDefaultWindow, "Window",
        {{SpectrogramEngine::WindowHann, "Hann"}, {SpectrogramEngine::WindowBlackmanHarris, "Blackman-Harris"}},
        "Blackman-Harris keeps loud tones from smearing over quiet detail at wide dB ranges."));
    rows.push_back(choice(kKeyChannel, kDefaultChannel, "Channel",
        {{ChannelMid, "Mid (L + R)"}, {ChannelLeft, "Left"}, {ChannelRight, "Right"}, {ChannelSide, "Side (L − R)"}}));
    rows.push_back(choice(kKeyFreqScale, kDefaultFreqScale, "Frequency scale",
        {{SpectrogramEngine::ScaleLog, "Logarithmic"}, {SpectrogramEngine::ScaleMel, "Mel"}, {SpectrogramEngine::ScaleLinear, "Linear"}}));

    SettingRow low = stored(Kind::Integer, kKeyMinHz, kDefaultMinHz, "Frequency range", "");
    low.low = 10;
    low.high = 2000;
    low.write = [](SettingsStore& store, double v) { setFrequencyRange(store, static_cast<int>(v), highest(store)); };
    rows.push_back(low);
    SettingRow high = stored(Kind::Integer, kKeyMaxHz, kDefaultMaxHz, "to", "Changing the scale or range clears the picture.");
    high.low = 1000;
    high.high = 96000;
    high.unit = "Hz";
    high.sameLine = true;
    high.write = [](SettingsStore& store, double v) { setFrequencyRange(store, lowest(store), static_cast<int>(v)); };
    rows.push_back(high);
}

void addColours(std::vector<SettingRow>& rows) {
    using namespace colormap;
    rows.push_back(card("Colours", 0));
    Choices maps = {{kCustomMap, "Custom"}};
    for (int i = 0; i < kMapCount; ++i) maps.emplace_back(i, kMaps[i].name);
    SettingRow map = choice(kKeyColormap, kDefaultColormap, "Colormap", std::move(maps));
    map.write = [](SettingsStore& store, double v) {
        store.setInt(kKeyColormap, static_cast<int>(v));
        applyColormap(store, static_cast<int>(v));
    };
    rows.push_back(map);

    // The custom ramp: floor (silence) up to peak (top level)
    static constexpr const char* kStops[kCustomColorCount] = {"Floor", "Low", "Mid", "Peak"};
    for (int i = 0; i < kCustomColorCount; ++i) {
        SettingRow stop = colour(kKeyCustomColors[i], customColorSeed(kDefaultColormap, i), kStops[i]);
        stop.help = std::string(kStops[i]) + " colour of the ramp";
        stop.sameLine = i > 0;
        stop.write = [i](SettingsStore& store, double v) {
            store.setInt(kKeyCustomColors[i], num::toInt64(v));
            store.setInt(kKeyColormap, kCustomMap);   // an edited ramp no longer matches a preset
        };
        rows.push_back(stop);
    }
    rows.push_back(hint("A preset fills in these colours; editing one switches to Custom. Theme ramps also "
                        "set the panel colours below."));

    rows.push_back(caption("Panel"));
    rows.push_back(caption("Light mode"));
    rows.push_back(colour(kKeyBgColorLight, kDefaultBgColorLight, "Background"));
    rows.push_back(colour(kKeyGridColorLight, kDefaultGridColorLight, "Grid"));
    rows.push_back(caption("Dark mode"));
    rows.push_back(colour(kKeyBgColorDark, kDefaultBgColorDark, "Background"));
    rows.push_back(colour(kKeyGridColorDark, kDefaultGridColorDark, "Grid"));
    rows.push_back(caption("Use"));
    SettingRow use = choice(kKeyColorMode, kDefaultColorMode, "",
        {{ColorModeSystem, "System"}, {ColorModeLight, "Light mode"}, {ColorModeDark, "Dark mode"}},
        "Margins around the plot; labels take their colour from the background. System "
        "follows foobar2000's light or dark appearance.");
    use.sameLine = true;
    rows.push_back(use);
    rows.push_back(slider(kKeyGridOpacity, kDefaultGridOpacity, 0, 100, "%", "Grid opacity",
        "Lines across the plot at the labelled frequencies; 0% hides them."));
}

void addDisplay(std::vector<SettingRow>& rows) {
    rows.push_back(card("Display", 1));
    rows.push_back(slider(kKeyTopDb, kDefaultTopDb, -40, 0, " dB", "Top level",
        "Level shown in the brightest colour. Lower it for quiet material."));
    rows.push_back(slider(kKeyRangeDb, kDefaultRangeDb, 40, 140, " dB", "Range",
        "dB span below the top level. Smaller: more contrast, less quiet detail."));
    rows.push_back(choice(kKeySlopeTenths, kDefaultSlopeTenths, "Slope",   // tenths of dB per octave
        {{0, "Off"}, {15, "1.5 dB/octave"}, {30, "3 dB/octave"}, {45, "4.5 dB/octave"}, {60, "6 dB/octave"}},
        "Tilt around 1 kHz that brightens treble; the dB scale is then exact only at 1 kHz."));
    rows.push_back(choice(kKeyScrollSpeed, kDefaultScrollSpeed, "Scroll speed",
        {{30, "30 pt/s"}, {60, "60 pt/s"}, {120, "120 pt/s"}, {240, "240 pt/s"}}));
}

void addLayout(std::vector<SettingRow>& rows) {
    rows.push_back(card("Layout", 1));
    rows.push_back(choice(kKeyOrientation, kDefaultOrientation, "Orientation",
        {{OrientationHorizontal, "Horizontal — frequency along X"}, {OrientationVertical, "Vertical — frequency along Y"}},
        "As in the Spectrum Analyzer: the same setting lines up their frequency axes."));
    rows.push_back(toggle(kKeyReverseScroll, kDefaultReverseScroll, "Reverse scroll direction",
        "New audio enters at the bottom (horizontal) or the left (vertical)."));
    rows.push_back(choice(kKeyFullScreenOrientation, kDefaultFullScreenOrientation, "Full screen",
        {{kFullScreenSameAsPanel, "Same as panel"}, {OrientationHorizontal, "Horizontal"}, {OrientationVertical, "Vertical"}},
        "Orientation of the full-screen view (double-click the spectrogram)."));
}

void addLabels(std::vector<SettingRow>& rows) {
    rows.push_back(card("Labels", 1));
    rows.push_back(toggle(kKeyShowFreqAxis, kDefaultShowFreqAxis, "Frequency axis",
        "Right of the plot (vertical) or below it (horizontal)."));
    rows.push_back(toggle(kKeyShowLegend, kDefaultShowLegend, "dB colour scale",
        "Colour bar with its dB levels on the right."));
    Choices sizes;
    for (int size = kMinFontSize; size <= kMaxFontSize; ++size) sizes.emplace_back(size, std::to_string(size) + " pt");
    rows.push_back(choice(kKeyFreqFontSize, kDefaultFreqFontSize, "Frequency text", sizes));
    SettingRow scale = choice(kKeyDbFontSize, kDefaultDbFontSize, "dB text", sizes);
    scale.sameLine = true;
    rows.push_back(scale);
}
}

std::vector<SettingRow> settingsPage() {
    std::vector<SettingRow> rows;
    addAnalysis(rows);
    addColours(rows);
    addDisplay(rows);
    addLayout(rows);
    addLabels(rows);
    return rows;
}

bool startsGroup(const SettingRow& row, std::int64_t choice) {
    return row.key == kKeyColormap && (choice == 0 || choice == colormap::kFirstThemeMap);
}

double shownNumber(const SettingRow& row, SettingsStore& store) {
    if (row.kind == Kind::Slider || row.kind == Kind::Integer)
        return static_cast<double>(store.getInt(row.key, num::toInt64(row.fallback)));
    return settingValue(row, store);
}

std::string shownText(const SettingRow& row, SettingsStore& store) {
    const double v = shownNumber(row, store);
    if (row.kind == Kind::Slider) return num::fixed(v, 0) + row.unit;
    if (row.kind == Kind::Integer) return num::fixed(v, 0);
    for (const auto& [number, name] : row.choices)
        if (static_cast<double>(number) == v) return name;
    return {};
}

std::vector<std::string> alsoChanged(const SettingRow& row) {
    std::vector<std::string> ramp;
    for (const char* key : kKeyCustomColors) {
        if (row.key == key) return {idOf(kKeyColormap)};
        ramp.push_back(idOf(key));
    }
    if (row.key == kKeyColormap) {
        for (const char* key : {kKeyBgColorLight, kKeyGridColorLight, kKeyBgColorDark, kKeyGridColorDark}) ramp.push_back(idOf(key));
        return ramp;
    }
    if (row.key == kKeyMinHz) return {idOf(kKeyMaxHz)};
    return {};
}

int setFrequencyRange(SettingsStore& store, int low, int high) {
    if (high <= low + 100) high = low + 100;
    store.setInt(kKeyMinHz, low);
    store.setInt(kKeyMaxHz, high);
    return high;
}

JL_COMPONENT_END
