//
//  IntakeSettings.cpp
//  foo_jl_intake
//

#include "intake/IntakeSettings.h"

#include <algorithm>

#include "intake/IntakeSettingsParse.h"
#include "intake/IntakeTint.h"

JL_COMPONENT_BEGIN(intake)
namespace config {

namespace {

PaletteSettings readPalette(SettingsStore &store) {
    return paletteFromSettings([&](const char *key) { return store.getInt(storedKey(key), kTintSettingAbsent); });
}

} // anonymous namespace

std::string storedKey(const char *key) {
    return std::string(kPrefix) + key;
}

IntakeSettings load(SettingsStore &store, int defaultLogLevel, path::Style style) {
    const auto number = [&](const char *key, int64_t fallback) { return store.getInt(storedKey(key), fallback); };
    const auto text = [&](const char *key) { return store.getString(storedKey(key), ""); };
    IntakeSettings s;
    s.cliPath = trimmedSetting(text(kCliPath));
    s.useBundledCli = number(kUseBundledCli, 0) != 0;
    s.bunPath = trimmedSetting(text(kBunPath));
    s.rulesDir = trimmedSetting(text(kRulesDir));
    s.logLevel = static_cast<int>(std::clamp<int64_t>(number(kLogLevel, defaultLogLevel), 0, 2));
    s.decorStats = number(kDecorStats, 0) != 0;
    s.logFile = number(kLogFile, 0) != 0;
    WatchFolderList folders = parseWatchFolders(text(kWatchFolders), style);
    s.watchFolders = std::move(folders.folders);
    s.ignoredWatchFolders = std::move(folders.ignored);
    ShareLinkList links = parseShareLinks(text(kShareLinks), style);
    s.shareLinks = std::move(links.links);
    s.ignoredShareLinks = std::move(links.ignored);
    s.confirmReject = confirmSetting(number(kConfirmReject, kConfirmSettingDefault));
    s.confirmGc = confirmSetting(number(kConfirmGc, kConfirmSettingDefault));
    s.autoScan = autoScanSetting(number(kAutoScan, kAutoScanSettingDefault));
    PaletteSettings tints = readPalette(store);
    s.palette = tints.palette;
    s.tintProblems = std::move(tints.problems);
    return s;
}

IntakePalette loadPalette(SettingsStore &store) {
    return readPalette(store).palette;
}

} // namespace config
JL_COMPONENT_END
