//
//  ShellTrialFiles.h
//  foo_simplaylist_mac
//
//  The shell trial's files (p9-design P9-9, P9-D17, corrections N7, N9 and N17), in a profile folder given to it:
//
//    <profile>/UI-Layout.txt                                    the host's layout file
//    <profile>/simplaylist_shell/UI-Layout.saved.txt            the layout as it was before the switch, byte for byte
//    <profile>/simplaylist_shell/state.txt                      the switch's record (ShellTrial.h)
//    <profile>/simplaylist_shell/UI-Layout.shell-edited.txt     the layout a restore found in place and kept: an edited
//                                                               shell layout, or a changed classic one (N17)
//    <profile>/simplaylist_shell/UI-Layout.saved.previous.txt   the older saved copy a switch from LayoutChanged kept
//                                                               (N17), one slot, replaced by the next such switch
//
//  The folder is outside simplaylist_layout/, so the layout cache's sweeps never touch it, and nothing makes it before
//  the first switch. Reading the mode only reads.
//
//  Every write is durable before the next step (N9): a temp file in the same folder, F_FULLFSYNC (fsync where the
//  volume doesn't support it), a rename, an fsync of the folder, then a read-back compare. So the saved copy is on
//  disk before UI-Layout.txt is replaced, and state.txt is removed last. A crash between any two steps leaves files
//  whose mode (ShellTrial.h) is safe to act on.
//
//  Main thread only, by the caller's choice: nothing here takes a lock. No SDK: the profile path is injected, so it
//  tests standalone. Tested by Tests/ShellTrialFilesTests.mm in a temporary folder.
//

#pragma once

#include "ShellTrial.h"

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

namespace simplaylist {

// A file read: Absent (no file), Present (its bytes), or Refused, with a reason a person can read, when the file is a
// symbolic link, not a regular file, larger than the limit, or can't be read.
struct ShellFileRead {
    ShellFileState state = ShellFileState::Absent;
    std::string bytes;
    std::string reason;
};

// Reads path as ShellFileRead says. label names the file in a reason ("UI-Layout.txt is a symbolic link").
ShellFileRead readShellTrialFile(const std::string &path, size_t maxBytes, const std::string &label);

// Lowercase hex SHA-256 of bytes.
std::string shellTrialSha256(const std::string &bytes);

// The outcome of one durable write. error is 0 or an errno (EIO for a read-back that differs). renamed says whether
// the file was replaced under its name before what failed, so a caller knows whether the old file is still there.
struct DurableWriteResult {
    int error = 0;
    bool renamed = false;
    std::string stage;  // what failed: "open", "write", "sync", "rename", "folder sync", "read back"
    bool ok() const { return error == 0; }
};

// N9's durable write of bytes to directory/name, through directory/.name.simplaylist-tmp. The directory must exist.
// trace, if given, gets one entry per step that touches the disk, in order: "write:<name>", "fullfsync:<name>" (or
// "fsync:<name>" where F_FULLFSYNC isn't supported), "rename:<name>", "folder-sync:<folder>", "read-back:<name>".
DurableWriteResult writeFileDurably(const std::string &directory, const std::string &name, const std::string &bytes,
                                    std::vector<std::string> *trace = nullptr);

// Removes directory/name (no file is fine) and syncs the folder. Returns 0 or an errno. Trace: "unlink:<name>",
// "folder-sync:<folder>".
int removeFileDurably(const std::string &directory, const std::string &name, std::vector<std::string> *trace = nullptr);

// The points between a switch's and a restore's steps, named as the sandbox's faults are (P9-9, N7).
enum class ShellTrialStep : uint8_t {
    AfterSaved,           // switch: the saved copy written, nothing else yet
    AfterState,           // switch: state.txt written, the layout not yet
    AfterLayout,          // switch: the line written to UI-Layout.txt
    BackAfterEditedCopy,  // restore: an edited shell layout kept (or nothing to keep), the layout not yet restored
    BackAfterRestore,     // restore: the layout restored, state.txt still there
};

inline const char *shellTrialStepName(ShellTrialStep step) {
    switch (step) {
        case ShellTrialStep::AfterSaved: return "after_saved";
        case ShellTrialStep::AfterState: return "after_state";
        case ShellTrialStep::AfterLayout: return "after_layout";
        case ShellTrialStep::BackAfterEditedCopy: return "back_after_edited_copy";
        case ShellTrialStep::BackAfterRestore: return "back_after_restore";
    }
    return "unknown";
}

class ShellTrialFiles {
public:
    static constexpr const char *kLayoutName = "UI-Layout.txt";
    static constexpr const char *kFolderName = "simplaylist_shell";
    static constexpr const char *kSavedName = "UI-Layout.saved.txt";
    static constexpr const char *kStateName = "state.txt";
    static constexpr const char *kEditedName = "UI-Layout.shell-edited.txt";
    static constexpr const char *kPreviousName = "UI-Layout.saved.previous.txt";
    static constexpr size_t kMaxStateBytes = 4096;

