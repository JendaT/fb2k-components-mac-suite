//
//  IntakeSwapWork.h
//  foo_jl_intake
//
//  What Swap (fb2k/IntakeSwap.h, whose steps these are) works out for the
//  captured rows: on its lane the library copy of each and where it exists
//  (planSwapWork), on the main thread the path foobar2000 gets for it
//  (SwapConverter). The disk and foobar2000's path conversions are the
//  caller's.
//

#pragma once

#include <chrono>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

#include "common/Base.h"
#include "common/Path.h"
#include "intake/IntakeSwapPlanner.h"
#include "intake/IntakeView.h"

JL_COMPONENT_BEGIN(intake)

// What is at a path, links followed.
enum class FileProbe {
    Missing,
    Regular,      // a plain file
    Other,        // a folder or something else
    Unreachable,  // the share itself does not answer
};

struct SwapDisk {
    SidecarFileAccess &sidecars;
    std::function<FileProbe(const std::string &path)> probe;
};

// A library file that exists, and the mount point it is under.
struct MountedPath {
    std::string path;
    std::string mount;  // owningMountPoint
};

struct SwapWorkRow {
    std::string native;  // the row's own path
    std::string rootId;
    SwapSkip skip = SwapSkip::None;
    std::string libraryPath;              // the spelling found first
    std::vector<MountedPath> candidates;  // that spelling under each mount of the share where it exists, it first
    std::string linkPath;                 // B11: the link form to swap to, used as is (no conversion)
};

struct SwapWork {
    std::vector<SwapWorkRow> rows;
    std::shared_ptr<const IntakeView> view;
    PlaylistLinkForms linkForms;  // B11: the share links the playlist's items lie under (the view's table)
    std::unordered_map<std::string, IntakeRecord> records;  // the qualifying roots, by id
};

// Swap takes this root's rows: placed, and its files verified there.
bool swapQualifies(const IntakeRecord &record);

// Any thread: step 2 of fb2k/IntakeSwap.h, over every row of `work`.
void planSwapWork(SwapWork &work, const std::vector<MountEntry> &mounts, const SwapDisk &disk, path::Style style);

// The sidecar files of `records`, in order; after a share that stopped
// answering no further read is tried.
struct PlacedFilesReply {
    std::string id;
    bool ok = false;
    PlacedRootFiles files;
    std::string error;
};
std::vector<PlacedFilesReply> readPlacedFiles(const std::vector<IntakeRecord> &records, SidecarFileAccess &sidecars,
                                              path::Style style);

// foobar2000's path conversions, both of which may be slow.
struct SwapConversions {
    // The path foobar2000 uses for "file://<path>", "" when it failed.
    std::function<std::string(const std::string &path)> canonical;
    // Its native path again, "" when it has none.
    std::function<std::string(const std::string &canonical)> native;
    std::function<std::chrono::steady_clock::time_point()> now;
};

// Main thread: step 3's conversions for one swap. Each mount's volume form is
// worked out once (the canonical path of the first file seen under it, then
// the native path of that back); every conversion is timed, and none starts
// once the total has passed kBudget.
class SwapConverter {
public:
    static constexpr std::chrono::microseconds kBudget{200000};

    SwapConverter(std::vector<std::string> playlistForms, SwapConversions conversions, path::Style style)
        : playlistForms_(std::move(playlistForms)), conversions_(std::move(conversions)), style_(style) {}

    // The canonical path `row` is swapped to, or "" with `skip` set.
    std::string canonicalFor(const SwapWorkRow &row, SwapSkip &skip);

    bool spent() const { return used_ > kBudget; }

private:
    struct Form {
        std::string form;
        bool roundTrips = false;
    };
    std::string timed(const std::function<std::string(const std::string &)> &convert, const std::string &path);
    const Form &formOf(const MountedPath &m);

    std::vector<std::string> playlistForms_;
    SwapConversions conversions_;
    path::Style style_;
    std::unordered_map<std::string, Form> forms_;             // mount point -> its form
    std::unordered_map<std::string, std::string> canonical_;  // path -> canonical, from formOf
    std::chrono::microseconds used_{0};
};

JL_COMPONENT_END
