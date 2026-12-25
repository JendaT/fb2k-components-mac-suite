//
//  ActivePlaylistWatch.h
//  foo_jl_shell
//
//  S5: the active playlist's changes, for the shells that show a Browser page
//  (ShellPages.h). foobar2000 is asked for them only while there is a
//  follower; the last one to stop following, or quitting, ends that. Main
//  thread.
//
//  A change made while a mouse button is down (plorg activates a playlist
//  while a drag hovers its row) waits for every button to come up, checked
//  every 50 ms meanwhile; it is passed on then only if it still holds (the
//  playlist active then isn't the one active before the change), as the
//  playlist active at mouse-up. Followers get Browsing and the Browser
//  playlist as they are when a change is passed on.
//

#pragma once

#include "common/Executor.h"
#include "common/Log.h"
#include "shell/QuitState.h"
#include "shell/ShellConfig.h"
#include "shell/ShellPages.h"

#include <functional>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(shell)

class ActivePlaylistFollower {
public:
    virtual ~ActivePlaylistFollower() = default;
    /// The active playlist changed. `browsingOn`: jl.browsing.enabled is 1;
    /// `toBrowser`: the playlist now active is the Browser playlist
    /// (jl.browsing.owner.browser), read only while Browsing is on.
    virtual void activePlaylistChanged(bool toBrowser, bool browsingOn) = 0;
};

/// foobar2000's side.
class ActivePlaylistSource {
public:
    using Changed = std::function<void(std::size_t before, std::size_t now)>;
    virtual ~ActivePlaylistSource() = default;
    /// `changed` gets the indexes, SIZE_MAX for none, until what is returned
    /// goes. May throw.
    virtual std::shared_ptr<void> watch(Changed changed) = 0;
    /// None for SIZE_MAX, an index past the list or no answer.
    virtual std::optional<GuidBytes> guidAt(std::size_t index) = 0;
    virtual std::optional<GuidBytes> active() = 0;
};

class ActivePlaylistWatch {
public:
    ActivePlaylistWatch(ActivePlaylistSource& source, ShellConfig& config, QuitState& quit, Log& log, Executor& executor,
                        std::function<bool()> mouseButtonDown);

    /// Adds `follower` or removes it. A follower must be removed before it
    /// goes. None is added once foobar2000 is quitting.
    void follow(ActivePlaylistFollower& follower, bool follow);

private:
    bool has(const ActivePlaylistFollower* follower) const;
    void changed(std::size_t before, std::size_t now);
    void checkMouse();
    void passOn(const std::optional<GuidBytes>& now);
    void dropPending();
    void stop();

    ActivePlaylistSource& source_;
    ShellConfig& config_;
    QuitState& quit_;
    Log& log_;
    Executor& executor_;
    const std::function<bool()> mouseButtonDown_;
    std::vector<ActivePlaylistFollower*> followers_;
    std::shared_ptr<void> watch_;
    TimerToken mouseTimer_;
    bool pending_ = false;                  // a change waits for mouse-up
    std::optional<GuidBytes> pendingFrom_;  // the playlist active before it
    bool quitWatched_ = false;
    ObserverList<>::Token quitToken_;
    LifeToken life_;
};

JL_COMPONENT_END
