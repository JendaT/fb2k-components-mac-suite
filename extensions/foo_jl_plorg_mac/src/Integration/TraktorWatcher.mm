//
//  TraktorWatcher.mm
//  foo_plorg_mac
//
//  Whether Traktor is running. See TraktorWatcher.h.
//

#import "TraktorWatcher.h"

#include "../Core/TraktorProcess.h"

#import <Cocoa/Cocoa.h>

#include <cerrno>
#include <cstring>
#include <libproc.h>
#include <sys/proc.h>
#include <sys/sysctl.h>
#include <vector>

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

} // namespace

BOOL PlorgTraktorIsRunning(void) {
    @autoreleasepool {
        for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:kBundleID]) {
            if (!app.terminated) return YES;
        }
        return findTraktorProcess(nullptr);
    }
}

@implementation PlorgTraktorWatcher {
    BOOL _started;
    int64_t _openedAt;
    int _checksLeft;
    BOOL _checkScheduled;
}

- (void)start {
    if (_started) return;
    _started = YES;
    NSNotificationCenter *center = [NSWorkspace sharedWorkspace].notificationCenter;
    [center addObserver:self selector:@selector(applicationChanged:)
                   name:NSWorkspaceDidLaunchApplicationNotification object:nil];
    [center addObserver:self selector:@selector(applicationChanged:)
                   name:NSWorkspaceDidTerminateApplicationNotification object:nil];
    _running = [self findTraktor];
}

- (void)stop {
    if (!_started) return;
    _started = NO;
    [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:self];
    self.changed = nil;
}

// Also remembers since when.
- (BOOL)findTraktor {
    int64_t openedAt = 0;
    if (!findTraktorProcess(&openedAt)) {
        if (!PlorgTraktorIsRunning()) return NO;
        openedAt = 0;
    }
    _openedAt = openedAt;
    return YES;
}

- (void)applicationChanged:(NSNotification *)notification {
    NSRunningApplication *app = notification.userInfo[NSWorkspaceApplicationKey];
    if (![app.bundleIdentifier isEqualToString:kBundleID] && ![app.localizedName hasPrefix:@"Traktor"]) return;
    _checksLeft = 30;
    [self checkSoon];
}

// The news that it quit can come while its process is still leaving.
- (void)checkSoon {
    if (!_started) return;
    [self check];
    if (!_running || --_checksLeft <= 0 || _checkScheduled) return;
    _checkScheduled = YES;
    __weak PlorgTraktorWatcher *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        PlorgTraktorWatcher *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf->_checkScheduled = NO;
        [strongSelf checkSoon];
    });
}

- (void)check {
    if (!_started) return;
    BOOL now = [self findTraktor];
    if (now == _running) return;
    _running = now;
    if (self.changed) self.changed(now, _openedAt);
}

@end
