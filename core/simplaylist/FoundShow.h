//
//  FoundShow.h
//  foo_simplaylist_mac
//
//  What a search's Show, play or queue is of, beside its tracks: what the play router's origin for them says.
//

#pragma once

#include "common/Base.h"

#include <string>

JL_COMPONENT_BEGIN(simplaylist)

// The jl_search element's Show (unified-search design 3.2, 5.5, U1-3; U3 adds the row verbs). It becomes the router's
// origin through searchOrigin (SearchOrigin.h): source the component's file name, kind "search", the query
// left out when the origin would pass 4 KiB.
struct FoundShow {
    std::string label;   // the text as typed, trimmed and collapsed; a container row's title for its Show (U3-1 P4)
    std::string query;   // the query the source ran
    std::string entity;  // the provider's GUID text
    // A container row's Show or queue (U3-1 P4): its kind's name ("album", "artist") and id, which the origin's entity
    // appends as "<guid>/<kind>/<id>"; empty for none.
    std::string containerKind;
    std::string containerId;
};

JL_COMPONENT_END
