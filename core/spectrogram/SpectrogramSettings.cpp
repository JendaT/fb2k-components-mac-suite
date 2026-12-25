#include "spectrogram/SpectrogramSettings.h"
#include <algorithm>

JL_COMPONENT_BEGIN(spectrogram)
namespace config {

static int read(SettingsStore& store, const char* key, int fallback) {
    return static_cast<int>(store.getInt(key, fallback));
}
static uint32_t readColor(SettingsStore& store, const char* key, uint32_t fallback) {
    return static_cast<uint32_t>(store.getInt(key, fallback));
}

Analysis readAnalysis(SettingsStore& store) {
    Analysis a;
    a.engine.fftSize = read(store, kKeyFftSize, kDefaultFftSize);
    a.engine.mode    = read(store, kKeyAnalysisMode, kDefaultAnalysisMode);
    a.engine.window  = read(store, kKeyWindow, kDefaultWindow);
    a.engine.scale   = read(store, kKeyFreqScale, kDefaultFreqScale);
    a.engine.minHz   = static_cast<double>(store.getInt(kKeyMinHz, kDefaultMinHz));
    a.engine.maxHz   = static_cast<double>(store.getInt(kKeyMaxHz, kDefaultMaxHz));
    a.engine.topDb   = static_cast<float>(store.getInt(kKeyTopDb, kDefaultTopDb));
    a.engine.rangeDb = static_cast<float>(store.getInt(kKeyRangeDb, kDefaultRangeDb));
    a.engine.slopeDb = static_cast<float>(store.getInt(kKeySlopeTenths, kDefaultSlopeTenths)) / 10.0f;
    a.channel = read(store, kKeyChannel, kDefaultChannel);
    a.scrollSpeed = static_cast<int>(std::clamp<std::int64_t>(store.getInt(kKeyScrollSpeed, kDefaultScrollSpeed), 10, 480));
    return a;
}

Display readDisplay(SettingsStore& store, bool fullScreen) {
    Display d;
    int orientation = read(store, kKeyOrientation, kDefaultOrientation);
    if (fullScreen) {
        const int own = read(store, kKeyFullScreenOrientation, kDefaultFullScreenOrientation);
        if (own == OrientationHorizontal || own == OrientationVertical) orientation = own;
    }
    d.horizontal = orientation == OrientationHorizontal;
    d.reverse = store.getBool(kKeyReverseScroll, kDefaultReverseScroll);
    d.scale = read(store, kKeyFreqScale, kDefaultFreqScale);
    d.minHz = read(store, kKeyMinHz, kDefaultMinHz);
    d.maxHz = std::max(read(store, kKeyMaxHz, kDefaultMaxHz), d.minHz + 100);
    d.topDb = read(store, kKeyTopDb, kDefaultTopDb);
    d.rangeDb = std::max(10, read(store, kKeyRangeDb, kDefaultRangeDb));
    d.colormap = read(store, kKeyColormap, kDefaultColormap);
    d.gridOpacity = read(store, kKeyGridOpacity, kDefaultGridOpacity);
    d.showFreqAxis = store.getBool(kKeyShowFreqAxis, kDefaultShowFreqAxis);
    d.showLegend = store.getBool(kKeyShowLegend, kDefaultShowLegend);
    d.freqFontSize = std::clamp(read(store, kKeyFreqFontSize, kDefaultFreqFontSize), kMinFontSize, kMaxFontSize);
    d.dbFontSize = std::clamp(read(store, kKeyDbFontSize, kDefaultDbFontSize), kMinFontSize, kMaxFontSize);
    d.bgColorLight = readColor(store, kKeyBgColorLight, kDefaultBgColorLight);
    d.bgColorDark = readColor(store, kKeyBgColorDark, kDefaultBgColorDark);
    d.gridColorLight = readColor(store, kKeyGridColorLight, kDefaultGridColorLight);
    d.gridColorDark = readColor(store, kKeyGridColorDark, kDefaultGridColorDark);
    d.colorMode = read(store, kKeyColorMode, kDefaultColorMode);
    return d;
}

bool Display::misplacedIn(const Display& next) const {
    return scale >= 0 && (next.scale != scale || next.minHz != minHz || next.maxHz != maxHz ||
                          next.horizontal != horizontal || next.reverse != reverse);
}

} // namespace config
JL_COMPONENT_END
