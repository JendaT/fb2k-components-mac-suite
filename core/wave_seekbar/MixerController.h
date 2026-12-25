//
//  MixerController.h
//  foo_wave_seekbar_mac
//
//  The mixer of one seekbar: the beats of the track shown, the loop and the
//  jumps on them, clicks with Snap, and the way they reach playback. With the
//  "Beat loop" DSP a change is a request to it, or a seek armed so the DSP
//  knows the track time again; without it, a plain seek. It also says where
//  the cursor is while the DSP changes what plays.
//
//  check() comes with every look at the playback position, 60 times a second
//  while playing. Main thread only.
//

#pragma once

#include "common/DateTime.h"
#include "common/Executor.h"
#include "common/Log.h"
#include "common/Settings.h"
#include "wave_seekbar/BeatJump.h"
#include "wave_seekbar/LoopDeck.h"

#include <cmath>
#include <cstdint>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// The way to the "Beat loop" DSP. fb2k/BeatLoop.h says what each call does.
struct MixerDeck {
    virtual ~MixerDeck() = default;
    virtual bool running() = 0;
    virtual uint64_t armSeek(double target, const LoopAction *then, double playFrom) = 0;
    virtual uint64_t act(const LoopAction &action) = 0;
    virtual void sync(uint64_t epoch, double t0) = 0;
    virtual LoopStatus status() = 0;
    virtual double playedSinceSeek() = 0;
    virtual void releaseClock() = 0;
    virtual void setLowLatency(const void *owner, bool on) = 0;
    virtual void setReserve(const void *owner, double seconds, double aheadCap) = 0;
    virtual void clearReserve(const void *owner) = 0;
    virtual int outputBufferMs() = 0;
};

// A track's beat grid, the one to place beats, jumps and loops on. With
// `follow` a new grid within the track holds from where it begins.
struct MixerGrid {
    virtual ~MixerGrid() = default;
    virtual GridAt at(double seconds, bool follow) const = 0;
    virtual std::vector<double> beats(double duration, bool follow) const = 0;
    virtual std::vector<double> phraseStarts(bool follow) const = 0;    // every 16 beats, for a loop to catch
};

// The seekbar around it, and foobar2000's playback
struct MixerHost {
    virtual ~MixerHost() = default;
    virtual double duration() = 0;          // of the track, seconds; 0: none
    virtual bool playing() = 0;
    virtual bool trackShown() = 0;          // its waveform is there
    virtual double cursor() = 0;            // where the cursor is shown, seconds
    virtual void showCursor(double seconds) = 0;
    virtual double playbackTime() = 0;      // foobar2000's position now; NAN when not known
    virtual void seek(double seconds) = 0;
    virtual void redraw() = 0;
    virtual bool attended() = 0;            // the mouse is over it, or a menu of its bar is open
    virtual void settingsChanged() = 0;     // stored a setting that every seekbar shows
    // For a zoomed view that keeps the cursor at a spot
    virtual void jumpAsked() = 0;           // the cursor stays at its spot through the jump coming
    virtual void jumpTaken(double from) = 0;    // it shows once shownOutput() is past `from`
    virtual void seekShown() = 0;           // a seek shows at once
};

class MixerController {
public:
    MixerController(MixerHost &host, MixerDeck &deck, std::shared_ptr<Clock> clock, std::shared_ptr<Executor> executor,
                    std::shared_ptr<SettingsStore> settings, std::shared_ptr<Log> log);
    // Asks nothing more of the DSP. Doesn't call the host.
    ~MixerController();
    MixerController(const MixerController &) = delete;
    MixerController &operator=(const MixerController &) = delete;

    // Settings, as they are now. Without the mixer the loop ends.
    void configure(bool chosen, int beatSize, bool snap, bool followGrid);
    // Another track's grid, or none: the loop ends
    void setGrid(std::shared_ptr<const MixerGrid> grid);

    // The mixer is chosen and the track's beats are in
    bool ready();
    // It plays through the loop DSP, which is running
    bool throughDeck();
    const std::vector<double> &beats();
    int beatSize() const { return _beatSize; }
    bool snap() const { return _snap; }
    // The loop, or where a drag would put it
    const BeatLoop &loop() const { return _loop; }
    const BeatLoop &shownLoop() const { return _loopDragging ? _loopDragPreview : _loop; }

    // `count` beats on or back, at the same place in the beat. While looping
    // playback jumps and the loop stays set, or with `moveLoop` the whole
    // loop moves (nothing happens when it would leave the track).
    void jump(int count, bool moveLoop);
    // A loop of the chosen length from the beat behind the cursor (or a
    // phrase start near it), playing from its start; or off
    void toggleLoop();
    void toggleSnap();
    // The size for the jumps and the loop. A loop playing keeps its start and
    // takes the new length at once.
    void chooseSize(int beats);

    // Clicks and drags on the waveform. A drag's seeks have no pre-roll and
    // are not noted in the console.
    struct Click {
        double seconds = 0.0;       // where to: with Snap the beat nearest the mouse
        bool onBeat = false;
    };
    void beginClick() { _dragBeat = NAN; }
    void setDragging(bool on) { _dragging = on; }
    // Nothing for a drag that stays nearest the same beat
    std::optional<Click> clickAt(double seconds);
    // Only with throughDeck(); else the seekbar seeks
    void play(const Click &click) { deckSeekTo(click.seconds, NAN, click.onBeat); }

