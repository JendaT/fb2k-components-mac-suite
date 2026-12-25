//
//  IntakeSetupSpec.h
//  foo_jl_intake
//
//  The setup sheet's spec (doc 04 "Setup"; doc 03 v1.4 "Setup command
//  data"): what the user enters on the Income, Library and Journal pages,
//  its JSON for `intake init --spec`, the defaults, the checks the sheet
//  makes before the CLI's dry run, and the spec files.
//
//  Paths:
//   - Typed paths lose one trailing "/" (cleanTypedPath) and nothing else.
//     Paths go to the spec exactly as chosen or typed after that: never
//     NFC'd, never resolved. Only the comparisons below use NFC match keys
//     (IntakePath normalizePath).
//   - An empty hiresLibrary means "same as library" and is written as null.
//
//  Lexical checks (no disk): lexicalSetupProblems for the full sheet,
//  lexicalTreeProblems for maps-only mode. Each income row gets at most one
//  problem (its name first, then its path), so the sheet shows one line per
//  row. Everything the CLI checks with the disk (folders that are equal or
//  nested, a journal inside an income folder, real paths) is left to the
//  dry run, which shows the CLI's own messages.
//
//  Disk facts: diskFactFor makes at most one stat, and none for a path under
//  a /Volumes/<name> that is not a mount point in the given mount table (a
//  leftover folder where a share should be mounted, or nothing at all), so a
//  check never waits on a share that is not there. Call it on a utility
//  queue: a stat on a mounted share can stall.
//
//  Spec files: setupspec-<pid>-<serial>.json in the output directory
//  (doc 04 "Setup", "Spec file"), written new (O_EXCL, 0600; the folder
//  0700 when it has to be made). sweepSetupSpecFiles deletes only such
//  files whose pid is not alive (kill(pid, 0) gives ESRCH), so another
//  foobar2000 running at the same time keeps its files.
//
//  Thread-safety: reentrant; no shared state.
//

#pragma once

#include <sys/types.h>

#include <cstdint>
#include <string>
#include <vector>

#include "intake/IntakeCommandArgs.h"   // isSetupSpecFileName, pathAtOrUnder, isLexicallyCleanAbsolute
#include "intake/IntakeMountAliases.h"  // MountEntry
#include "IntakeNames.h"

