//
//  ColumnProviders.h
//  foo_simplaylist_mac
//
//  The columns that other components provide (playlistColumnProvider), such as Play Count, First and Last Played, Date Added
//  and Rating from playback statistics. foobar2000's own Custom Playlist Columns are in a binary cfg_var blob, out of reach.
//

#pragma once

#include "simplaylist/ColumnStore.h"

JL_COMPONENT_BEGIN(simplaylist)
namespace columns {

// Without those with no name or pattern, and the first of each name.
Provided providedColumns(const Guard &guard);

struct ProvidedSort {
    std::optional<std::string> script;  // none if the provider gives none
    bool positionDependent = false;
};
// How a provider sorts the column with this id. Nothing if it isn't a provider's, isn't there now, or asking failed.
std::optional<ProvidedSort> providedSort(const std::string &id, const Guard &guard);

}  // namespace columns
JL_COMPONENT_END
