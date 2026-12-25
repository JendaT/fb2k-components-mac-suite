//
//  SyncRunner.h
//
//  The Pull / Push flow shared by the browser panel's buttons and the
//  Library > TIDAL menu commands: preview, the "up to date" result, the
//  Apply/Cancel question, apply, result. One sync at a time, from the start of
//  its preview until its apply has finished, imports included: a second preview
//  taken while they are in flight would see half-filled playlists.
//
//  Where the result shows follows where the sync started: a browser panel shows
//  its progress and result itself; a start from the menu, or from a panel closed
//  meanwhile, shows the result as a message. Every browser panel greys its
//  buttons while any sync runs, and one created meanwhile asks isRunning().
//
//  Main thread only.
//

#pragma once

#include "common/Observers.h"
#include "tidal/MenuText.h"
#include "tidal/PlaylistSync.h"

JL_COMPONENT_BEGIN(tidal)

struct SyncEvent {
    enum class Kind { Started, Status, Finished };
    Kind kind = Kind::Started;
    /// The browser panel that started the sync; null for the menu, and when the
    /// panel is gone.
    const void *origin = nullptr;
    /// Of Status, and the result for Finished.
    std::string message = {};
    /// Status: whether to show a spinner.
    bool isBusy = false;
};

struct SyncRunnerDeps {
    std::shared_ptr<Executor> executor;
    SessionCheck hasSession;
    /// Asked for at the first sync: it reads the sync map.
    std::function<std::shared_ptr<PlaylistSync>()> sync;
    /// Whether the user applies the previewed changes. Returns when answered.
    std::function<bool(std::string_view title, const std::string &text)> confirm;
    /// Returns when the message is closed.
    std::function<void(std::string_view title, const std::string &text)> showMessage;
};

class SyncRunner {
public:
    /// Has to live as long as `executor` runs anything.
    explicit SyncRunner(SyncRunnerDeps deps) : deps_(std::move(deps)) {}
    SyncRunner(const SyncRunner &) = delete;
    SyncRunner &operator=(const SyncRunner &) = delete;

    /// From the start of a preview until the sync has finished.
    bool isRunning() const { return isRunning_; }
    /// Signed in, and no sync runs.
    bool canStart() const { return deps_.hasSession() && !isRunning_; }

    /// `origin` stands for the browser panel and goes with it; empty for the
    /// menu. The text says why the sync did not start.
    std::optional<std::string> start(SyncDirection direction, const std::shared_ptr<const void> &origin);

    ObserverList<const SyncEvent &> events;

private:
    void previewed(const std::optional<SyncReport> &report, const std::optional<Failure> &failure);
    void postStatus(std::string_view message, bool isBusy);
    /// `isNews`: worth telling a user who started from the menu.
    void finish(const std::string &message, bool isNews);

    const SyncRunnerDeps deps_;
    bool isRunning_ = false;
    SyncDirection direction_ = SyncDirection::Pull;
    std::weak_ptr<const void> origin_;
};

JL_COMPONENT_END
