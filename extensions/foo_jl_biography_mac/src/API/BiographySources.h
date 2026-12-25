//
//  BiographySources.h
//  foo_jl_biography_mac
//
//  core's requests to the six services, with this component's keys and the Mac's network
//

#pragma once

#include "biography/ArtistSources.h"

JL_COMPONENT_BEGIN(biography)
std::shared_ptr<ArtistSources> makeArtistSources();
std::shared_ptr<ArtistSources> artistSources();                    // the one everybody shares: it knows how much a service still allows
JL_COMPONENT_END
