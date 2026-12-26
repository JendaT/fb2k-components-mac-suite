#pragma once

#include "album_art/ArtworkSource.h"
#include "common/SourceTypes.h"

JL_COMPONENT_BEGIN(album_art)

// An album that the suite's Tidal component has found, copied. The fields are jl_entity_view's.
struct TidalRow { std::string id, title, subtitle, detail, artwork; };

// Nothing if it has no picture of TIDAL's. The detail is a text for people: a year or a count that can't be read there is unknown.
std::optional<RemoteArtwork> tidalRowArtwork(const TidalRow& row);

// How a search or a track list ended. No error: well.
std::optional<SourceError> tidalFailure(jl_source_status status, std::string_view message);

enum class TidalState { Ready, SignedOut, Offline, NotInstalled, DeveloperAccount };
// component: the state of the Tidal component, none if it isn't installed. developerKeys: whether TidalArt has its credentials.
TidalState tidalState(std::optional<jl_source_state> component, bool developerKeys);

JL_COMPONENT_END
