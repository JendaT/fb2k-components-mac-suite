//
//  IntakeIncomeSwap.h
//  foo_jl_intake
//
//  The playlist rows that still play the income files of some albums: counted
//  before a delete, since deleting the files would leave them dead, and swapped
//  to the library copies, one playlist after the other ("Swap, then delete" and
//  what follows an execute run). The playlists themselves, and one swap, are
//  fb2k/IntakeSwap.
//
//  Main thread only. For good, as LaneRuns.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "common/Base.h"
#include "common/Codec.h"
#include "common/DateTime.h"
#include "intake/IntakeGcPlan.h"
#include "intake/IntakeLaneRuns.h"
#include "intake/IntakeSwapPlanner.h"
#include "intake/IntakeView.h"

JL_COMPONENT_BEGIN(intake)

using RootIds = std::unordered_set<std::string>;
RootIds rootIdSet(const std::vector<ActionRoot> &roots);

// A playlist to find again later: by its id where playlists have one, else by
// its place. As made, it finds nothing.
struct PlaylistRef {
    std::size_t index = SIZE_MAX;
    std::optional<Uuid> id;
};

// The entries of every playlist on an income path of some albums.
struct IncomeRowCensus {
    struct Row {
        std::string rootId;
        std::string native;       // its path
        std::size_t entries = 0;  // in every playlist
    };
    std::vector<Row> rows;               // each track once, the first playlist's before the others'
    std::vector<PlaylistRef> playlists;  // those with such entries, in the order gone through
    std::size_t searched = 0;            // playlists gone through
    std::size_t total = 0;               // entries, in every playlist
    std::size_t inFirst = 0;             // of them, in the first
    // Entries that may be on an income path: their volume is slow, or they are
    // under a share link that leads elsewhere.
    std::size_t unchecked = 0;
};

enum class SwapStart {
    NoRows,   // the playlist is gone, or has none of these rows
    Started,
    Refused,  // `why` says it
};

// All of it is required.
struct IncomeSwapHost {
    std::shared_ptr<Clock> clock;
    std::function<PlaylistRef()> activePlaylist;
    // Every playlist, `first` before the others.
    std::function<IncomeRowCensus(const RootIds &ids, const IntakeView &view, const PlaylistRef &first)> census;
    // Swaps the rows of `ids` in `playlist`; `done` when that has ended.
    std::function<SwapStart(const PlaylistRef &playlist, const RootIds &ids, const std::shared_ptr<const IntakeView> &view,
                            std::function<void()> done, std::string &why)> swap;
};

class IncomeSwap {
public:
    // `runs`: for good.
    IncomeSwap(LaneRuns &runs, IncomeSwapHost host);
    IncomeSwap(const IncomeSwap &) = delete;
    IncomeSwap &operator=(const IncomeSwap &) = delete;

    PlaylistRef activePlaylist() const { return host_.activePlaylist(); }

    IncomeRowCensus census(const IntakeView &view, const RootIds &ids, const PlaylistRef &first) const;
    // The numbers of `census`. `files`: of the albums whose sidecar was read;
    // what a swap can't move is told by them, and an album without them counts
    // as movable: the swap decides.
    GcIncomeRows count(const IncomeRowCensus &census, const IntakeView &view,
                       const std::unordered_map<std::string, PlacedRootFiles> &files = {}) const;

    // Swaps the rows of `ids` in one of `playlists` after the other, then calls
    // `done`. `refused`: a swap did not start; true goes on with the next
    // playlist, false ends it there, without `done`. Neither after stop().
    struct All {
        RootIds ids;
        std::vector<PlaylistRef> playlists;
        std::function<void()> done;
        std::function<bool(const std::string &why)> refused;
    };
    void swapAll(All all);

private:
    void swapFrom(const std::shared_ptr<const All> &all, std::size_t next);

    LaneRuns &runs_;
    IncomeSwapHost host_;
};

JL_COMPONENT_END
