//
//  LibrarySelectionSort.h
//  foo_simplaylist_mac
//
//  The library selection sort: with the option on, the library viewer's selection playlist is re-sorted by the user's
//  pattern each time its contents change. One for the host, however many panels exist, including none.
//
//  Main thread.
//

#pragma once

#include "simplaylist/MainHop.h"
#include "common/Settings.h"

#include <SDK/foobar2000.h>

JL_COMPONENT_BEGIN(simplaylist)

// Runs a check from inside something of the caller's: the Mac's probe keeps what these say apart from the panels' lines.
using RunAround = std::function<void(const std::function<void()> &run)>;

// Watches while it lives. A sort still waiting when it goes doesn't run.
class LibrarySelectionSort : private playlist_callback_impl_base {
public:
    LibrarySelectionSort(Executor &executor, SettingsStore &settings, RunAround around);

    // Now, if the option is on. Not from inside a playlist callback.
    void sort();

private:
    void on_items_added(t_size playlist, t_size start, metadb_handle_list_cref tracks, const bit_array &selection) override;
    void on_items_removed(t_size playlist, const bit_array &mask, t_size oldCount, t_size newCount) override;
    void on_items_replaced(t_size playlist, const bit_array &mask,
                           const pfc::list_base_const_t<t_on_items_replaced_entry> &tracks) override;
    void changed(t_size playlist);
    void sortNow();

    SettingsStore &settings_;
    const RunAround around_;
    MainHop hop_;
};

JL_COMPONENT_END
