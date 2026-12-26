//
//  SeekbarSession.h
//  foo_wave_seekbar_mac
//
//  One seekbar from its first showing to its end: the track that plays, its
//  waveform, fine detail and beat grid, the position checks, the GPU design
//  that draws it, the locked size, and the panel's context menu. It keeps the data the scene draws. Main
//  thread only.
//

#pragma once

#include "wave_seekbar/DesignPanel.h"
#include "wave_seekbar/SeekbarScene.h"
#include "wave_seekbar/SlotPresentation.h"

#include <array>

JL_COMPONENT_BEGIN(wave_seekbar)

enum class GridState { None, Coming, Ready, NotAnalysed, Unavailable };     // None: BPM Analyzer isn't there

// The player and those who know about its track. What is asked for comes
// later, or at once, to the session's functions of the same name.
struct SessionSource {
    virtual ~SessionSource() = default;
    // Says newTrack, playbackTime and paused if something plays, else nothing
    virtual void join() = 0;
    virtual bool hasTrack() = 0;
    // Of the track there is
    virtual void requestWaveform() = 0;
    virtual void requestDetail() = 0;
    virtual bool scanning() = 0;
    virtual GridState gridState() = 0;
    virtual bool readGrid(PhraseGrid &grid) = 0;
    virtual void requestGrid() = 0;

    // What the designs draw from. Wanted for all seekbars: scans then gather it too
    virtual void wantFeatures(bool) {}
    virtual void requestFeatures() {}

    virtual double playbackTime() = 0;                  // seconds; NAN when not known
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
    virtual bool inSight() = 0;                                 // not hidden, and its window not covered
    virtual void keepOnPixels() = 0;                            // the host may place the panel between pixels
    // Calls checkPosition 60 times a second, or `slow` every tenth of one (give or take 0.02 s), also while a menu is
    // open. Started again, it starts over.
    virtual void startChecks(bool slow) = 0;
    virtual void stopChecks() = 0;
    virtual void raisePreferences() = 0;                        // they may be open behind other windows
};

class SeekbarSession final {
public:
    // How long to wait for a waveform before looking whether it was lost, and how often it is asked for again
    static constexpr Millis kAnalysisTimeout{ 30000 };
    static constexpr int kAnalysisRetries = 1;
    // A design no longer shown keeps its view for a moment, so that stopping and starting again needn't make it anew
    static constexpr Millis kIdleDesignTime{ 10000 };
    // How long a design's background waits for the next track, before "No waveform"
    static constexpr Millis kOpeningTime{ 1000 };

    // All of them have to outlive it. Without `designs` there is Classic only.
    SeekbarSession(SeekbarScene &scene, SessionSource &source, SessionWindow &window, HostSlot slot, const Services &services,
                   DesignPanel *designs = nullptr);
    ~SeekbarSession();      // the scene lets go of the data; a beat loop plays on

    const SlotPresentation &presentation() const { return _presentation; }

    // The panel
    void applyLook();           // colours, design and blur, as soon as there is something to look at
    void begin();               // its size and the mixer's sound; before the source tells anything
    void join() { _source.join(); }
    void appeared();
    void disappeared() { stopChecks(); }
    void screenChanged() { applyLockedSize(); }
    void settingsChanged();
    void uncovered();           // its window came into sight or went out of it
    void laidOut() { placeDesign(); }
    void checkPosition();
    std::vector<MenuItem> contextMenu();
    void chosen(int item);

    // The player
    void newTrack(double duration, double bpm);
    void stopped(bool startingAnother = false);     // the user started another track; it comes once it is open
    void seeked(double seconds);
    void playbackTime(double seconds);
    void paused(bool on);
    void quit();                // foobar2000 does: the designs stop for good

    // What was asked for, of the track there is
    void waveform(const WaveformData *data);        // copied; null: the scan failed
    void detail(std::shared_ptr<const WaveformDetail> detail);
    void features(FeaturesPtr features);            // null: there are none
    void gridReady();

    // The scene, for the design below it
    void willSeek(double seconds);
    void mouseAt(std::optional<Point> at);
    void coloursChanged();
    void designParamsChanged(); // a design's slider: nothing else depends on it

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
    void showBlur();
    void updateDesign();
    void showDesign();
    void placeDesign();
    void updateDesignGrid();
    void designFailed(const std::string &message);
    void closeDesign();
    void startIdleDesignTimer();
    void dropFeatures();
    bool designOpen() const { return _designs && _designs->isOpen(); }
    void noteTime(double seconds);
    double timeShown() const;
    void moveCursor();
    void showPosition(double seconds);
    bool slowChecksDo() const;
    void startChecks();
    void stopChecks();
    void startWatchdog();
    void analysisTimedOut();

    SeekbarScene &_scene;
    SessionSource &_source;
    SessionWindow &_window;
    DesignPanel *const _designs;
    const std::shared_ptr<Clock> _clock;
    const std::shared_ptr<SettingsStore> _store;
    const std::shared_ptr<Executor> _executor;
    const std::shared_ptr<Log> _log;
    const SlotPresentation _presentation;

    std::unique_ptr<WaveformData> _waveform;
    std::shared_ptr<const WaveformDetail> _detail;
    std::shared_ptr<const PhraseGrid> _grid;
    std::optional<GridState> _gridNoted;    // the grid's state last printed for this track
    bool _paused = false;
    bool _checking = false, _slow = false;
    // The track time shown, exactly, and when it was read: the scene's own position moves in quarter points
    double _shownTime = 0.0;
    MonoTime _shownAt{};
    std::array<bool, 2> _locked{};
    TimerToken _watchdog;
    int _retries = 0;           // spent on this track

    std::string _design;        // chosen and usable; empty: Classic
    std::string _failedDesign;  // could not be drawn: Classic until another is chosen
    FeaturesPtr _features;      // the current track's
    bool _featuresFailed = false;       // this track has none: Classic for it
    TimerToken _idleDesign;
    TimerToken _opening;        // the next track is being opened: the design stays meanwhile
    bool _quitting = false;
};

JL_COMPONENT_END
