//
//  FinderOpenPolicy.h
//  foo_simplaylist_mac
//
//  Opening files from Finder makes the host replace the active playlist: a clear to zero items, then an add at base 0. This
//  recognises that (simplaylist/FinderOpenDetector.h) and does what the preference makes of it
//  (simplaylist/FinderOpenPlan.h). One for the host and not one per panel, so that one replacement runs one override,
//  however many panels exist, including none: a second run would see the first one's result, and unwind more undo history,
//  add another copy, or clear what was just restored.
//
//  Main thread.
//

#pragma once

#include "simplaylist/FinderOpenDetector.h"
#include "simplaylist/FinderOpenPlan.h"
#include "common/Executor.h"
#include "common/Settings.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

// What it saw and did, for the Mac's probe.
class FinderOpenTrace {
public:
    virtual ~FinderOpenTrace() = default;
    virtual void roleSkipped(int role, t_size playlist) = 0;
    virtual void cleared(bool armed, t_size playlist) = 0;
    virtual void added(bool detected, t_size start, t_size count) = 0;
    virtual void finished(const FinderOpenResult &result, int64_t behavior) = 0;
};

// Watches all playlists while it lives. An override still waiting when it goes doesn't run.
class FinderOpenPolicy : private playlist_callback_impl_base {
public:
    // roleOf gives a playlist's role with the play router, 0 for none (D217). It only reads. Asked only for a clear of the
    // active playlist with the preference set.
    FinderOpenPolicy(Executor &executor, SettingsStore &settings, std::function<int(t_size playlist)> roleOf,
                     FinderOpenTrace &trace);

private:
    void on_items_removing(t_size playlist, const bit_array &mask, t_size oldCount, t_size newCount) override;
    void on_items_removed(t_size playlist, const bit_array &mask, t_size oldCount, t_size newCount) override;
    void on_items_added(t_size playlist, t_size start, metadb_handle_list_cref tracks, const bit_array &selection) override;
    void run(const GUID &playlist, int64_t behavior, const metadb_handle_list &tracks);

    Executor &executor_;
    SettingsStore &settings_;
    const std::function<int(t_size)> roleOf_;
    FinderOpenTrace &trace_;
    FinderOpenDetector detector_;
    LifeToken life_;
};

JL_COMPONENT_END
