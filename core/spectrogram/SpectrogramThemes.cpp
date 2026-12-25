#include "spectrogram/SpectrogramThemes.h"
#include "common/Colour.h"

JL_COMPONENT_BEGIN(spectrogram)
namespace config {

using namespace colormap;

uint32_t customColorSeed(int index, int i) {
    const Argb color{0xFF000000u | customColorFromMap(index, i)};
    return isDisplayP3Map(index) ? color.value : Argb::from(toDisplayP3({color.rgba(), ColourSpace::Srgb})).value;
}

uint32_t customColor(SettingsStore& store, int i) {
    return static_cast<uint32_t>(store.getInt(kKeyCustomColors[i], customColorSeed(kDefaultColormap, i)));
}

void applyColormap(SettingsStore& store, int index) {
    if (index < 0 || index >= kMapCount) return;
    for (int i = 0; i < kCustomColorCount; ++i) store.setInt(kKeyCustomColors[i], customColorSeed(index, i));
    if (index >= kFirstThemeMap) {
        const ThemePanel& t = kThemePanels[index - kFirstThemeMap];
        store.setInt(kKeyBgColorLight, t.bgLight);
        store.setInt(kKeyGridColorLight, t.gridLight);
        store.setInt(kKeyBgColorDark, t.bgDark);
        store.setInt(kKeyGridColorDark, t.gridDark);
    }
}

void buildLut(SettingsStore& store, int index, uint32_t* lut) {
    if (index != kCustomMap) return colormap::buildLut(index, lut);
    uint32_t colors[kCustomColorCount];
    for (int i = 0; i < kCustomColorCount; ++i) colors[i] = customColor(store, i);
    buildCustomLut(colors, lut);
}

} // namespace config
JL_COMPONENT_END
