//
//  IntakeRunFile.h
//  foo_jl_intake
//
//  What a run file says of a detached run or a tag write, its text, and how
//  the files of a run are named. IntakeExecuteTracker.h says when they are
//  written, read and deleted.
//
//  A run's files share one stem, "execute-<token>" (token: 1 to 64 of
//  [A-Za-z0-9-]; newRunStem makes "execute-YYYYMMDD-HHMMSS-mmm" in local
//  time). The run file, <stem>.run, is one JSON object:
//       {"format":1, "command":"execute"|"resume", "pid":<int>,
//        "start_sec":<int>, "start_usec":<int>, "ids":["itk_..."],
//        "root_paths":["..."], "output":"<stem>.json",
//        "swap_after":true|false, "delete_after":true|false}
//     `root_paths` is optional (aligned with `ids`; used to place errors on
//     their roots when the run is finished by a later session).
//     `swap_after` and `delete_after` are optional too: the Execute sheet's
//     follow-ups (RunFollowUps, IntakeExecuteFollowUp), JSON booleans,
//     written together when the run starts. Both present as booleans: the
//     choice is recorded (delete_after counts only with swap_after true);
//     either missing or of another type: no follow-ups (a file of an older
//     build, a resume), and the file still parses. Unknown keys are
//     ignored. Everything else is required: format 1, a pid of 2
//     or more, start_sec 1 or more, start_usec 0 to 999999, at least one
//     sidecar id (repeats dropped), and an output name of this module's
//     form. Except: a provisional run file, written before the spawn, has
//     none of pid, start_sec and start_usec (all three absent; some but not
//     all is malformed).
//  Tag writes (tag plan "CLI calls", the run file bullet): a real
//  `tag-apply` runs under a second stem, "tagwrite-<token>", its run file
//       {"format":1, "command":"tag-apply", "form":"store"|"write"|"undo"|
//        "clear"|"recover", "ids":["itk_..."] or [], "release_dir":"...",
//        "undo_id":"u_...", "label":"Artist – Album", "pid", "start_sec",
//        "start_usec", "output":"tagwrite-<token>.json"}
//     `ids` holds at most one id; `release_dir`, an absolute path as the
//     path::Style writes them, is required when it holds
//     none (a release whose reply had id null, a window opened by Look up
//     by audio) and optional otherwise; `undo_id` only for the undo form;
//     `label` optional (the album's name for the lines of a later
//     session). The stem's prefix and the command go together: a tag-apply
//     run file under an execute- stem, or the reverse, does not parse.
//
//  Thread-safety: pure functions.
//

#pragma once

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "common/Base.h"
#include "common/DateTime.h"
#include "common/Path.h"
#include "intake/IntakeCliRequest.h"
#include "intake/IntakeProcessTypes.h"  // ProcessStartTime
#include "intake/IntakeTagWriteForm.h"

JL_COMPONENT_BEGIN(intake)

// --- names ---

inline constexpr const char *kRunFilePrefix = "execute-";
inline constexpr const char *kTagWriteRunPrefix = "tagwrite-";

enum class RunFileKind {
    Run,     // <stem>.run
    Output,  // <stem>.json
    Temp,    // <stem>.tmp (a run file being written)
};

// True when `name` is one of this module's files; sets `stem` and `kind`.
bool parseRunFileName(std::string_view name, std::string &stem, RunFileKind &kind);
bool isRunStem(std::string_view stem);          // execute-<token> or tagwrite-<token>
bool isTagWriteStem(std::string_view stem);     // tagwrite-<token>
std::string runFileName(const std::string &stem);     // <stem>.run
std::string runOutputName(const std::string &stem);   // <stem>.json
std::string runTempName(const std::string &stem);     // <stem>.tmp
// "execute-YYYYMMDD-HHMMSS-mmm" for `now`, in local time (`prefix`
// kTagWriteRunPrefix: "tagwrite-...").
std::string newRunStem(WallTime now, const LocalCalendar &calendar, const char *prefix = kRunFilePrefix);

// --- the run file ---

// The follow-ups chosen in the Execute sheet (IntakeExecuteFollowUp): kept
// in the run file from its start, applied when the run ends, whoever
// finishes it (this session, or a later one that adopts or finishes it).
struct RunFollowUps {
    bool recorded = false;     // the run file holds the choice; false: no follow-ups
    bool swap = false;         // swap the playlist rows of the roots now placed
    bool deleteLocal = false;  // then gc those whose census is clear (only with swap)
};

struct RunFile {
    CliCommand command = CliCommand::Execute;  // Execute, Resume, or TagApply (a tagwrite- stem)
    // Written before the spawn: no pid or start time (both left 0).
    bool provisional = false;
    std::int64_t pid = 0;
    ProcessStartTime start;
    std::vector<std::string> ids;
    std::vector<std::string> rootPaths;  // empty, or aligned with ids
    std::string output;                  // the stdout file's name, in the same directory
    RunFollowUps followUps;              // swap_after, delete_after
    // TagApply only (see the top of this file).
    TagWriteForm tagForm = TagWriteForm::Write;
    std::string releaseDir;  // in the CLI's namespace
    std::string undoId;
    std::string label;
};

// One JSON object (see the top of this file), with a trailing newline.
std::string formatRunFile(const RunFile &file);
// False, with `error`, when `text` is not a valid run file.
bool parseRunFile(std::string_view text, RunFile &out, std::string &error, path::Style style = path::kNative);

JL_COMPONENT_END
