#pragma once
#include "common/Executor.h"
#include <list>

JL_COMPONENT_BEGIN(playback_controls)

// A panel that follows the player. Main thread.
struct PlayerListener {
    virtual ~PlayerListener() = default;
    virtual void playbackChanged() = 0;                        // playing, paused, and the volume
    virtual void trackChanged() = 0;                           // the texts and times
    virtual void volumeChanged() = 0;
};

// Passes on what foobar2000 reports, one turn of the main thread later: during its callbacks the player may still
// answer with the state before.
//
// It also knows what the player can't tell: that a track is being opened, from the start or the change of tracks until
// the new one plays. foobar2000 doesn't promise a report if the file can't be opened. But is_playing() is true from the
// start on, however long a stream takes, so a look at it now and then tells when that is over.
class PlayerUpdates {
public:
    static constexpr Millis kOpeningShows{400};                // a file that opens faster never shows as opening
    static constexpr Millis kLooks{1000};                      // apart, at is_playing() while a track is on its way

    // Both functions are asked on the main thread. playing is the player's is_playing().
    PlayerUpdates(std::shared_ptr<Executor> executor, std::function<bool()> playing, std::function<bool()> closing);

    // Main thread. A panel may follow or leave while it is told; one that follows twice is told once.
    void follow(PlayerListener& panel);
    void leave(PlayerListener& panel) { std::erase(panels_, &panel); }
    void quit();
    // A new track is on its way, and if nothing plays, the text of the old one stays.
    bool waiting() const { return static_cast<bool>(look_); }
    bool opening() const { return opening_; }                  // it takes long enough to say so

    // From any thread.
    void starting();
    void trackStarted();
    void stopped(bool another);                                // another: to start another track
    void paused() { post(true, false); }
    void moved() { post(false, true); }                        // the time, or the track's tags or title
    // What the callback says means nothing with a custom volume, and the output may have changed between dB and steps:
    // the panel reads both afresh.
    void volumeChanged();
    // The same half a second later too, in case foobar2000 opens the new output only after it said so.
    void outputChanged();

private:
    void post(bool playback, bool track);
    template <class F> void tell(F f);                         // each panel that follows, unless it left meanwhile
    void tellAll(bool playback, bool track);
    void tellVolume();
    void wait();
    void settle();                                             // no track is on its way

    std::shared_ptr<Executor> executor_;
    std::function<bool()> playing_, closing_;
    std::vector<PlayerListener*> panels_;
    bool opening_ = false;
    TimerToken soon_, look_;
    std::list<TimerToken> later_;
    LifeToken life_;
};

JL_COMPONENT_END
