//
//  BiographyServices.mm
//  foo_jl_biography_mac
//

#import "BiographyServices.h"
#import "Bridge.h"
#import "GalleryArchive.h"
#import "../API/BiographySources.h"
#include "Services.h"

JL_COMPONENT_BEGIN(biography)
namespace {
struct SystemLog final : Log {
    void line(std::string_view text) override { NSLog(@"%@", ns(text)); }
};
}

const Services& services() {
    // Never destroyed, like the others below: an answer may still come while the program ends.
    static const auto& shared = *new Services{.clock = makeClock(), .executor = makeExecutor(), .files = makeFiles(), .log = std::make_shared<SystemLog>()};
    return shared;
}

std::string cacheFolder(std::string_view name) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return path::join(str([caches URLByAppendingPathComponent:@"foo_jl_biography"].path), name);
}

std::shared_ptr<BiographyStore> makeBiographyStore() {
    // Not the profile's folder but always this one, whatever the profile is.
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
    const std::string folder = str([support stringByAppendingPathComponent:@"foobar2000-v2/biography_cache"]);
    const Services& s = services();
    if (const auto made = s.files->makeFolder(folder, true); !made) s.log->line("[Biography] Failed to create cache directory: " + made.error().message);
    return std::make_shared<BiographyStore>(path::join(folder, "biography.db"), *s.executor, s.clock, s.log);
}

std::shared_ptr<BiographyLookup> biographyLookup() {
    const Services& s = services();
    static const auto& shared = *new std::shared_ptr<BiographyLookup>(std::make_shared<BiographyLookup>(artistSources(), makeBiographyStore(), s.executor, s.log));
    return shared;
}

std::shared_ptr<GalleryCache> galleryCache() {
    const Services& s = services();
    static const auto& shared = *new std::shared_ptr<GalleryCache>(
        std::make_shared<GalleryCache>(cacheFolder("gallery"), galleryArchive(), s.files, s.executor, s.clock, s.log));
    return shared;
}
JL_COMPONENT_END
