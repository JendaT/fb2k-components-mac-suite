//
//  ActivePlaylistWatch.cpp
//  foo_jl_shell
//

#include "shell/ActivePlaylistWatch.h"

#include <algorithm>

JL_COMPONENT_BEGIN(shell)

namespace {
constexpr Millis kMouseUpPoll{50}, kMouseUpTolerance{25};
}

ActivePlaylistWatch::ActivePlaylistWatch(ActivePlaylistSource& source, ShellConfig& config, QuitState& quit, Log& log,
                                         Executor& executor, std::function<bool()> mouseButtonDown)
    : source_(source), config_(config), quit_(quit), log_(log), executor_(executor),
      mouseButtonDown_(std::move(mouseButtonDown)) {}

bool ActivePlaylistWatch::has(const ActivePlaylistFollower* follower) const {
    return std::find(followers_.begin(), followers_.end(), follower) != followers_.end();
}

void ActivePlaylistWatch::follow(ActivePlaylistFollower& follower, bool follow) {
    if (!follow) {
        if (!has(&follower)) return;
        std::erase(followers_, &follower);
        if (followers_.empty()) stop();
        return;
    }
    if (quit_.quitting() || has(&follower)) return;
    followers_.push_back(&follower);
    if (!quitWatched_) {
        quitWatched_ = true;
        quitToken_ = quit_.onQuit(QuitStage::Callbacks, life_.guard([this] {
            followers_.clear();
            stop();
        }));
    }
    if (watch_) return;
    try {
        watch_ = source_.watch(life_.guard([this](std::size_t before, std::size_t now) { changed(before, now); }));
        log_.line("active playlist: followed for the Browser page");
    } catch (...) {
        log_.line("active playlist: could not register the playlist callback");
    }
}

void ActivePlaylistWatch::changed(std::size_t before, std::size_t now) {
    if (quit_.quitting() || followers_.empty()) return;
    if (!mouseButtonDown_()) {
        passOn(source_.guidAt(now));
        return;
    }
    // Held until every button is up; the first change keeps its "before".
    if (pending_) return;
    pending_ = true;
    pendingFrom_ = source_.guidAt(before);
    mouseTimer_ = executor_.every(kMouseUpPoll, kMouseUpTolerance, life_.guard([this] { checkMouse(); }), WhileTracking::Fire);
}

void ActivePlaylistWatch::checkMouse() {
    if (!pending_ || mouseButtonDown_()) return;
    const std::optional<GuidBytes> before = pendingFrom_;
    dropPending();
    const std::optional<GuidBytes> now = source_.active();
    if (!deferredChangeHolds(before, now)) {
        log_.line("active playlist: back to the one before at mouse-up; pages stay");
        return;
    }
    passOn(now);
}

void ActivePlaylistWatch::passOn(const std::optional<GuidBytes>& now) {
    if (followers_.empty()) return;
    const bool on = browsingEnabled(config_.loadSuiteInt(kBrowsingEnabledKey, 0));
    bool toBrowser = false;
    if (on) {
        const auto owner = parseGuidText(config_.loadSuiteString(kBrowserOwnerKey));
        toBrowser = owner && now && *owner == *now;
    }
    // One may stop following while another is told.
    for (ActivePlaylistFollower* follower : std::vector(followers_)) {
        if (has(follower)) follower->activePlaylistChanged(toBrowser, on);
    }
}

void ActivePlaylistWatch::dropPending() {
    mouseTimer_.reset();
    pending_ = false;
    pendingFrom_.reset();
}

void ActivePlaylistWatch::stop() {
    dropPending();
    if (!watch_) return;
    watch_.reset();
    log_.line("active playlist: no longer followed");
}

JL_COMPONENT_END
