//
//  IntakeIncomeSwap.cpp
//  foo_jl_intake
//

#include "intake/IntakeIncomeSwap.h"

#include <chrono>
#include <utility>

#include "intake/IntakeLog.h"

JL_COMPONENT_BEGIN(intake)

RootIds rootIdSet(const std::vector<ActionRoot> &roots) {
    RootIds ids;
    for (const ActionRoot &r : roots) ids.insert(r.id);
    return ids;
}

IncomeSwap::IncomeSwap(LaneRuns &runs, IncomeSwapHost host) : runs_(runs), host_(std::move(host)) {}

IncomeRowCensus IncomeSwap::census(const IntakeView &view, const RootIds &ids, const PlaylistRef &first) const {
    const MonoTime started = host_.clock->awake();
    IncomeRowCensus c = host_.census(ids, view, first);
    // The main thread waits for it: its cost on a large profile is worth a line.
    const std::int64_t micros =
        std::chrono::duration_cast<std::chrono::microseconds>(host_.clock->awake() - started).count();
    const std::string rest = std::to_string(micros % 1000);
    logDebug("delete: income-row census over " + std::to_string(c.searched) + " playlist(s): " + std::to_string(c.total) +
             " income entries in " + std::to_string(c.playlists.size()) + ", " + std::to_string(c.unchecked) + " unchecked, " +
             std::to_string(micros / 1000) + "." + std::string(3 - rest.size(), '0') + rest + " ms");
    return c;
}

GcIncomeRows IncomeSwap::count(const IncomeRowCensus &census, const IntakeView &view,
                               const std::unordered_map<std::string, PlacedRootFiles> &files) const {
    GcIncomeRows out;
    out.rows = census.total;
    out.inFirst = census.inFirst;
    out.playlists = census.playlists.size();
    out.unchecked = census.unchecked;
    ViewScratch scratch;
    std::string key;
    for (const IncomeRowCensus::Row &row : census.rows) {
        const auto root = files.find(row.rootId);
        if (root == files.end()) continue;
        SwapSkip skip = SwapSkip::NotInSidecar;
        if (view.matchKey(row.native, scratch, key)) skip = planSwap(root->second, key, runs_.host().cli.style).skip;
        if (skip == SwapSkip::Shadow || skip == SwapSkip::NotInSidecar || skip == SwapSkip::NoTarget) {
            out.noLibraryCopy += row.entries;
        }
    }
    return out;
}

void IncomeSwap::swapAll(All all) {
    swapFrom(std::make_shared<const All>(std::move(all)), 0);
}

void IncomeSwap::swapFrom(const std::shared_ptr<const All> &all, std::size_t next) {
    if (runs_.stopped()) return;
    const std::shared_ptr<const IntakeView> view = runs_.host().view();
    while (view && next < all->playlists.size()) {
        const PlaylistRef &playlist = all->playlists[next++];
        std::string why;
        switch (host_.swap(playlist, all->ids, view, [this, all, next] { swapFrom(all, next); }, why)) {
            case SwapStart::Started: return;
            case SwapStart::NoRows: break;
            case SwapStart::Refused:
                if (!all->refused(why)) return;
        }
    }
    all->done();
}

JL_COMPONENT_END
