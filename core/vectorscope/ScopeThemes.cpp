#include "vectorscope/ScopeThemes.h"

JL_COMPONENT_BEGIN(vectorscope)
void applyTheme(SettingsStore& store, int index) {
    if (index <= 0 || index >= kThemeCount) return;
    storeColours(store, kKeysLight, kThemes[index].light);
    storeColours(store, kKeysDark, kThemes[index].dark);
}

int matchingTheme(SettingsStore& store) {
    const ColourSet light = loadColours(store, kKeysLight, kDefaultLight), dark = loadColours(store, kKeysDark, kDefaultDark);
    for (int i = 1; i < kThemeCount; ++i)
        if (kThemes[i].light == light && kThemes[i].dark == dark) return i;
    return 0;
}
JL_COMPONENT_END
