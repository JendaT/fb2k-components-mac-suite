//
//  IntakeSettingsParse.h
//  foo_jl_intake
//
//  The checks behind the preferences page (PLAN.md B5, 3.9), shared with
//  the code that uses the same settings, so each rule has one
//  implementation:
//
//   - Folder lists (watch_folders, share_links): one absolute path per
//     line. parseFolderLines reports every non-blank line with its line
//     number and what is wrong with it, for the page's inline flags;
//     parseWatchFolders (IntakeConfig, IntakeWatchSet) keeps the usable
//     folders, parseShareLinks (IntakeConfig, B11) the usable links.
//   - Executables and folders: the verdicts on the CLI path, the bun path
//     and the rules folder. IntakePathChecks reaches them on the disk.
//   - bun: the search directories and the candidates in them, in the order
//     IntakeCommandArgs probes them (PLAN.md 3.4).
//   - Confirmations (confirm_reject B6, confirm_gc B9): ints, 0 off,
//     anything else on, default on (confirmSetting).
//   - auto_scan (B12): an int read the same way, 0 off, anything else on,
//     default on (autoScanSetting).
//
//  Absolute is a leading '/'; with path::Style::Windows a drive or a share
//  ("D:\Music", "\nas\music"), written with either separator. "/" is the
//  root folder. A drive or a share has none: it is what a volume is on the
//  Mac, and a whole one may be a folder of the user's.
//
//  Thread-safety: pure functions; nothing here reads the filesystem.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "common/Base.h"
#include "common/Path.h"

JL_COMPONENT_BEGIN(intake)

// `text` without surrounding spaces, tabs, CR and LF.
std::string trimmedSetting(std::string_view text);

// `path` with "//" collapsed, "." segments dropped, ".." popping a segment
// (staying at "/"), and a trailing '/' removed (except for "/"). Bytes are
// otherwise kept (no NFC). Empty when `path` is empty or not absolute. No
// filesystem access. The watch set (IntakeWatchSet) cleans every candidate
// with it; the folder list checks below use the same rule. With
// path::Style::Windows as path::normalize writes it, but a share's root has
// no "\" at its end ("\\nas\music").
//
// The style is Posix unless the caller names another, because most callers
// know only paths from "/".
std::string lexicalAbsolutePath(std::string_view path, path::Style style = path::Style::Posix);

// `path` is "/". Never with path::Style::Windows (see the top of this file).
bool isRootFolder(std::string_view path, path::Style style = path::kNative);

// --- folder lists ---

enum class FolderLineProblem {
    None,
    NotAbsolute, // "~/x" included: ignored
    Root,        // lexically "/" ("/.", "//", "/a/..", ...): kept, but never watched (IntakeWatchSet)
    Duplicate,   // lexically the same folder as an earlier line ("/a", "/a/"): ignored
};

struct FolderLine {
    size_t line = 0;   // 1-based; "\r\n", "\n" and a lone "\r" each end one line
    std::string text;  // trimmed of spaces and tabs
    FolderLineProblem problem = FolderLineProblem::None;
};

// Every non-blank line of `text`, in order.
std::vector<FolderLine> parseFolderLines(std::string_view text, path::Style style = path::kNative);

// "not an absolute path", ... ; empty for None.
const char *folderLineProblemText(FolderLineProblem problem);

struct WatchFolderList {
    std::vector<std::string> folders;  // absolute, trimmed, in order, each once
    std::vector<std::string> ignored;  // non-empty lines that are not absolute paths
};

// The watch_folders setting, from parseFolderLines: lines with no problem or
// Root go to `folders` (watchCandidates leaves "/" out), NotAbsolute lines
// to `ignored`, duplicates are dropped.
WatchFolderList parseWatchFolders(std::string_view text, path::Style style = path::kNative);

struct ShareLinkList {
    std::vector<std::string> links;    // absolute, lexically clean, in order, each once
    std::vector<std::string> ignored;  // non-empty lines that are not absolute paths
};

// The share_links setting (B11), from parseFolderLines: lines with no
// problem go to `links` through lexicalAbsolutePath (no trailing '/', the
// spelling foobar2000's file://<link>/<rel> items use), NotAbsolute lines
// to `ignored`; Root lines (every path would lie under "/") and duplicates
// are dropped.
ShareLinkList parseShareLinks(std::string_view text, path::Style style = path::kNative);

// --- executables and folders ---

enum class PathCheck {
    Ok,
    Empty,
    NotAbsolute,
    Missing,       // does not exist, cannot be examined, or holds a NUL byte
    NotFile,       // exists but is not a regular file
    NotDirectory,  // exists but is not a directory
    NotExecutable, // a regular file without execute permission for this process
    NotReadable,   // a regular file this process cannot read
};

// "not found", "not executable", ... ; "ok" for Ok.
const char *pathCheckText(PathCheck check);

// A CLI path ending in ".ts" runs as `<bun> <path>` (PLAN.md 3.4).
bool isScriptCliPath(std::string_view path);
// --- bun ---

// `entry` ("NAME=value") sets the variable `name`. Windows matches names in
// any case ("Path").
bool isEnvironmentEntryOf(std::string_view entry, std::string_view name, path::Style style = path::kNative);

// The value of NAME in a "NAME=value" list (the first match, like getenv),
// or nullopt.
std::optional<std::string> environmentValue(const std::vector<std::string> &environment, std::string_view name,
                                            path::Style style = path::kNative);

// ~/.bun/bin (from HOME in `environment`, "NAME=value" each; skipped when
// HOME is unset or not absolute), /opt/homebrew/bin, /usr/local/bin. On
// Windows only the first, from USERPROFILE: bun's installer puts it there.
std::vector<std::string> defaultBunSearchDirs(const std::vector<std::string> &environment,
                                              path::Style style = path::kNative);

// "<dir>/bun" ("<dir>\bun.exe" on Windows) for every directory that is
// absolute and holds no NUL byte, trailing slashes dropped ("/bun" for "/"),
// each once, in order. No filesystem access.
std::vector<std::string> bunCandidates(const std::vector<std::string> &searchDirs, path::Style style = path::kNative);

// --- confirmations ---

// The default of confirm_reject and confirm_gc: on.
inline constexpr int64_t kConfirmSettingDefault = 1;

// A stored confirmation switch: 0 is off, any other value on (a missing key
// reads as kConfirmSettingDefault).
inline bool confirmSetting(int64_t stored) {
    return stored != 0;
}

// --- auto-scan (B12) ---

// The default of auto_scan ("Scan income folders automatically"): on.
inline constexpr int64_t kAutoScanSettingDefault = 1;

// The stored auto_scan switch: 0 is off, any other value on (a missing key
// reads as kAutoScanSettingDefault).
inline bool autoScanSetting(int64_t stored) {
    return stored != 0;
}

JL_COMPONENT_END
