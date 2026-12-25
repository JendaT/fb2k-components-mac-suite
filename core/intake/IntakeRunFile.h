//
//  IntakeRunFile.h
//  foo_jl_intake
//
//  What a run file says of a detached run or a tag write, and how the files
//  of a run are named. IntakeExecuteTracker.h describes the files, reads and
//  writes them.
//
//  Thread-safety: pure functions.
//

#pragma once

#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "common/Base.h"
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
    // TagApply only (see IntakeExecuteTracker.h).
    TagWriteForm tagForm = TagWriteForm::Write;
    std::string releaseDir;  // in the CLI's namespace
    std::string undoId;
    std::string label;
};

JL_COMPONENT_END
