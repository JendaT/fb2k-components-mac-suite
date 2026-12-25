//
//  SearchOrigin.h
//  foo_simplaylist_mac
//
//  What a search leaves on a playlist in the suite's own formats: the play router's origin (shared/JLPlayRouterCore.h)
//  and the kinds key's mark (shared/jl_playlist_kinds.h).
//
//  Header-only, no SDK and no Foundation. Tested by Tests/SearchOriginTests.cpp.
//

#pragma once

#include "../../../../shared/JLPlayRouterCore.h"
#include "../../../../shared/jl_playlist_kinds.h"
#include "simplaylist/SearchSession.h"
#include "simplaylist/SourceRelations.h"
#include "CoreNames.h"

#include <string>
#include <string_view>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)
namespace SearchSession {

// The jl.playlist.kinds mark of a playlist saved from a list with this entity (S50, R12): TIDAL's radio alone has one. Empty
// for anything else: a kind says whose the list is by a word of the contract's, and a provider's display name isn't one.
inline std::string_view savedRadioKind(std::string_view entity) {
    if (!SourceRelations::isRadioEntity(entity)) return {};
    return SourceRelations::entityParts(entity).guid == kKnownSources[0] ? jl_kinds::kKindRadioTidal : std::string_view();
}

// The origin a search Show writes (5.5): source the component's file name, kind "search", label the text as typed
// (trimmed and collapsed by the caller; the router cuts it), query the query run, entity the provider's GUID text, or
// "<guid>/<kind>/<id>" for a container Show (U3). The query is left out when the origin would pass
// jl_router::kMaxOriginBytes with it.
inline jl_router::Origin searchOrigin(std::string componentFile, std::string label, std::string query,
                                      std::string providerGuid, std::string_view containerKind = {},
                                      std::string_view containerId = {}) {
    jl_router::Origin origin;
    origin.source = std::move(componentFile);
    origin.kind = "search";
    origin.label = std::move(label);
    origin.query = std::move(query);
    origin.entity = std::move(providerGuid);
    if (!containerKind.empty()) {
        origin.entity += '/';
        origin.entity += containerKind;
        origin.entity += '/';
        origin.entity += containerId;
    }
    if (!origin.query.empty() && !jl_router::encodeOrigin(origin)) {
        jl_router::Origin without = origin;
        without.query.clear();
        if (jl_router::encodeOrigin(without)) origin = std::move(without);
    }
    return origin;
}

}  // namespace SearchSession
JL_COMPONENT_END
