#include "CloudParts.h"
#import <Foundation/Foundation.h>
#include <cstdlib>
#include "Bridge.h"
#include "Services.h"

JL_COMPONENT_BEGIN(cloud_streamer)

static std::string folderIn(NSSearchPathDirectory directory, NSString* name) {
    NSString* base = NSSearchPathForDirectoriesInDomains(directory, NSUserDomainMask, YES).firstObject;
    return str([base stringByAppendingPathComponent:name]);
}

CloudPlatform macPlatform(std::shared_ptr<SettingsStore> settings, std::shared_ptr<Log> console) {
    const std::shared_ptr<Executor> executor = makeExecutor();
    return {
        .clock = makeClock(),
        .executor = executor,
        .files = makeFiles(),
        .processes = decomposing(makeProcesses()),
        .reachability = makeReachability(executor),
        .settings = std::move(settings),
        .console = std::move(console),
        .makeHttp = makeHttpClient,
        .ytDlp = macYtDlpPlaces([] {
            const char* path = getenv("PATH");
            return std::string(path ? path : "");
        }),
        .metadataFolder = folderIn(NSApplicationSupportDirectory, @"foobar2000-v2/CloudStreamer"),
        .thumbnailFolder = folderIn(NSCachesDirectory, @"com.foobar2000.CloudStreamer/thumbnails"),
    };
}

JL_COMPONENT_END
