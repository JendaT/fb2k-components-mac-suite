//
//  SharedDashCache.mm
//  foo_jl_tidal_mac
//

#import "SharedDashCache.h"
#import "../API/TidalHttpClient.h"
#import "../../../../shared/mac/Services.h"

namespace tidal {

DashServices dashServices() {
    NSURLSessionConfiguration *configuration = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    configuration.timeoutIntervalForRequest = std::chrono::duration<double>(kSegmentIdleTimeout).count();
    configuration.timeoutIntervalForResource = std::chrono::duration<double>(kSegmentTotalTimeout).count();
    configuration.HTTPMaximumConnectionsPerHost = kDashConnectionsPerHost;
    return {std::make_shared<SessionHttpClient>(configuration), jl::makeExecutor(), jl::makeClock()};
}

DashCache &sharedDashCache() {
    static DashCache *const cache = new DashCache(dashServices());
    return *cache;
}

} // namespace tidal
