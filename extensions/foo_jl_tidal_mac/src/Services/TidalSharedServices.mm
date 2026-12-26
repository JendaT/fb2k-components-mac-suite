//
//  TidalSharedServices.mm
//  foo_jl_tidal_mac
//

#include "../fb2k_sdk.h"
#include "TidalSharedServices.h"
#import "../../../../shared/mac/Services.h"
#import "../API/TidalAPI.h"
#import "../Core/SharedStreamCache.h"
#import "../Core/TidalErrors.h"
#import "TidalAuthService.h"
#include "tidal/fb2k/TidalConfig.h"

namespace tidal {

const TidalServices &sharedServices() {
    static const auto *const services = new TidalServices(
        [JLTidalAPI shared].core, jl::makeExecutor(), jl::makeClock(),
        // Owns nothing: that cache is never destroyed either.
        std::shared_ptr<StreamCache>(std::shared_ptr<void>(), &sharedStreamCache()),
        StreamHost{.ensureValidToken =
                       [](std::function<void(const std::optional<Failure> &)> done) {
                           [[JLTidalAuthService shared] ensureValidTokenWithCompletion:^(NSError *error) {
                               done(JLTidalFailure(error));
                           }];
                       },
                   .preferredQuality = [] { return TidalConfig::getPreferredQuality(); },
                   .isDashEnabled = [] { return TidalConfig::isDASHEnabled(); }},
        [] { return static_cast<bool>([[JLTidalAuthService shared] hasSession]); });
    return *services;
}

} // namespace tidal
