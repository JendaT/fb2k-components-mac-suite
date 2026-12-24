#pragma once
#import <Foundation/Foundation.h>
#include <atomic>
#include <chrono>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <set>
#include <sstream>
#include <string>
#include <vector>
#include <stdlib.h>
#include <unistd.h>
#include "common/tests/Check.h"
#include "../src/Core/CloudConfig.h"

// The caches and the resolver are singletons with private members. The tests make instances of their own and look inside.
#define private public
#include "../src/Core/MetadataCache.h"
#include "../src/Core/StreamCache.h"
#include "../src/Core/ThumbnailCache.h"
#include "../src/Services/StreamResolver.h"
#include "../src/Services/YtDlpWrapper.h"
#include "../src/Services/MixcloudAPI.h"
#undef private

// Set by a test: the setting that the component keeps in foobar2000's configStore.
inline std::string configuredYtDlpPath;

// One program includes this header in one file, so these needn't be inline.
namespace cloud_streamer {
bool CloudConfig::isDebugLoggingEnabled() { return false; }
std::string CloudConfig::getYtDlpPath() { return configuredYtDlpPath; }
void CloudConfig::setYtDlpPath(const std::string& path) { configuredYtDlpPath = path; }
}

// An empty home folder for this program alone, so that nothing touches the user's caches.
struct TemporaryHome {
    NSString* path;
    TemporaryHome() {
        std::string pattern = std::string(NSTemporaryDirectory().UTF8String) + "cloud-streamer-test.XXXXXX";
        path = @(mkdtemp(pattern.data()));
        setenv("CFFIXED_USER_HOME", path.UTF8String, 1);
        NSString* support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        if (![support.stringByStandardizingPath hasPrefix:path.stringByStandardizingPath]) {
            std::printf("the home folder can't be moved\n");
            std::_Exit(1);
        }
    }
    ~TemporaryHome() { [NSFileManager.defaultManager removeItemAtPath:path error:nil]; }
};
inline TemporaryHome temporaryHome;

inline bool spinUntil(const std::function<bool()>& done, double timeoutSeconds = 10) {
    NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:timeoutSeconds];
    while (!done()) {
        if (deadline.timeIntervalSinceNow <= 0) return false;
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.005, true);
    }
    return true;
}

template <class F> bool raises(F body) {
    @try { body(); } @catch (NSException*) { return true; }
    return false;
}
