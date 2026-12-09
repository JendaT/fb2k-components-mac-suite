//
//  ShellTrialService.mm
//  foo_simplaylist_mac
//
//  See ShellTrialService.h. The SDK calls, checked against SDK-2026-10-01:
//    core_api::get_profile_path()              core_api.h:29, a file:// URL
//    ui_element_mac::enumerate(), match_name   service.h:248, ui_element_mac.h:12
//    componentversion::enumerate()             service.h:248; get_file_name and get_component_version at
//                                              componentversion.h:6 and :8
//    standard_commands::main_restart()         menu_helpers.h:141, run_main(guid_main_restart) at :115
//    fb2k::configStore::getConfigString        configStore.h:38 (probe builds only)
//

#include "ShellTrialService.h"

#include "../fb2k_sdk.h"
#include "SDKGuard.h"

#include <ctime>
#include <vector>

namespace simplaylist {

namespace {

const char kFileScheme[] = "file://";

#if SIMPLAYLIST_PROBE
int g_restartsRecorded = 0;  // main thread
#endif

}  // namespace

std::string shellTrialProfileDirectory() {
    __block std::string path;
    runGuarded("Shell trial: profile path", ^{
        const char *profile = core_api::get_profile_path();
        if (profile) path = profile;
    });
    const std::string scheme = kFileScheme;
    if (path.compare(0, scheme.size(), scheme) != 0) return std::string();
    path.erase(0, scheme.size());
    return path;
}

ShellTrialFiles shellTrialFiles() { return ShellTrialFiles(shellTrialProfileDirectory()); }

bool elementResolves(const char *name) {
    __block bool found = false;
    runGuarded("Shell trial: element lookup", ^{
        for (auto element : ui_element_mac::enumerate()) {
            if (element->match_name(name)) {
                found = true;
                return;
            }
        }
    });
    return found;
}

bool shellElementResolves() { return elementResolves(kShellElementName); }

ShellElements resolvedShellElements() {
    __block ShellElements found;
    runGuarded("Shell trial: element lookup", ^{
        for (auto element : ui_element_mac::enumerate()) {
            if (element->match_name("albumart_ext")) found.albumArt = true;
            if (element->match_name("spectrum")) found.spectrum = true;
            if (element->match_name("plorg")) found.plorg = true;
            if (element->match_name("biography")) found.biography = true;
            if (element->match_name("playback_controls")) found.playbackControls = true;
            if (element->match_name("waveform-seekbar")) found.waveformSeekbar = true;
        }
    });
    return found;
}

std::vector<ComponentVersionEntry> loadedComponentVersions() {
    __block std::vector<ComponentVersionEntry> entries;
    runGuarded("Shell trial: component versions", ^{
        for (auto component : componentversion::enumerate()) {
            // One component that throws costs only its own entry.
            try {
                pfc::string8 file, version;
                component->get_file_name(file);
                component->get_component_version(version);
                entries.push_back({std::string(file.c_str()), std::string(version.c_str())});
            } catch (...) {
            }
        }
    });
    return entries;
}

std::optional<std::string> loadedShellVersion() { return shellVersionFrom(loadedComponentVersions()); }

bool restartForShellTrial() {
#if SIMPLAYLIST_PROBE
    g_restartsRecorded++;
    return true;
#else
    __block bool ran = false;
    runGuarded("Shell trial: restart", ^{
        ran = standard_commands::main_restart();
    });
    return ran;
#endif
}

std::string shellProfileForDisplay() {
    const std::string profile = shellTrialProfileDirectory();
    if (profile.empty()) return profile;
    NSString *path = [[NSString stringWithUTF8String:profile.c_str()] stringByAbbreviatingWithTildeInPath];
    return path.UTF8String ?: profile;
}

ShellSwitchResult performShellSwitchAndRestart() {
    ShellSwitchResult result;
    ShellTrialFiles files = shellTrialFiles();
    result.outcome = files.switchToShell(shellTrialLayoutLine(), static_cast<int64_t>(std::time(nullptr)));
    if (result.outcome.result == ShellTrialFiles::Outcome::Result::Done) result.restartFailed = !restartForShellTrial();
    return result;
}

#if SIMPLAYLIST_PROBE
int shellTrialRestartsRecorded() { return g_restartsRecorded; }

std::optional<std::string> shellTrialLayoutIdSha256() {
    __block std::optional<std::string> sha;
    runGuarded("Shell trial: layout id", ^{
        auto store = fb2k::configStore::get();
        if (!store.is_valid()) return;
        fb2k::stringRef value = store->getConfigString("Mac.UI.layoutID", nullptr);
        if (value.is_valid() && value->c_str()) sha = shellTrialSha256(value->c_str());
    });
    return sha;
}
#endif

}  // namespace simplaylist
