//
//  ActivePlaylistWatch.mm
//  foo_jl_shell
//

#include "../fb2k_sdk.h"
#import "ActivePlaylistWatch.h"

#import <Cocoa/Cocoa.h>

#import "../UI/JLShellHost.h"

#include "shell/ShellPages.h"
#include "shell/fb2k/ShellContext.h"

#include <optional>

static const NSTimeInterval kMouseUpPoll = 0.05;

namespace {

void activated(t_size before, t_size now);

class ActivePlaylistCallback : public playlist_callback_impl_base {
public:
    ActivePlaylistCallback() : playlist_callback_impl_base(flag_on_playlist_activate) {}
    void on_playlist_activate(t_size p_old, t_size p_new) override { activated(p_old, p_new); }
};

ActivePlaylistCallback* g_callback = nullptr;
// Not retained, not zeroing: each follower removes itself before it goes.
NSHashTable* g_followers = nil;
NSTimer* g_mouseUpTimer = nil;
bool g_pending = false;                           // a change waits for mouse-up
std::optional<jl::shell::GuidBytes> g_pendingFrom;  // the playlist active before it

jl::shell::GuidBytes guidBytes(const GUID& guid) {
    jl::shell::GuidBytes bytes{};
    bytes[0] = (uint8_t)(guid.Data1 >> 24);
    bytes[1] = (uint8_t)(guid.Data1 >> 16);
    bytes[2] = (uint8_t)(guid.Data1 >> 8);
    bytes[3] = (uint8_t)guid.Data1;
    bytes[4] = (uint8_t)(guid.Data2 >> 8);
    bytes[5] = (uint8_t)guid.Data2;
    bytes[6] = (uint8_t)(guid.Data3 >> 8);
    bytes[7] = (uint8_t)guid.Data3;
    for (size_t i = 0; i < 8; ++i) bytes[8 + i] = guid.Data4[i];
    return bytes;
}

/// The GUID of playlist `index`; none for pfc_infinite, an index past the
/// list or a host that can't answer.
std::optional<jl::shell::GuidBytes> guidAt(t_size index) {
    if (index == pfc_infinite) return std::nullopt;
    try {
        auto manager = playlist_manager_v5::get();
        if (index >= manager->get_playlist_count()) return std::nullopt;
        return guidBytes(manager->playlist_get_guid(index));
    } catch (...) {
    }
    return std::nullopt;
}

std::optional<jl::shell::GuidBytes> activeGuid() {
    try {
        return guidAt(playlist_manager::get()->get_active_playlist());
    } catch (...) {
    }
    return std::nullopt;
}

void stopMouseUpTimer() {
    [g_mouseUpTimer invalidate];
    g_mouseUpTimer = nil;
    g_pending = false;
    g_pendingFrom.reset();
}

/// Passes the change to `now` on to every follower, with Browsing and the
/// Browser playlist as they are now.
void passOn(const std::optional<jl::shell::GuidBytes>& now) {
    if (!g_followers.count) return;
    const bool on = jl::shell::browsingEnabled(jl::shell::config().loadSuiteInt(jl::shell::kBrowsingEnabledKey, 0));
    bool toBrowser = false;
    if (on) {
        const auto owner = jl::shell::parseGuidText(jl::shell::config().loadSuiteString(jl::shell::kBrowserOwnerKey));
        toBrowser = owner && now && *owner == *now;
    }
    for (id<JLShellActivePlaylistFollower> follower in g_followers.allObjects) {
        [follower activePlaylistChangedToBrowser:toBrowser browsingOn:on];
    }
}

void mouseUpCheck() {
    if (NSEvent.pressedMouseButtons != 0) return;
    const std::optional<jl::shell::GuidBytes> before = g_pendingFrom;
    stopMouseUpTimer();
    const std::optional<jl::shell::GuidBytes> now = activeGuid();
    if (!jl::shell::deferredChangeHolds(before, now)) {
        JLShellLog(@"active playlist: back to the one before at mouse-up; pages stay");
        return;
    }
    passOn(now);
}

void activated(t_size before, t_size now) {
    if (jl::shell::quitState().quitting() || !g_followers.count) return;
    if (NSEvent.pressedMouseButtons != 0) {
        // Held until every button is up; the first change keeps its "before".
        if (g_pending) return;
        g_pending = true;
        g_pendingFrom = guidAt(before);
        // Common modes: it fires during a drag's tracking loop too.
        g_mouseUpTimer = [NSTimer timerWithTimeInterval:kMouseUpPoll repeats:YES block:^(NSTimer* timer) {
            mouseUpCheck();
        }];
        g_mouseUpTimer.tolerance = kMouseUpPoll / 2;
        [NSRunLoop.mainRunLoop addTimer:g_mouseUpTimer forMode:NSRunLoopCommonModes];
        return;
    }
    passOn(guidAt(now));
}

void releaseCallback() {
    stopMouseUpTimer();
    if (!g_callback) return;
    delete g_callback;  // unregisters
    g_callback = nullptr;
    JLShellLog(@"active playlist: no longer followed");
}

/// At quit: every follower dropped and the callback released.
void stopFollowing() {
    @autoreleasepool {
        [g_followers removeAllObjects];
        releaseCallback();
    }
}

}  // namespace

void JLShellFollowActivePlaylist(id<JLShellActivePlaylistFollower> follower, BOOL follow) {
    if (!follower) return;
    if (follow) {
        if (jl::shell::quitState().quitting()) return;
        if (!g_followers) {
            g_followers = [NSHashTable hashTableWithOptions:NSPointerFunctionsOpaqueMemory |
                                                            NSPointerFunctionsObjectPointerPersonality];
        }
        if ([g_followers containsObject:follower]) return;
        [g_followers addObject:follower];
        static const auto quit = jl::shell::quitState().onQuit(jl::shell::QuitStage::Callbacks, stopFollowing);
        if (!g_callback) {
            try {
                g_callback = new ActivePlaylistCallback();
                JLShellLog(@"active playlist: followed for the Browser page");
            } catch (...) {
                g_callback = nullptr;
                JLShellLog(@"active playlist: could not register the playlist callback");
            }
        }
        return;
    }
    if (![g_followers containsObject:follower]) return;
    [g_followers removeObject:follower];
    if (!g_followers.count) releaseCallback();
}
