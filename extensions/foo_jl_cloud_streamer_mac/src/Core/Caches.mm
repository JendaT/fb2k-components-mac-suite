#include "Caches.h"
#import <Foundation/Foundation.h>
#include "Bridge.h"
#include "CloudConfig.h"
#include "Services.h"

namespace cloud_streamer JL_HIDDEN {

namespace {

struct DebugLog final : jl::Log {
    void line(std::string_view text) override { logDebug(std::string(text)); }
};

std::string folderIn(NSSearchPathDirectory directory, NSString* name) {
    NSString* base = NSSearchPathForDirectoriesInDomains(directory, NSUserDomainMask, YES).firstObject;
    return jl::str([base stringByAppendingPathComponent:name]);
}

} // anonymous namespace

StreamCache& streamCache() {
    static auto* const cache = new StreamCache(jl::makeClock(), std::make_shared<DebugLog>());
    return *cache;
}

MetadataCache& metadataCache() {
    static auto* const cache = new MetadataCache(jl::makeFiles(), jl::makeExecutor(), jl::makeClock(), std::make_shared<DebugLog>(),
                                                 folderIn(NSApplicationSupportDirectory, @"foobar2000-v2/CloudStreamer"));
    return *cache;
}

ThumbnailCache& thumbnailCache() {
    static auto* const cache = new std::shared_ptr<ThumbnailCache>(std::make_shared<ThumbnailCache>(
        jl::makeFiles(), jl::makeHttpClient(ThumbnailCache::httpOptions()), jl::makeExecutor(), jl::makeClock(), std::make_shared<DebugLog>(),
        folderIn(NSCachesDirectory, @"com.foobar2000.CloudStreamer/thumbnails")));
    return **cache;
}

} // namespace cloud_streamer
