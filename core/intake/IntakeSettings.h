//
//  IntakeSettings.h
//  foo_jl_intake
//
//  The component's settings: their keys in foobar2000's configStore, under
//  "foo_jl_intake." (PLAN.md 3.9), and what is read from them.
//  fb2k/IntakeConfig has the store itself.
//
//  On the preferences page (B5, IntakePreferencesController):
//   - cli_path (string): the user's own intake CLI, which wins over the
//     bundled one. Default empty.
//   - use_bundled_cli (int, 0 or 1): run the CLI in the component's bundle
//     while cli_path is empty. Default 0: with an empty cli_path nothing
//     runs and nothing is decorated (IntakeCliChoice).
//   - bun_path (string): bun for a .ts CLI; empty: probed.
//   - rules_dir (string): INTAKE_RULES_DIR for the CLI; empty: inherited.
//   - watch_folders (string, B4): extra folders to watch for sidecar
//     changes, one absolute path per line (IntakeSettingsParse
//     parseWatchFolders); default empty.
//   - share_links (string, B11): local symlinks to the music share (the
//     plorg shadow link), one absolute path per line (parseShareLinks:
//     lexically clean, "/" dropped); default empty. Their link-form rows
//     match the share's roots while the link points at a mounted share
//     (IntakeWatchSet readShareLink, IntakeMountAliases).
//   - log_level (int 0-2): Error, Info, Debug. Default 1 (2 in DEBUG builds).
//   - confirm_reject (int, 0 or 1, B6): Reject… asks first (the albums it
//     affects, an optional reason); 0 rejects at once, with no reason.
//     Default 1.
//   - confirm_gc (int, 0 or 1, B9; on the page since B10): Delete local
//     copy… asks first (the local paths, "Swap, then delete"); 0 runs gc at
//     once. Default 1.
//   - auto_scan (int, 0 or 1, B12): "Scan income folders automatically":
//     `intake scan <income>` runs by itself when new files land in an
//     income folder (IntakeAutoScanDriver); 0 never runs it. Default 1.
//   - tint_new, tint_review, tint_proposed, tint_approved, tint_placed,
//     tint_rejected (ints, B10): the row colours, sRGB 0xRRGGBBAA; absent:
//     the IntakePalette default, 0: no tint, out of range: the default
//     (IntakeTint.h). They reach the rows only through the loader's
//     palette (IntakeLoader::setPalette).
//  Hidden (docs/hidden-options.md):
//   - decor_stats (int, 0 or 1): the hidden decorate counters (B3
//     "INTAKE_DECOR_STATS"); default 0.
//   - log_file (int, 0 or 1): mirror log lines to a file.
//   - recent_collections (string): the "Assign to other collection…"
//     picker's Recent list, one name per line, most recent first (at most
//     five; IntakeCollectionSearch). Written by the picker when the user
//     confirms Assign, read when it opens; not part of load().
//   - execute_swap_after (int, 0 off, any other value on; default 1): the
//     Execute sheet's last confirmed "Swap playlist rows to the library
//     copies when done" (IntakeExecuteFollowUp). Written when Execute is
//     confirmed, read when the sheet opens; not part of load(). Its "Then
//     delete the local copies" is never saved: unticked in every sheet.
//
//  Thread-safety: as the store given.
//

#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "common/Base.h"
#include "common/Path.h"
#include "common/Settings.h"
#include "intake/IntakeDecorationMap.h"

JL_COMPONENT_BEGIN(intake)

struct IntakeSettings {
    std::string cliPath;         // the preference; what runs is chooseCli's (IntakeCliChoice)
    bool useBundledCli = false;
    std::string bunPath;
    std::string rulesDir;
    int logLevel = 1;
    bool decorStats = false;
    bool logFile = false;  // hidden: mirror log lines to ~/Library/Logs/foobar2000/jl_intake.log
    std::vector<std::string> watchFolders;        // absolute paths, in order
    std::vector<std::string> ignoredWatchFolders; // lines that were not absolute paths
    std::vector<std::string> shareLinks;          // B11: absolute, lexically clean, in order
    std::vector<std::string> ignoredShareLinks;   // lines that were not absolute paths
    bool confirmReject = true;   // B6: Reject… shows its confirmation
    bool confirmGc = true;       // B9: Delete local copy… shows its confirmation
    bool autoScan = true;        // B12: income folders are scanned automatically
    IntakePalette palette;       // B10: the tint_* keys (IntakeTint.h)
    std::vector<std::string> tintProblems;  // one line per malformed tint_* key
};

namespace config {

inline constexpr const char *kPrefix = "foo_jl_intake.";
inline constexpr const char *kCliPath = "cli_path";
inline constexpr const char *kUseBundledCli = "use_bundled_cli";
inline constexpr const char *kBunPath = "bun_path";
inline constexpr const char *kRulesDir = "rules_dir";
inline constexpr const char *kLogLevel = "log_level";
inline constexpr const char *kDecorStats = "decor_stats";
inline constexpr const char *kLogFile = "log_file";
inline constexpr const char *kWatchFolders = "watch_folders";
inline constexpr const char *kShareLinks = "share_links";
inline constexpr const char *kConfirmReject = "confirm_reject";
inline constexpr const char *kConfirmGc = "confirm_gc";
inline constexpr const char *kAutoScan = "auto_scan";
// Hidden, not a setting: the picker's Recent list (IntakeCollectionSearch).
inline constexpr const char *kRecentCollections = "recent_collections";
// Hidden: the Execute sheet's last swap choice (IntakeExecuteFollowUp).
inline constexpr const char *kExecuteSwapAfter = "execute_swap_after";

// The key as stored: with the prefix.
std::string storedKey(const char *key);

// Every key, with surrounding whitespace trimmed from the strings
// (trimmedSetting), log_level clamped to 0-2 (`defaultLogLevel` when it is
// not there), watch_folders and share_links split into lines
// (parseWatchFolders, parseShareLinks) and the tint_* keys read into a
// palette (paletteFromSettings).
IntakeSettings load(SettingsStore &store, int defaultLogLevel, path::Style style = path::kNative);

// The tint_* keys alone (the preferences page).
IntakePalette loadPalette(SettingsStore &store);

} // namespace config

JL_COMPONENT_END
