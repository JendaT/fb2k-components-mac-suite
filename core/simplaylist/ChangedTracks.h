//
//  ChangedTracks.h
//  foo_simplaylist_mac
//
//  Keeps a list of changed tracks from growing with every pass over the same tracks. Local search notes each track whose tags
//  changed until its next search reads them again (fb2k/LocalCorpus.h's refold and refacet); a ReplayGain scan or a mass tag
//  edit run several times, with no search between, added the same tracks each time. noteChanged drops the duplicates once
//  the list passes a mark, then sets the mark at twice what is left: the list stays under twice its distinct tracks plus one
//  batch (or the floor), and the sort's cost is spread over the adds that doubled it. The order isn't kept; the readers go
//  track by track and don't need it.
//
//  No SDK: List is metadb_handle_list in the component (add_items, get_count, sort_by_pointer_remove_duplicates) and a
//  stand-in in tests/ChangedTracksTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cstddef>

JL_COMPONENT_BEGIN(simplaylist)

inline constexpr size_t kChangedDedupFloor = 4096;  // a list this short is never sorted

// mark: the list's own, kChangedDedupFloor at first and again whenever the list is emptied.
template <class List, class Items>
void noteChanged(List &list, size_t &mark, const Items &items) {
    list.add_items(items);
    if (list.get_count() <= mark) return;
    list.sort_by_pointer_remove_duplicates();
    mark = std::max(kChangedDedupFloor, static_cast<size_t>(list.get_count()) * 2);
}

JL_COMPONENT_END
