//
//  jl_link_paths.h
//  JL components, shared
//
//  The foobar2000 half of "Store share tracks through the link" (see jl_link_paths_core.h, which this includes): the
//  settings in configStore, and Resolver, which finds the native root of a mac-volume:// id so such a location can be
//  translated too. Includes the SDK (every JL component has the SDK root on its header search path).
//
//  Settings: read with sharedEnabled, sharedFolder, ownEnabled, ownSync and isEnabled; write only with setEnabled,
//  setSync and setFolder, which post JLLinkPathsChangedNotification on main. A component observes it (and removes the
//  observer when it goes) to refresh its preferences page, and calls Resolver::reset.
//  - setEnabled(prefix, on): the component's own value; with its sync on, the shared value too, so every other
//    component with sync on follows.
//  - setSync(prefix, on): off copies the shared value into the own one (nothing changes for the user at that moment);
//    on adopts the shared value from then on.
//  - setFolder(text): normalized (normalizeFolderSetting with the home folder), shared by all components.
//
//  Adding files (per batch): Link link = activeLink(prefix); if link.usable(), each location goes through
//  resolver.translate(location, link). A POSIX path, a file:// path and a mac-volume:// path of a known volume come
//  back as the POSIX path through the link when they lie in the share; anything else comes back unchanged.
//
//  Resolver: owned by the component (its state lives in the instance, none in this header). It resolves each
//  mac-volume id with filesystem::g_get_native_path("mac-volume://<id>/") on its own serial background queue: resolved
//  when that returns true with an absolute path that has no "://"; otherwise the id is unresolved. translate never
//  waits: an id not resolved yet is left as it is and requested, so the next add finds it. Results and failures last
//  until reset, which the component calls on every mount change and when the link folder changes; reset requests
//  every id seen so far again (the warm-up). request warms ids the component already knows, at start for example.
//
//  Header hygiene (D218): as jl_link_paths_core.h; kLinkPathsVersion there covers this header too.
//
//  Threads: the settings functions on main (reads work anywhere). Resolver's functions on any thread.
//

#pragma once

#if !defined(__OBJC__) || !defined(__cplusplus)
#error "jl_link_paths.h is Objective-C++"
#endif

#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <foobar2000/SDK/foobar2000.h>

#include <cstdint>
#include <map>
#include <memory>
#include <mutex>
#include <set>
#include <string>
#include <vector>

#include "jl_link_paths_core.h"

#pragma GCC visibility push(hidden)

namespace jl_link_paths {
inline namespace v1 {

// ---------------------------------------------------------------------------------------------------------------------
// Settings

namespace detail {

inline std::string prefixOf(const char *prefix) {
    return prefix ? std::string(prefix) : std::string();
}

inline int64_t configInt(const char *key, int64_t fallback) {
    try {
        return fb2k::configStore::get()->getConfigInt(key, fallback);
    } catch (...) {
        return fallback;
    }
}

inline std::string configString(const char *key) {
    try {
        fb2k::stringRef value = fb2k::configStore::get()->getConfigString(key, "");
        return value.is_valid() ? std::string(value->c_str()) : std::string();
    } catch (...) {
        return std::string();
    }
}

inline void postChanged() {
    void (^post)(void) = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kChangedNotification object:nil];
    };
    if ([NSThread isMainThread]) {
        post();
    } else {
        dispatch_async(dispatch_get_main_queue(), post);
    }
}

}  // namespace detail

inline bool sharedEnabled() {
    return detail::configInt(kSharedEnabledKey, kDefaultEnabled ? 1 : 0) != 0;
}

// The link folder, normalized; "" when not set.
inline std::string sharedFolder() {
    return detail::configString(kSharedFolderKey);
}

inline bool ownEnabled(const char *prefix) {
    return detail::configInt(ownEnabledKey(detail::prefixOf(prefix)).c_str(), kDefaultEnabled ? 1 : 0) != 0;
}

inline bool ownSync(const char *prefix) {
    return detail::configInt(ownSyncKey(detail::prefixOf(prefix)).c_str(), kDefaultSync ? 1 : 0) != 0;
}

// The option as this component acts on it.
inline bool isEnabled(const char *prefix) {
    return effectiveEnabled(ownSync(prefix), sharedEnabled(), ownEnabled(prefix));
}

inline void setEnabled(const char *prefix, bool on) {
    const std::string own = ownEnabledKey(detail::prefixOf(prefix));
    const std::string sync = ownSyncKey(detail::prefixOf(prefix));
    try {
        auto store = fb2k::configStore::get();
        fb2k::objRef scope = store->acquireTransactionScope();
        store->setConfigInt(own.c_str(), on ? 1 : 0);
        if (store->getConfigInt(sync.c_str(), kDefaultSync ? 1 : 0) != 0) {
            store->setConfigInt(kSharedEnabledKey, on ? 1 : 0);
        }
    } catch (...) {
    }
    detail::postChanged();
}

