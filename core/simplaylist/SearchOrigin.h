//
//  SearchOrigin.h
//  foo_simplaylist_mac
//
//  What a search leaves on a playlist in the suite's own formats: the play router's origin (common/PlayRouterCore.h)
//  and the kinds key's mark (common/PlaylistKinds.h).
//
//  Header-only. Tested by tests/SearchOriginTests.cpp.
//

#pragma once

#include "SearchSession.h"
#include "SourceRelations.h"
#include "common/PlayRouterCore.h"
#include "common/PlaylistKinds.h"

#include <string>
#include <string_view>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)
namespace SearchSession {

// The jl.playlist.kinds mark of a playlist saved from a list with this entity (S50, R12): TIDAL's radio alone has one. Empty
// for anything else: a kind says whose the list is by a word of the contract's, and a provider's display name isn't one.
inline std::string_view savedRadioKind(std::string_view entity) {
    if (!SourceRelations::isRadioEntity(entity)) return {};
    return SourceRelations::entityParts(entity).guid == kKnownSources[0] ? kinds::kKindRadioTidal : std::string_view();
}

// The origin a search Show writes (5.5): source the component's file name, kind "search", label the text as typed
// (trimmed and collapsed by the caller; the router cuts it), query the query run, entity the provider's GUID text, or
// "<guid>/<kind>/<id>" for a container Show (U3). The query is left out when the origin would pass
// router::kMaxOriginBytes with it.
inline router::Origin searchOrigin(std::string componentFile, std::string label, std::string query,
                                      std::string providerGuid, std::string_view containerKind = {},
                                      std::string_view containerId = {}) {
    router::Origin origin;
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
    if (!origin.query.empty() && !router::encodeOrigin(origin)) {
        router::Origin without = origin;
        without.query.clear();
        if (router::encodeOrigin(without)) origin = std::move(without);
    }
    return origin;
}

}  // namespace SearchSession
JL_COMPONENT_END
