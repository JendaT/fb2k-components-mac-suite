//
//  BiographySources.mm
//  foo_jl_biography_mac
//

#import "BiographySources.h"
#import "BiographyAPIConstants.h"
#import "Bridge.h"
#import "SecretConfig.h"
#import "../Core/BiographyServices.h"
#include "Services.h"

JL_COMPONENT_BEGIN(biography)
std::shared_ptr<ArtistSources> makeArtistSources() {
    const Services& s = services();
    return std::make_shared<ArtistSources>(makeHttpClient({.userAgent = str(kBiographyUserAgent), .cookies = true, .diskCache = true}), *s.executor,
                                           s.clock, s.log,
                                           ServiceKeys{.lastFm = LASTFM_API_KEY, .fanartTv = FANARTTV_API_KEY, .audioDb = AUDIODB_API_KEY});
}

std::shared_ptr<ArtistSources> artistSources() {
    // Never destroyed: an answer may still come while the program ends.
    static auto& shared = *new std::shared_ptr<ArtistSources>(makeArtistSources());
    return shared;
}
JL_COMPONENT_END
