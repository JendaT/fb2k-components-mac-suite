#pragma once
#include "common/Executor.h"
#include <list>

JL_COMPONENT_BEGIN(playback_controls)

// A panel that follows the player. Main thread.
struct PlayerListener {
    virtual ~PlayerListener() = default;
    virtual void playbackChanged() = 0;                        // playing, paused, and the volume
    virtual void trackChanged() = 0;                           // the two rows of text
    virtual void volumeChanged() = 0;
};

// Passes on what foobar2000 reports, one turn of the main thread later: during its callbacks the player may still
// answer with the state before.
//
// Only one panel listens, the one that was shown last. When it goes, nobody does until a panel is shown again.
class PlayerUpdates {
public:
    PlayerUpdates(std::shared_ptr<Executor> executor, std::function<bool()> closing);

    // Main thread.
    void follow(PlayerListener& panel) { panel_ = &panel; }
    void leave(PlayerListener& panel) { if (panel_ == &panel) panel_ = nullptr; }
    void quit() { later_.clear(); }

    // From any thread.
    void trackStarted() { post(true, true); }
    void stopped() { post(true, true); }
    void paused() { post(true, false); }
    void moved() { post(false, true); }                        // the time, or the track's tags or title
    // What the callback says means nothing with a custom volume, and the output may have changed between dB and steps:
    // the panel reads both afresh.
    void volumeChanged();
    // The same half a second later too, in case foobar2000 opens the new output only after it said so.
    void outputChanged();

private:
    void post(bool playback, bool track);
    void tellVolume() { if (panel_) panel_->volumeChanged(); }

    std::shared_ptr<Executor> executor_;
    std::function<bool()> closing_;
    PlayerListener* panel_ = nullptr;
    std::list<TimerToken> later_;
    LifeToken life_;
};

JL_COMPONENT_END