    // profileDirectory: the foobar2000 profile folder, as a plain path (no file://). An empty one, where the host's
    // profile isn't a local folder, makes the mode Error, so every switch and restore is refused.
    explicit ShellTrialFiles(std::string profileDirectory);

    std::string layoutPath() const;
    std::string folderPath() const;
    std::string savedPath() const;
    std::string statePath() const;
    std::string editedPath() const;
    std::string previousPath() const;

    // The current layout: refuses a symbolic link, a non-regular file or more than 64 KiB. A missing file is Absent,
    // a valid state (the host then uses its default layout).
    ShellFileRead readLayout() const;

    // Reads the layout, state.txt and the saved copy, and nothing else. Writes nothing and makes no folder.
    ShellTrialFacts facts() const;
    ShellTrialMode mode() const { return shellTrialMode(facts()); }

    struct Outcome {
        enum class Result : uint8_t {
            Done,           // every step ran and was read back
            Refused,        // the mode doesn't allow it; nothing was written
            BackupDamaged,  // restore only: the saved copy doesn't match its record; nothing was written
            Failed,         // a step failed; layoutChanged says whether UI-Layout.txt was touched
            Stopped,        // the step hook stopped it, as a crash at that point would (tests and faults)
            RecordNotRemoved,  // restore only: the layout restored and read back, but state.txt couldn't be removed
                               // (N17); the mode then reads OwnLayout, and reason says why
        };
        Result result = Result::Refused;
        ShellTrialMode modeBefore = ShellTrialMode::Error;
        bool layoutChanged = false;  // UI-Layout.txt was replaced or removed
        bool keptEdited = false;     // restore: the current layout was kept as UI-Layout.shell-edited.txt
        std::string reason;          // for Refused, BackupDamaged, Failed and RecordNotRemoved
        ShellTrialRecord record;     // switch: the record written; restore: the record restored from
    };

    // Saves the current layout, writes the record, then writes line as UI-Layout.txt (P9-9, steps 1-4). Only from
    // Ready, OwnLayout or LayoutChanged, and only a one-line ASCII layout that uses the shell. From LayoutChanged the
    // older saved copy is first written to UI-Layout.saved.previous.txt and the record left behind is removed, each
    // durably, so nothing is overwritten that isn't kept and a crash at any later step reads as from Ready (N17). If
    // the line can't be written, state.txt is removed again and nothing was changed. If the line was written but can't
    // be confirmed, state.txt stays, so the mode, and a restore, still work from the files. now is the record's
    // switched_at.
    Outcome switchToShell(const std::string &line, int64_t now);

    // Puts the saved layout back (P9-9 restore steps 1-4, N7, N17): only from InShell, InShellEdited or LayoutChanged,
    // and only when the saved copy matches its record. An edited shell layout or a changed classic one is kept first;
    // a missing UI-Layout.txt is nothing to keep. The saved bytes go back, or UI-Layout.txt is removed when there was
    // none; state.txt goes last, and the saved copy stays until the next switch replaces it. A state.txt still there
    // after its removal failed is RecordNotRemoved, not Done.
    Outcome restoreLayout();

    // Called after each step; returning false stops there, leaving the files as a crash at that point would. The
    // sandbox's fault runs and the tests use it. Unset, every step runs.
    void setStepHook(std::function<bool(ShellTrialStep)> hook) { stepHook_ = std::move(hook); }

    // Tests: every disk step of the writes, in order (writeFileDurably's and removeFileDurably's entries).
    void setTraceForTesting(std::vector<std::string> *trace) { trace_ = trace; }

private:
    struct Snapshot {
        ShellFileRead layout;
        ShellFileRead state;
        ShellFileRead saved;
        ShellTrialFacts facts;
    };
    Snapshot snapshot() const;
    bool continueAfter(ShellTrialStep step) const { return !stepHook_ || stepHook_(step); }
    // Makes the trial folder if it isn't there. Returns 0 or an errno; ENOTDIR when the name is taken by something
    // other than a folder (a symbolic link included).
    int ensureFolder() const;

    std::string profile_;
    std::function<bool(ShellTrialStep)> stepHook_;
    std::vector<std::string> *trace_ = nullptr;
};

}  // namespace simplaylist
