//
//  BiographySources.mm
//  foo_jl_biography_mac
//

#import "BiographySources.h"
#import "BiographyAPIConstants.h"
#import "SecretConfig.h"
#include "Services.h"

JL_COMPONENT_BEGIN(biography)
namespace {
struct SystemLog final : Log {
    void line(std::string_view text) override { NSLog(@"%@", ns(text)); }
};
}

std::shared_ptr<ArtistSources> makeArtistSources() {
    const auto executor = makeExecutor();
    return std::make_shared<ArtistSources>(makeHttpClient({.userAgent = str(kBiographyUserAgent), .cookies = true, .diskCache = true}), *executor,
                                           makeClock(), std::make_shared<SystemLog>(),
                                           ServiceKeys{.lastFm = LASTFM_API_KEY, .fanartTv = FANARTTV_API_KEY, .audioDb = AUDIODB_API_KEY});
}

ArtistSources& artistSources() {
    // Never destroyed: an answer may still come while the program ends.
    static auto& shared = *new std::shared_ptr<ArtistSources>(makeArtistSources());
    return *shared;
}
JL_COMPONENT_END
