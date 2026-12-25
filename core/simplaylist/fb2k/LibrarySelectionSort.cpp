//
//  LibrarySelectionSort.cpp
//  foo_simplaylist_mac
//
//  ReFacets refills its hidden selection playlist in its own order (albums A-Z) on every click, so a sort made from the
//  Sort menu lasts only until the next selection. The SDK has no API that names the library viewer's playlist; the name
//  below is the one the Mac host uses.
//
//  The sort waits for the next turn of main (callbacks may only read playlist state), once for a clear-then-add refill. It
//  reorders items only, and on_items_reordered is not watched, so it cannot re-trigger itself.
//

#include "LibrarySelectionSort.h"

#include "simplaylist/SettingsReader.h"

JL_COMPONENT_BEGIN(simplaylist)

namespace {
constexpr char kLibrarySelectionPlaylistName[] = "Library Viewer Selection";
}

LibrarySelectionSort::LibrarySelectionSort(Executor &executor, SettingsStore &settings, RunAround around)
    : playlist_callback_impl_base(flag_on_items_added | flag_on_items_removed | flag_on_items_replaced), settings_(settings),
      around_(std::move(around)), hop_(executor, [this] { sort(); }) {}

void LibrarySelectionSort::sort() {
    around_([this] { sortNow(); });
}

void LibrarySelectionSort::sortNow() {
    if (!readSortLibrarySelection(settings_)) return;
    // Nothing above here on the stack catches.
    try {
        auto pm = playlist_manager::get();
        const t_size playlist = pm->find_playlist(kLibrarySelectionPlaylistName);
        if (playlist == SIZE_MAX || pm->playlist_get_item_count(playlist) < 2) return;
        const std::string pattern = readLibrarySelectionSortPattern(settings_);
        if (pattern.empty()) return;
        pm->playlist_sort_by_format(playlist, pattern.c_str(), false);
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Library selection sort failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Library selection sort failed";
    }
}

void LibrarySelectionSort::changed(t_size playlist) {
    pfc::string8 name;
    if (!playlist_manager::get()->playlist_get_name(playlist, name)) return;
    if (stricmp_utf8(name, kLibrarySelectionPlaylistName) == 0) hop_.ask();
}

void LibrarySelectionSort::on_items_added(t_size playlist, t_size, metadb_handle_list_cref, const bit_array &) {
    changed(playlist);
}

void LibrarySelectionSort::on_items_removed(t_size playlist, const bit_array &, t_size, t_size) {
    changed(playlist);
}

void LibrarySelectionSort::on_items_replaced(t_size playlist, const bit_array &,
                                             const pfc::list_base_const_t<t_on_items_replaced_entry> &) {
    changed(playlist);
}

JL_COMPONENT_END
