//
//  MeterPreferences.cpp
//  core/levelmeter
//

#include "levelmeter/MeterPreferences.h"
#include "common/Numbers.h"
#include "levelmeter/LevelMeterConfig.h"
#include <iterator>
#include <utility>

JL_COMPONENT_BEGIN(levelmeter)

namespace {

using Kind = SettingRow::Kind;
using Choices = std::vector<std::pair<std::int64_t, std::string>>;
using Rule = std::function<bool(SettingsStore &)>;

// The page takes what is stored as 32 bits, unlike the meter, which clamps it.
int stored(SettingsStore &store, const char *key, int fallback) { return (int)getConfigInt(store, key, fallback); }

bool digital(SettingsStore &store) { return stored(store, kKeyStyle, kDefaultStyle) == (int)MeterStyle::Digital; }
bool analog(SettingsStore &store) { return !digital(store); }
bool dbfsScale(SettingsStore &store) {
    return digital(store) && stored(store, kKeyScale, kDefaultScale) == (int)ScaleType::Dbfs;
}
bool rmsShown(SettingsStore &store) { return stored(store, kKeyBarMode, kDefaultBarMode) != (int)BarMode::Peak; }

std::function<std::string(SettingsStore &)> note(const char *text) {
    return [text](SettingsStore &) { return std::string(text); };
}
std::function<std::string(double)> withUnit(const char *unit) {
    return [unit](double v) { return num::fixed(v, 0) + unit; };
}

SettingRow heading(const char *title, int column, Rule visible = nullptr) {
    SettingRow r;
    r.kind = Kind::Heading;
    r.id = r.label = title;
    r.column = column;
    r.visible = std::move(visible);
    return r;
}

SettingRow row(Kind kind, const char *key, int fallback, const char *label, const char *help) {
    SettingRow r;
    r.kind = kind;
    r.id = key;
    r.key = settingKey(key);
    r.label = label;
    r.help = help;
    r.fallback = fallback;
    r.read = [key, fallback](SettingsStore &store) { return (double)stored(store, key, fallback); };
    return r;
}

SettingRow choice(const char *key, int fallback, const char *label, Choices choices, const char *help) {
    SettingRow r = row(Kind::Choice, key, fallback, label, help);
    r.choices = std::move(choices);
    return r;
}

SettingRow slider(const char *key, int fallback, const char *label, int low, int high, int step,
                  std::function<std::string(double)> format, const char *help) {
    SettingRow r = row(Kind::Slider, key, fallback, label, help);
    r.low = low;
    r.high = high;
    r.step = step;
    r.format = std::move(format);
    return r;
}

SettingRow toggle(const char *key, bool fallback, const char *label, const char *help) {
    SettingRow r = row(Kind::Toggle, key, fallback ? 1 : 0, label, help);
    r.read = [key, fallback](SettingsStore &store) { return getConfigBool(store, key, fallback) ? 1.0 : 0.0; };
    return r;
}

SettingRow colour(int index, bool dark) {
    const char *key = dark ? kKeyColorDark[index] : kKeyColorLight[index];
    SettingRow r = row(Kind::Colour, key, 0, dark ? "" : kColorNames[index], "");
    r.fallback = defaultColor(index, dark);
    r.unit = dark ? "Dark" : "Light";
    r.sameLine = dark;
    r.read = [index, dark](SettingsStore &store) { return (double)getColor(store, index, dark); };
    r.write = [key](SettingsStore &store, double v) {
        setConfigInt(store, key, num::toInt64(v));
        // A manual colour edit means the palette no longer matches a theme.
        setConfigInt(store, kKeyTheme, 0);
    };
    return r;
}

SettingRow when(Rule visible, SettingRow r) {
    r.visible = std::move(visible);
    return r;
}

} // namespace

