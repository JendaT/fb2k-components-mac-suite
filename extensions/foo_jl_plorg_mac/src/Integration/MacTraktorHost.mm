//
//  MacTraktorHost.mm
//  foo_plorg_mac
//

#import "MacTraktorHost.h"

#import "../Core/MirrorStatusService.h"
#include "../Core/TraktorProcess.h"
#include "../Core/XMLCheck.h"
#include "Bridge.h"

#import <Cocoa/Cocoa.h>

#include <cerrno>
#include <cstring>
#include <libproc.h>
#include <sys/proc.h>
#include <sys/sysctl.h>
#include <thread>
#include <utility>
#include <vector>

using namespace jl::plorg;

namespace {

NSString *const kBundleID = @"com.native-instruments.Traktor";

// Its processes, whether or not they are known as an application (yet, or
// still). openedAt: when the oldest one started. Also true, with openedAt left
// alone, when the processes can't be listed: then nothing may be written.
bool findTraktorProcess(int64_t *openedAt) {
    int name[] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
    std::vector<struct kinfo_proc> list;
    for (int attempt = 0; attempt < 4; attempt++) {
        size_t size = 0;
        if (sysctl(name, 3, nullptr, &size, nullptr, 0) != 0) return true;
        list.resize(size / sizeof(struct kinfo_proc) + 32);
        size = list.size() * sizeof(struct kinfo_proc);
        if (sysctl(name, 3, list.data(), &size, nullptr, 0) == 0) {
            list.resize(size / sizeof(struct kinfo_proc));
            break;
        }
        list.clear();
        if (errno != ENOMEM) return true;
    }

    if (list.empty()) return true;
    bool found = false;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    for (const struct kinfo_proc &p : list) {
        if (strncmp(p.kp_proc.p_comm, "Traktor", 7) != 0 || p.kp_proc.p_stat == SZOMB) continue;
        // Leaving processes have no path any more, but may still hold files.
        if (proc_pidpath(p.kp_proc.p_pid, path, sizeof(path)) > 0 && !plorg_link::isTraktorExecutable(path)) continue;
        int64_t started = (int64_t)p.kp_proc.p_starttime.tv_sec;
        if (openedAt && (!found || started < *openedAt)) *openedAt = started;
        found = true;
    }
    return found;
}

class MacTraktorHost final : public TraktorHost {
public:
    ~MacTraktorHost() override { stopWatching(); }

    void startWatching(std::function<void()> traktorChanged, std::function<void()> diskConnected) override {
        stopWatching();
        const auto application = ^(NSNotification *notification) {
            NSRunningApplication *app = notification.userInfo[NSWorkspaceApplicationKey];
            if ([app.bundleIdentifier isEqualToString:kBundleID] || [app.localizedName hasPrefix:@"Traktor"]) traktorChanged();
        };
        observe(NSWorkspaceDidLaunchApplicationNotification, application);
        observe(NSWorkspaceDidTerminateApplicationNotification, application);
        observe(NSWorkspaceDidMountNotification, ^(NSNotification *) { diskConnected(); });
    }
    void stopWatching() override {
        for (id observer in observers_) [center() removeObserver:observer];
        [observers_ removeAllObjects];
    }

    std::string number(size_t n) override {
        return jl::str([NSNumberFormatter localizedStringFromNumber:@(n) numberStyle:NSNumberFormatterDecimalStyle]);
    }

    std::optional<int64_t> traktorOpenedAt() override {
        int64_t openedAt = 0;
        if (findTraktorProcess(&openedAt)) return openedAt;
        @autoreleasepool {
            for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:kBundleID]) {
                if (!app.terminated) return 0;
            }
        }
        return std::nullopt;
    }

    std::string bootVolume() override {
        @autoreleasepool {
            NSString *name = nil;
            [[NSURL fileURLWithPath:@"/"] getResourceValue:&name forKey:NSURLVolumeNameKey error:nil];
            return jl::str(name);
        }
    }
    std::vector<MirrorVolume> volumes() override {
        @autoreleasepool {
            return localVolumes();
        }
    }
    std::string linkTarget(const std::string &folder) override { return linkTargetOfFolder(folder); }
    bool acceptsXml(std::string_view xml) override { return plorg_link::acceptedByXMLParser(xml); }
    void pause(jl::Millis time) override { std::this_thread::sleep_for(time); }

private:
    static NSNotificationCenter *center() { return [NSWorkspace sharedWorkspace].notificationCenter; }
    void observe(NSNotificationName name, void (^told)(NSNotification *)) {
        [observers_ addObject:[center() addObserverForName:name object:nil queue:nil usingBlock:told]];
    }
    NSMutableArray *const observers_ = [NSMutableArray array];
};

} // namespace

std::shared_ptr<TraktorHost> makeTraktorHost() {
    return std::make_shared<MacTraktorHost>();
}