inline void setSync(const char *prefix, bool on) {
    const std::string own = ownEnabledKey(detail::prefixOf(prefix));
    const std::string sync = ownSyncKey(detail::prefixOf(prefix));
    try {
        auto store = fb2k::configStore::get();
        fb2k::objRef scope = store->acquireTransactionScope();
        if (!on) {
            const bool shared = store->getConfigInt(kSharedEnabledKey, kDefaultEnabled ? 1 : 0) != 0;
            store->setConfigInt(own.c_str(), shared ? 1 : 0);
        }
        store->setConfigInt(sync.c_str(), on ? 1 : 0);
    } catch (...) {
    }
    detail::postChanged();
}

// Stores the link folder as typed, normalized; returns what was stored ("" for not set).
inline std::string setFolder(const std::string &text) {
    NSString *home = NSHomeDirectory();
    const std::string normalized = normalizeFolderSetting(text, home.UTF8String ? home.UTF8String : "");
    try {
        fb2k::configStore::get()->setConfigString(kSharedFolderKey, normalized.c_str());
    } catch (...) {
    }
    detail::postChanged();
    return normalized;
}

// The link for one batch of adds: usable only when the option is on for this component and the link folder points
// somewhere.
inline Link activeLink(const char *prefix) {
    if (!isEnabled(prefix)) return Link();
    return currentLink(sharedFolder());
}

// ---------------------------------------------------------------------------------------------------------------------
// Resolver

class Resolver {
public:
    Resolver()
        : state_(std::make_shared<State>()),
          queue_(dispatch_queue_create("jl_link_paths.resolver", DISPATCH_QUEUE_SERIAL)) {}

    // Requests still queued are dropped; one already in g_get_native_path finishes and its result is dropped.
    ~Resolver() {
        std::lock_guard<std::mutex> lock(state_->mutex);
        state_->closed = true;
    }

    Resolver(const Resolver &) = delete;
    Resolver &operator=(const Resolver &) = delete;

    // location through the link (see the file's header), or location unchanged. Never waits.
    std::string translate(const std::string &location, const Link &link) {
        if (!link.usable()) return location;
        std::string id, rest;
        if (!splitMacVolume(location, id, rest)) return translateLocation(location, "", link.folder, link.roots);
        std::string root;
        bool unknown = false;
        {
            std::lock_guard<std::mutex> lock(state_->mutex);
            if (state_->closed) return location;
            auto found = state_->roots.find(id);
            if (found != state_->roots.end()) {
                root = found->second;
            } else {
                unknown = !state_->failed.count(id) && !state_->pending.count(id);
            }
        }
        if (unknown) request(id);
        if (root.empty()) return location;
        return translateNativeRoot(location, root, link.folder, link.roots);
    }

    // Resolves a mac-volume id (the part between "mac-volume://" and the next "/") in the background, unless it is
    // resolved, failed or queued already.
    void request(const std::string &id) {
        if (id.empty() || id.find('/') != std::string::npos) return;
        uint64_t generation = 0;
        {
            std::lock_guard<std::mutex> lock(state_->mutex);
            if (state_->closed || state_->roots.count(id) || state_->failed.count(id) || state_->pending.count(id)) {
                return;
            }
            state_->pending.insert(id);
            generation = state_->generation;
        }
        std::shared_ptr<State> state = state_;
        const std::string volumeId = id;
        dispatch_async(queue_, ^{
            {
                std::lock_guard<std::mutex> lock(state->mutex);
                if (state->closed || state->generation != generation) return;
            }
            const std::string volumeRoot = "mac-volume://" + volumeId + "/";
            pfc::string8 native;
            bool ok = false;
            try {
                ok = foobar2000_io::filesystem::g_get_native_path(volumeRoot.c_str(), native);
            } catch (...) {
                ok = false;
            }
            const std::string path = native.c_str();
            const bool resolved = ok && !path.empty() && path[0] == '/' && path.find("://") == std::string::npos;
            std::lock_guard<std::mutex> lock(state->mutex);
            if (state->closed || state->generation != generation) return;
            state->pending.erase(volumeId);
            if (resolved) {
                state->roots[volumeId] = path;
            } else {
                state->failed.insert(volumeId);
            }
        });
    }

    // Forgets every result and failure, drops answers still on their way, and requests every id seen so far again.
    // Call on every mount change and when the link folder changes.
    void reset() {
        std::vector<std::string> known;
        {
            std::lock_guard<std::mutex> lock(state_->mutex);
            for (const auto &entry : state_->roots) known.push_back(entry.first);
            known.insert(known.end(), state_->failed.begin(), state_->failed.end());
            known.insert(known.end(), state_->pending.begin(), state_->pending.end());
            state_->roots.clear();
            state_->failed.clear();
            state_->pending.clear();
            state_->generation++;
        }
        for (const std::string &id : known) request(id);
    }

private:
    // Shared with the queued blocks, so a Resolver can go while one is queued.
    struct State {
        std::mutex mutex;
        bool closed = false;
        uint64_t generation = 0;                   // bumped by reset; older answers are dropped
        std::map<std::string, std::string> roots;  // id -> native root, as g_get_native_path gave it
        std::set<std::string> failed;              // ids that didn't resolve since the last reset
        std::set<std::string> pending;             // ids queued
    };

    std::shared_ptr<State> state_;
    dispatch_queue_t queue_;
};

}  // namespace v1
}  // namespace jl_link_paths

#pragma GCC visibility pop