namespace intake JL_HIDDEN {

struct SetupIncome {
    std::string name;
    std::string path;
    std::string sourceType = "web";
};

struct SetupSpec {
    std::vector<SetupIncome> income;
    std::string library;
    std::string hiresLibrary;  // empty: the same as library (null in the JSON)
    std::string journalPath;
};

// The type popup's words, in order; new rows get the first.
inline const std::vector<std::string> &setupSourceTypes() {
    static const std::vector<std::string> types = {"web", "soulseek", "manual"};
    return types;
}

// The spec with cleanTypedPath applied to every path (names untouched).
SetupSpec cleanedSetupSpec(const SetupSpec &spec);

// The spec file's JSON (doc 03 v1.4), keys in the contract's order, paths
// and names byte for byte (only JSON's own escapes), hires_library null
// when empty. Pass a cleaned spec.
std::string setupSpecJson(const SetupSpec &spec);

// --- defaults ---

// The last path component of `path` (after cleanTypedPath); "" for "/".
std::string defaultIncomeName(const std::string &path);

// <parent of library>/music.meta/intake-journal.ndjson; when that parent is
// "/" or /Volumes, <library>/music.meta/intake-journal.ndjson (a share's
// root is its own folder). "" when the library is not a clean absolute path
// (after cleanTypedPath) or is "/".
std::string defaultJournalPath(const std::string &library);

// <home>/.config/intake/rules; "" without a home.
std::string defaultRulesDir(const std::string &home);

// Drops one trailing "/" (not from "/" itself) and nothing else.
std::string cleanTypedPath(const std::string &text);

// The trees `bootstrap` builds from: the library, then the hi-res library
// when it is set and differs (both cleaned).
std::vector<std::string> setupTrees(const SetupSpec &spec);

// --- lexical checks ---

enum class SetupField {
    Income,        // the Income page; `row` names the table row (0-based), -1 for the page
    Library,
    HiresLibrary,
    Journal,
    Rules,
};

struct SetupProblem {
    SetupField field = SetupField::Income;
    int row = -1;
    std::string text;
};

// "Row 2: <text>" for an income row (row + 1), else the text.
std::string setupProblemLine(const SetupProblem &problem);

// The texts (doc 04 "Input checks").
inline constexpr const char *_Nonnull kSetupNoIncomeText = "Add at least one income folder.";
inline constexpr const char *_Nonnull kSetupNameEmptyText = "Give this folder a name.";
inline constexpr const char *_Nonnull kSetupNameLongText = "Names are at most 64 characters.";
inline constexpr const char *_Nonnull kSetupNameCharsText = "Names cannot contain \"/\" or control characters.";
inline constexpr const char *_Nonnull kSetupNameDashText = "Names cannot start with \"-\".";
inline constexpr const char *_Nonnull kSetupPathText = "Use a full path starting with \"/\", without \".\" or \"..\".";
inline constexpr const char *_Nonnull kSetupRulesInsideText =
    "The rules folder cannot be an income or library folder, or inside one.";
inline constexpr const char *_Nonnull kSetupTreeIncomeText = "A library folder cannot be an income folder or hold one.";

// Every lexical problem of the full sheet, in page order (Income, Library,
// Journal, Rules); `rulesDir` as typed. Names: empty, over 64 code points,
// "/" or a control character (C0, DEL, C1), a leading "-", a repeat after
// NFC ("Two folders are named "<name>"."). Paths: not clean absolute after
// cleanTypedPath (the library and the journal are required, the hi-res
// library optional). The rules folder: not clean absolute, "/", or at or
// under an income folder or a library folder (NFC match keys).
std::vector<SetupProblem> lexicalSetupProblems(const SetupSpec &spec, const std::string &rulesDir);

// Maps-only mode (doc 04 "Input checks"): `trees` = {library, hi-res
// library} as typed (the second may be empty: same as library). Each must be
// clean absolute; neither may be, or hold, one of `incomeFolders` (the
// loader's, from `intake income`); the saved `rulesDir` may not lie inside
// one ("The rules folder <rules_dir> is inside this library folder. Move the
// rules first.").
std::vector<SetupProblem> lexicalTreeProblems(const std::vector<std::string> &trees,
                                              const std::vector<std::string> &incomeFolders,
                                              const std::string &rulesDir);

// The problems of one field (and, for Income, every row).
std::vector<SetupProblem> problemsFor(const std::vector<SetupProblem> &problems, SetupField field);

// --- disk facts ---

enum class DiskKind {
    Missing,  // nothing there (ENOENT, ENOTDIR), or not stat'ed: see unmountedVolume
    Folder,
    Other,    // a file, or a stat that failed otherwise (EACCES, ...)
};

struct DiskFact {
    DiskKind kind = DiskKind::Missing;
    // The <name> of a /Volumes/<name> the path lies in that is not a mount
    // point in the table; then nothing was stat'ed. Empty otherwise.
    std::string unmountedVolume;
};

// The /Volumes/<name> that `path` (clean absolute) lies in or is, when
// that is no mount point in `mounts`: its name; else "". "/Volumes" is
// matched in any case, and /System/Volumes/Data/Volumes counts as
// /Volumes, as with the CLI.
std::string unmountedVolumeOf(const std::string &path, const std::vector<MountEntry> &mounts);

// One stat (following symlinks), unless the path lies in an unmounted
// volume.
DiskFact diskFactFor(const std::string &path, const std::vector<MountEntry> &mounts);

// The page's text for a fact (doc 04 "Disk check at Continue"), "" when the
// fact is fine for the field: "The volume <name> is not mounted.", "Not
// found, or not a folder." (Income, Library, HiresLibrary), "This is a
// folder; the journal is a file." (Journal).
std::string diskProblemText(SetupField field, const DiskFact &fact);

// --- the Maps page's listing ---

struct TopLevelListing {
    bool ok = false;
    std::string error;               // !ok: strerror of the opendir
    std::vector<std::string> names;  // folders, sorted
};

// One readdir of `root`: the folders in it, skipping names that start with
// "." and @eaDir, #recycle and #snapshot (as bootstrap does). d_type is
// trusted; only DT_UNKNOWN entries are lstat'ed. Symlinks are not folders.
// Call it on a utility queue.
TopLevelListing listTopLevelFolders(const std::string &root);

// --- spec files ---

// setupspec-<pid>-<serial>.json
std::string setupSpecFileName(pid_t pid, uint64_t serial);

// Creates `dir` (0700) when missing, then `dir`/`name` new (O_EXCL,
// O_NOFOLLOW, 0600) with `json`. False with `error` set when it cannot; a
// file it started is removed again.
bool writeSetupSpecFile(const std::string &dir, const std::string &name, const std::string &json,
                        std::string &error);

// Deletes `dir`/`name` when it is a setup spec file name (anything else is
// left). True when a file was removed.
bool removeSetupSpecFile(const std::string &dir, const std::string &name);

// Deletes the setup spec files in `dir` whose pid is not alive and not this
// process's (regular files only). Returns how many it deleted.
size_t sweepSetupSpecFiles(const std::string &dir);

// The pid in a setup spec file name, or 0 when `name` is not one or its pid
// does not fit a pid_t.
pid_t setupSpecFilePid(const std::string &name);

} // namespace intake
