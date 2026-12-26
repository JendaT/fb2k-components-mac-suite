//
//  IntakeTagFlow.h
//  foo_jl_intake
//
//  The tag review flow in foobar2000 (tag plan Part 1 step 5): the three
//  menu items open a tag review window (IntakeTagSession), and this
//  file is its host, the part that needs the SDK or the action state
//  (TagFlowHost):
//   - one window at a time: another album asked for while the window is
//     busy (unapplied picks, a call running) gets the window's line "Another
//     album was asked for…" and the window comes to the front; else the
//     window closes and the new one opens; the same album brings it to the
//     front;
//   - Find intake record for this folder…: the folder goes to the CLI's
//     namespace (IntakeTagAddress releaseDirForCli: a share link, the
//     share's first mount, NFC), refused at or under an income folder;
//   - a write (Apply, Clear, Undo, Finish): the mutation lane
//     (LaneHolder::TagWrite, held to the exit), its run file
//     (IntakeTagWriteRun), the status bar entry with its 30 min deadline
//     (then the menus say "(tag write running 30+ min, pid N)" and one Info
//     line names the process), the 10 s Info line, the console line and the
//     root's tooltip at the end (exit 0 clears an earlier one), the status
//     reload, and the re-read of the written files in foobar2000 (below);
//   - the re-read (tag plan "Re-reading the written files", step 6): every
//     playlist entry through intakeNativePath (NativePathMenuBudget) and the
//     view's match key, matched against the applied files (or every file
//     of the release) under every mount of the share, both Unicode forms
//     and share links (IntakeTagReread); also the canonical form
//     (g_get_canonical_path) of each file on a volume form the playlists
//     already use, and its share-link forms foobar2000 has tags for;
//     metadb_io_v2::load_info_async with load_info_force,
//     background, delay UI, no error popups;
//   - the playing track: playback_control's now playing against the write
//     set; Stop and write stops playback;
//   - a write left by an earlier session: a live one is adopted (the lane
//     held, its status bar entry, watchExit), an ended one finished
//     (its output read as a detached run's); both end like an own write;
//   - status reloads: the window learns its root's status (header, Apply);
//   - quit: the window closes without asking, its read calls are killed, a
//     write keeps running (one Info line names the album and its run file
//     stays for the next session).
//
//  Main thread only.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

#include "common/Base.h"
#include "common/DateTime.h"
#include "intake/IntakeActionTable.h"
#include "intake/IntakeEnvelope.h"
#include "intake/IntakeExecuteTracker.h"
#include "intake/IntakeExitWatch.h"
#include "intake/IntakeTagSession.h"
#include "intake/IntakeView.h"

JL_COMPONENT_BEGIN(intake)

// The rest of the component and the system, as the flow uses them. Main
// thread, but `runFiles` and `sweepChoices`, which the flow's lane uses.
struct TagFlowHost {
    // The mutation lane (LaneHolder::TagWrite): why no mutating call can
    // start now, "" when one can; its token, 0 when it is busy; its release.
    std::function<std::string()> whyNotStartable;
    std::function<std::uint64_t()> acquireLane;
    std::function<void(std::uint64_t token)> releaseLane;
    // The tooltips on roots after a failed command.
    std::function<void(const std::string &id)> clearRootError;
    std::function<void(const std::string &id, const std::string &text, IntakeStatus baseline)> setRootTooltip;
    // A mutating call's configuration; false when there is none.
    std::function<bool(CliConfig &config)> config;
    std::function<std::vector<std::string>()> incomeFolders;
    std::function<void()> refresh;  // the status again, after a write
    std::string outputDirectory;  // of run files, their output and choices files
    // The runner of mutating calls, never cancelled.
    std::shared_ptr<ProcessService> writes;
    RunFileAccess *runFiles = nullptr;  // for good
    std::shared_ptr<const LocalCalendar> calendar;  // of the run files' names
    CliHost cli;
    WatchExit watchExit;
    // Deletes choices files a crash left in `directory`; how many.
    std::function<std::size_t(const std::string &directory)> sweepChoices;
    // A session's own runners, its choices files and its window; the flow
    // fills in the rest.
    std::function<TagSessionServices()> session;
};

// From the component's code for each system; the flow asks once, on the main
// thread.
TagFlowHost tagFlowHost();

// actionsDispatch: Review tags…, Edit library tags…, Find intake record
// for this folder…. Returns what happened, for the Debug line.
std::string tagFlowOpen(const ActionEntry &entry);

// onRunScan: a tagwrite- run left by an earlier session, still running
// (adopt) or ended (finish, with its output read).
void tagFlowAdopt(const LeftoverRun &run);
void tagFlowFinishLeftover(const LeftoverRun &run, const EnvelopeResult &envelope);

// A tag write past its 30 min deadline: its pid (liveContext's
// stuckTagWritePid), else 0.
int tagFlowStuckPid();

// Every published view (IntakeService): the open window's root status.
// By value: the main-thread task keeps its own reference to the view.
void tagFlowViewPublished(std::shared_ptr<const IntakeView> view);

// on_init: deletes choices files a crash left in the output directory.
void tagFlowInit(const std::string &outputDirectory);

// actionsShutdown.
void tagFlowShutdown();

JL_COMPONENT_END
