//
//  SeekbarSession.h
//  foo_wave_seekbar_mac
//
//  One seekbar from its first showing to its end: the track that plays, its
//  waveform, fine detail and beat grid, the position checks, the locked size,
//  and the panel's context menu. It keeps the data the scene draws. Main
//  thread only.
//

#pragma once

#include "wave_seekbar/SeekbarScene.h"
#include "wave_seekbar/SlotPresentation.h"

#include <array>

JL_COMPONENT_BEGIN(wave_seekbar)

enum class GridState { None, Coming, Ready, NotAnalysed, Unavailable };     // None: BPM Analyzer isn't there

// The player and those who know about its track. What is asked for comes
// later, or at once, to the session's functions of the same name.
struct SessionSource {
    virtual ~SessionSource() = default;
    // Says newTrack, playbackTime and joined if something plays, else nothing
    virtual void join() = 0;
    virtual bool hasTrack() = 0;
    // Of the track there is
    virtual void requestWaveform() = 0;
    virtual void requestDetail() = 0;
    virtual bool scanning() = 0;
    virtual GridState gridState() = 0;
    virtual bool readGrid(PhraseGrid &grid) = 0;
    virtual void requestGrid() = 0;

    virtual std::optional<double> playingAt() = 0;      // seconds; nothing unless it plays. May throw
    virtual void setMixerAudio(bool on, int outputBufferMs) = 0;
    virtual void showPreferences() = 0;
};

// The panel
struct SessionWindow {
    virtual ~SessionWindow() = default;
    virtual void redraw() = 0;
    virtual double length(settings::Side side) = 0;             // points
    virtual double screenLength(settings::Side side) = 0;       // of the screen it is on; 0 without one
    virtual void holdLength(settings::Side side, double points) = 0;
    virtual void freeLength(settings::Side side) = 0;
    virtual void pinAppearance(settings::ColorMode mode) = 0;   // System: foobar2000's
    virtual void showBlur(bool on) = 0;                         // behind the waveform
    virtual bool inSight() = 0;
    virtual void keepOnPixels() = 0;                            // the host may place the panel between pixels
    // Calls checkPosition 60 times a second, also while a menu is open. Started again, it starts over.
    virtual void startChecks() = 0;
    virtual void stopChecks() = 0;
    virtual void raisePreferences() = 0;                        // they may be open behind other windows
};

class SeekbarSession final {
public:
    // How long to wait for a waveform before looking whether it was lost, and how often it is asked for again
    static constexpr Millis kAnalysisTimeout{ 30000 };
    static constexpr int kAnalysisRetries = 1;

    // All of them have to outlive it
    SeekbarSession(SeekbarScene &scene, SessionSource &source, SessionWindow &window, HostSlot slot, const Services &services);
    ~SeekbarSession();      // the scene lets go of the data; a beat loop plays on

    const SlotPresentation &presentation() const { return _presentation; }

    // The panel
    void applyLook();           // colours and blur, as soon as there is something to look at
    void begin();               // its size and the mixer's sound; before the source tells anything
    void join() { _source.join(); }
    void appeared();
    void disappeared() { stopChecks(); }
    void screenChanged() { applyLockedSize(); }
    void settingsChanged();
    void checkPosition();
    std::vector<MenuItem> contextMenu();
    void chosen(int item);

    // The player
    void newTrack(double duration, double bpm);
    void stopped();
    void seeked(double seconds);
    void playbackTime(double seconds);
    void paused(bool on);
    void joined(bool paused);   // the player was already paused when the seekbar came

    // What was asked for, of the track there is
    void waveform(const WaveformData *data);        // copied; null: the scan failed
    void detail(std::shared_ptr<const WaveformDetail> detail);
    void gridReady() { fetchGrid(); }

private:
    enum Item { LockWidth = 1, LockHeight, Preferences };

    void applyLockedSize();
    double lockedLength(settings::Side side);
    bool &locked(settings::Side side) { return _locked[side == settings::Side::Width ? 0 : 1]; }
    void toggleLock(settings::Side side);
    void applyMixerAudio();
    void fetchGrid();
    void dropGrid();
    void dropDetail();
    void showPosition(double seconds);
    void startChecks();
    void stopChecks();
    void startWatchdog();
    void analysisTimedOut();

    SeekbarScene &_scene;
    SessionSource &_source;
    SessionWindow &_window;
    const std::shared_ptr<SettingsStore> _store;
    const std::shared_ptr<Executor> _executor;
    const std::shared_ptr<Log> _log;
    const SlotPresentation _presentation;

    std::unique_ptr<WaveformData> _waveform;
    std::shared_ptr<const WaveformDetail> _detail;
    std::shared_ptr<const PhraseGrid> _grid;
    bool _paused = false;
    bool _checking = false;
    std::array<bool, 2> _locked{};
    TimerToken _watchdog;
    int _retries = 0;           // spent on this track
};

JL_COMPONENT_END