    // The loop dragged by whole beats; false when there is none to drag
    bool beginLoopDrag(double seconds);
    void dragLoop(double seconds);
    void endLoopDrag();
    bool loopDragging() const { return _loopDragging; }

    // At every look at the playback position `seconds`
    void check(double seconds);
    // They stop: no decode-ahead or short steps are asked until they come again
    void checksStopped();
    // attended() may have changed
    void updateLowLatency();
    // The track time to show for foobar2000's position: through the DSP's
    // timeline while it changes what plays
    double displayedTimeFor(double seconds);
    // The output time, since the seek, that displayedTimeFor() last went by; NAN before
    double shownOutput() const { return _shownOut; }
    // foobar2000's seek to `time` is one of ours, on its way or just taken by
    // the DSP (foobar2000's note of it can come after)
    bool ownSeekPending(double time);

private:
    double now() const { return cocoaSeconds(_clock->wall()); }
    double settledPosition(double seconds);
    double currentSeconds();
    void seekTo(double seconds) { seekTo(seconds, seconds); }
    void seekTo(double seconds, double shown);
    void setLoop(const BeatLoop &loop);
    void endLoop();

    bool deckReady();
    bool deckHolds(double from, double to);
    void armedSeekTo(double target, const LoopAction *then) { armedSeekTo(target, then, !_dragging); }
    void armedSeekTo(double target, const LoopAction *then, bool preroll);
    double prerollSeekFor(double target);
    void request(const LoopAction &action, double target, const LoopAction *then);
    double seekLandingFor(double to, double by, const GridAt &playing, const GridAt &landing);
    void deckSeekTo(double target, double by, bool onBeat);
    void seekToLoopStartArmed();
    void moveLoopBy(int count);
    void loopEndDue(unsigned generation);

    void pollDeck(double seconds);
    void measureTrackTime(double seconds);
    void measureClock(double seconds);
    void measureSeekGap(double at);
    void updateReserve(double seconds);

    void noteSeekFor(double target);
    void noteUnsynced(double seconds);
    void noteTiming(double at, double seconds);

    MixerHost &_host;
    MixerDeck &_deckWay;
    const std::shared_ptr<Clock> _clock;
    const std::shared_ptr<Executor> _executor;
    const std::shared_ptr<SettingsStore> _settings;
    const std::shared_ptr<Log> _log;

    bool _chosen = false;
    bool _follow = false;
    int _beatSize = 0;
    bool _snap = false;             // clicks go to the nearest beat, in phase

    std::shared_ptr<const MixerGrid> _grid;
    std::vector<double> _beats;     // of the grid, by _beatsFollow and _beatsDuration
    bool _beatsStale = false;
    bool _beatsFollow = false;
    double _beatsDuration = 0.0;

    BeatLoop _loop;
    unsigned _loopGeneration = 0;   // a scheduled seek to the start is for this loop
    bool _loopEndScheduled = false;
    TimerToken _loopEnd;
    bool _wasInsideLoop = false;    // playback was in the loop at the last check (seek-based looping)
    double _pendingSeek = NAN;      // sent, not yet in the playback position; NAN: none
    double _pendingSince = 0.0;

    // The DSP: its status as of the last check, the seek whose timeline the
    // cursor follows, a seek of ours on its way, a request on its way and the
    // seek that replaces it when turned down
    LoopStatus _deck;
    uint64_t _deckEpoch = 0;
    uint64_t _armId = 0;
    double _armAt = 0.0;
    double _armTarget = 0.0;        // where our seek plays from (the cursor shows it)
    double _armSent = 0.0;          // the time sent to foobar2000 (earlier with a pre-roll)
    double _prerollSeconds = 0.0;   // the last pre-roll asked for, for the console
    double _loopCheckAfter = 0.0;
    double _loopRearmAt = 0.0;
    uint64_t _requestId = 0;
    double _requestTarget = NAN;    // where it plays from, for the console when it is turned down
    bool _requestNoted = false;     // say so in the console when it is turned down (not for a drag)
    double _fallbackTarget = 0.0;
    std::optional<LoopAction> _fallbackThen;

    // The track time being measured
    std::vector<double> _syncSamples;
    uint64_t _syncEpoch = 0;
    // The visualisation clock less the audio actually heard (measured while
    // the audio is untouched; 0 when the clock is exact)
    double _clockOffset = 0.0;
    std::vector<double> _clockSamples;
    double _measuredLag = 0.0;
    // A seek of our own, from asking for it to hearing its target (0: not
    // measured yet), and the seek being measured (0: none)
    double _seekGap = 0.0;
    uint64_t _gapEpoch = 0;
    double _gapFrom = 0.0;
    double _shownOut = NAN;

    bool _lowLatency = false;
    double _latencyNoteAt = 0.0;
    double _timingNoteAt = 0.0;
    uint64_t _unsyncedEpoch = 0;    // the DSP's seek last noted in the console without the track time

    bool _dragging = false;
    double _dragBeat = NAN;         // the beat a drag with Snap went to last; NAN: none yet
    // Dragging the loop: the beat under the mouse when it began, the loop
    // then, and where it would go
    bool _loopDragging = false;
    double _loopDragBeat = 0.0;
    BeatLoop _loopDragOrigin;
    BeatLoop _loopDragPreview;
};

// `value` with `places` decimals for the console: halves away from zero, by
// one multiplication
std::string consoleNumber(double value, int places);

JL_COMPONENT_END