std::vector<SettingRow> preferenceRows() {
    std::vector<SettingRow> rows;
    const auto add = [&rows](SettingRow r) -> SettingRow & { return rows.emplace_back(std::move(r)); };

    // ---------- Left column ----------

    add(heading("Display", 0));
    add(choice(kKeyStyle, kDefaultStyle, "Style",
               { { (int)MeterStyle::Digital, "Digital" }, { (int)MeterStyle::Analog, "Analog VU" } },
               "Bars with loudness and stereo figures, or moving-coil needle faces."));
    add(when(digital, choice(kKeyOrientation, kDefaultOrientation, "Orientation",
               { { (int)Orientation::Auto, "Auto" }, { (int)Orientation::Vertical, "Vertical" },
                 { (int)Orientation::Horizontal, "Horizontal" } },
               "Auto runs the bars along the panel's longer side.")));
    {
        static const char *const kSizeNames[] = { "Small", "Medium", "Large", "Extra large" };
        static_assert(std::size(kSizeNames) == std::size(kTextSizes));
        Choices sizes;
        for (std::size_t i = 0; i < std::size(kTextSizes); ++i) {
            sizes.emplace_back(kTextSizes[i], std::string(kSizeNames[i]) + " (" + std::to_string(kTextSizes[i]) + " pt)");
        }
        SettingRow &r = add(when(digital, choice(kKeyTextSize, kDefaultTextSize, "Text size", std::move(sizes),
                                                 "Readouts, scales, labels and loudness figures.")));
        r.read = [](SettingsStore &store) { return (double)getTextSize(store); };
    }
    add(when(digital, choice(kKeyBarMode, kDefaultBarMode, "Bars",
               { { (int)BarMode::PeakAndRms, "Peak + RMS" }, { (int)BarMode::Peak, "Peak" }, { (int)BarMode::Rms, "RMS" } },
               "Peak + RMS: the wide bar is RMS, the slim column above it the peak.")));
    add(when(digital, choice(kKeyScale, kDefaultScale, "Scale",
               { { (int)ScaleType::Dbfs, "dBFS" }, { (int)ScaleType::K20, "K-20" },
                 { (int)ScaleType::K14, "K-14" }, { (int)ScaleType::K12, "K-12" } },
               "K-system: 0 at -20 / -14 / -12 dBFS; green below 0, yellow to +4, red above.")));
    add(when(digital, choice(kKeySpacing, kDefaultSpacing, "Scale spacing",
               { { (int)ScaleSpacing::Extended, "Extended top" }, { (int)ScaleSpacing::Linear, "Linear" } },
               "Extended gives the top 20 dB half the bar.")));
    {
        Choices floors;
        for (int f : kFloorChoices) floors.emplace_back(f, std::to_string(f) + " dB");
        add(when(digital, choice(kKeyFloorDb, kDefaultFloorDb, "Range", std::move(floors),
                                 "Level at the bottom of the bars.")));
    }
    add(when(digital, toggle(kKeySegments, kDefaultSegments, "LED segments",
                             "Bars split into segments like an LED meter.")));

    add(heading("Appearance", 0));
    {
        Choices themes;
        for (int index : kMeterThemeMenuOrder) themes.emplace_back(index, kMeterThemes[index].name);
        SettingRow &r = add(choice(kKeyTheme, kDefaultMeterTheme, "Theme", std::move(themes), ""));
        r.write = [](SettingsStore &store, double v) {
            setConfigInt(store, kKeyTheme, num::toInt64(v));
            applyThemeToConfig(store, (int)v);   // no-op for Custom
        };
    }
    for (int i = 0; i < kColorCount; ++i) {
        add(colour(i, false));
        add(colour(i, true));
    }
    add(choice(kKeyColorMode, kDefaultColorMode, "Use",
               { { ColorModeSystem, "System" }, { ColorModeLight, "Light mode" }, { ColorModeDark, "Dark mode" } },
               "Editing a colour switches Theme to Custom. The Vintage and Dark faces keep their "
               "own colours. System follows foobar2000's light or dark appearance."))
        .read = [](SettingsStore &store) { return (double)getColorMode(store); };
    add(toggle(kKeyGlass, kDefaultGlass, "Glass background",
               "Translucent blur behind the meter instead of the background colour."));

    // ---------- Right column ----------

    add(heading("Show", 1, digital));
    add(toggle(kKeyShowReadouts, kDefaultShowReadouts, "Readouts",
               "Highest peak above each bar (click to reset) and the loudness values."));
    add(toggle(kKeyShowLoudness, kDefaultShowLoudness, "Loudness",
               "Momentary and short-term bars; integrated, range, true peak and PLR."));
    add(toggle(kKeyShowCorrelation, kDefaultShowCorrelation, "Correlation", "+1 mono, 0 wide, below 0 out of phase."))
        .read = [](SettingsStore &store) { return getShowCorrelation(store) ? 1.0 : 0.0; };
    add(toggle(kKeyShowBalance, kDefaultShowBalance, "Balance", "Which channel is louder; full scale at 12 dB."))
        .read = [](SettingsStore &store) { return getShowBalance(store) ? 1.0 : 0.0; };

    add(heading("Levels", 1));
    add(toggle(kKeyTruePeak, kDefaultTruePeak, "True peak (4x oversampled)",
               "Catches peaks between samples, which can pass 0 dBFS after conversion."));
    {
        SettingRow &r = add(when(digital, slider(kKeyRmsMs, kDefaultRmsMs, "RMS window", kMinRmsMs, kMaxRmsMs, 10,
                                                 withUnit(" ms"), "")));
        r.enabled = rmsShown;
        r.note = note("Bars show peak only");
    }
    add(when(digital, toggle(kKeyRmsSinePeak, kDefaultRmsSinePeak, "RMS +3 dB",
                             "A full-scale sine reads 0 dB on both peak and RMS (AES17).")))
        .enabled = rmsShown;
    add(when(digital, slider(kKeyPeakFallTenths, kDefaultPeakFallTenths, "Peak fall", kMinPeakFallTenths, kMaxPeakFallTenths, 1,
                             [](double v) { return num::fixed(v / 10.0, 1) + " dB/s"; },
                             "11.8 dB/s is the usual digital meter rate (20 dB in 1.7 s).")));
    {
        SettingRow &r = add(when(digital, slider(kKeyPeakHoldMs, kDefaultPeakHoldMs, "Peak hold", 0, kMaxPeakHoldMs, 100,
                                                 [](double v) { return v == 0 ? "Off" : num::fixed(v / 1000.0, 1) + " s"; }, "")));
        r.enabled = [](SettingsStore &store) { return !getConfigBool(store, kKeyHoldForever, kDefaultHoldForever); };
        r.note = note("Held until clicked");
    }
    add(when(digital, toggle(kKeyHoldForever, kDefaultHoldForever, "Hold peaks until clicked", "")));
    {
        Choices runs;
        for (int n : kOverSampleChoices) runs.emplace_back(n, std::to_string(n) + (n == 1 ? " sample" : " samples"));
        add(when(digital, choice(kKeyOverSamples, kDefaultOverSamples, "Clip light after", std::move(runs),
                                 "Full-scale samples in a row; 3 is the usual test for a real clip. "
                                 "1 lights on any peak at 0 dBFS (true peak when that is on).")))
            .read = [](SettingsStore &store) { return (double)getOverSamples(store); };
    }
    add(when(digital, toggle(kKeyResetPeaksOnTrack, kDefaultResetPeaksOnTrack, "Reset peaks on track change",
                             "Clears maxima and clip lights; off keeps overs latched until you click the bars.")));
    add(when(dbfsScale, slider(kKeyWarnDb, kDefaultWarnDb, "Warning from", kMinZoneDb, 0, 1, withUnit(" dBFS"), "")));
    add(when(dbfsScale, slider(kKeyOverDb, kDefaultOverDb, "Over from", kMinZoneDb, 0, 1, withUnit(" dBFS"),
                               "Where the bars turn the warning and over colours (dBFS scale).")));

    add(heading("Loudness", 1, digital));
    {
        const auto told = [](int target) {
            switch (target) {
                case -9: return " (club, loud masters)";
                case -14: return " (streaming)";
                case -16: return " (podcasts, Apple)";
                case -23: return " (EBU R128)";
                case -24: return " (ATSC A/85)";
                default: return "";
            }
        };
        Choices targets;
        for (int t : kTargetChoices) targets.emplace_back(t, std::to_string(t) + " LUFS" + told(t));
        add(choice(kKeyTargetLufs, kDefaultTargetLufs, "Target", std::move(targets),
                   "Marker on the loudness bars; readings above it turn the warning colour."));
    }
    add(toggle(kKeyResetOnTrack, kDefaultResetOnTrack, "Reset on track change",
               "Off: the measurement runs across tracks until you click the figures."));

    add(heading("Analog", 1, analog));
    add(choice(kKeyFace, kDefaultFace, "Face",
               { { (int)FaceStyle::Vintage, "Vintage" }, { (int)FaceStyle::Dark, "Dark" },
                 { (int)FaceStyle::Theme, "Theme colours" } }, ""));
    add(choice(kKeyNeedleLayout, kDefaultNeedleLayout, "Meters",
               { { (int)NeedleLayout::Auto, "Auto" }, { (int)NeedleLayout::Pair, "Two faces" },
                 { (int)NeedleLayout::Single, "One face, two needles" } },
               "Auto puts two faces side by side or stacked, whichever is bigger."));
    add(choice(kKeyNeedle, kDefaultNeedle, "Ballistics",
               { { (int)NeedleBallistics::VU, "VU (300 ms)" }, { (int)NeedleBallistics::PpmDin, "PPM, DIN style" },
                 { (int)NeedleBallistics::PpmBbc, "PPM, BBC / EBU style" },
                 { (int)NeedleBallistics::PpmNordic, "PPM, Nordic style" } },
               "VU averages over 300 ms; PPMs rise fast and fall slowly."));
    add(slider(kKeyReferenceDb, kDefaultReferenceDb, "Reference", kMinReferenceDb, kMaxReferenceDb, 1,
               [](double v) { return "0 VU = " + num::fixed(v, 0) + " dBFS"; },
               "The sine level that reads 0 VU. Around -10 dBFS suits loud modern masters."));
    add(toggle(kKeyPeakLed, kDefaultPeakLed, "Peak LED", ""));
    {
        SettingRow &r = add(slider(kKeyPeakLedDb, kDefaultPeakLedDb, "Peak LED at", kMinPeakLedDb, 0, 1, withUnit(" dBFS"), ""));
        r.enabled = [](SettingsStore &store) { return getConfigBool(store, kKeyPeakLed, kDefaultPeakLed); };
        r.note = note("Peak LED is off");
    }
    return rows;
}

std::vector<bool> shownRows(std::span<const SettingRow> rows, SettingsStore &store) {
    std::vector<bool> shown(rows.size());
    std::size_t section = 0;
    bool open = true;
    for (std::size_t i = 0; i < rows.size(); ++i) {
        const bool visible = !rows[i].visible || rows[i].visible(store);
        if (rows[i].kind == Kind::Heading) {
            section = i;
            open = visible;
        } else if (open && visible) {
            shown[i] = shown[section] = true;
        }
    }
    return shown;
}

std::string valueText(const SettingRow &row, SettingsStore &store) {
    if (row.note && row.enabled && !row.enabled(store)) return row.note(store);
    return row.format(row.read(store));
}

JL_COMPONENT_END
