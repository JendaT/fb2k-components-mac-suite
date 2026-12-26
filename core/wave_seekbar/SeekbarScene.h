//
//  SeekbarScene.h
//  foo_wave_seekbar_mac
//
//  The seekbar itself: what it shows, one frame of it, and what the mouse,
//  the wheel and its menus do. The view around it hands over its events, its
//  size and a Canvas, and carries out what the scene asks. Main thread only.
//
//  Points are the view's, y up.
//

#pragma once

#include "common/Input.h"
#include "common/Services.h"
#include "wave_seekbar/CursorEffectModel.h"
#include "wave_seekbar/MixerController.h"
#include "wave_seekbar/OverlayModel.h"
#include "wave_seekbar/RenderPlan.h"
#include "wave_seekbar/SeekbarLayout.h"
#include "wave_seekbar/SeekbarSettings.h"
#include "wave_seekbar/TrustedGrid.h"
#include "wave_seekbar/ViewFollow.h"

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// The view around the scene, and the player behind it
struct SceneHost {
    virtual ~SceneHost() = default;
    virtual Rect bounds() = 0;
    virtual double scale() = 0;                     // pixels per point
    virtual Rect aligned(const Rect &rect) = 0;     // each edge on the closest whole pixel
    virtual Size pixels(Size points) = 0;
    // The user is at it, more sizes follow. Until then the picture is only
    // stretched: the view has to draw once more when the resizing has ended.
    virtual bool resizing() = 0;
    virtual bool dark() = 0;                        // the appearance
    virtual double now() = 0;                       // seconds, for what moves: finer than Clock's microseconds
    virtual void redraw() = 0;
    virtual void redrawPart(const Rect &) { redraw(); }
    virtual double playbackTime() = 0;              // the player's position now, seconds; NAN when not known
    virtual void seek(double seconds) = 0;
    virtual void settingsChanged() = 0;             // stored one that every seekbar and the preferences show
    // Opens the menu at `corner`, its top left; back once it closed. `chosen`
    // is called before that, with the item's id.
    virtual void showMenu(const std::vector<MenuItem> &items, Point corner, std::function<void(int)> chosen) = 0;
    virtual void setGrabbing(bool on) = 0;          // the pointer, while it drags the loop
    virtual bool altHeld() = 0;                     // Option on the Mac
    // For a design under the scene: a click or drag goes to `seconds`,
    // whatever takes it there; the mouse moved, or left; other colours
    virtual void willSeek(double) {}
    virtual void mouseAt(std::optional<Point>) {}
    virtual void coloursChanged() {}
};

// The host redraws after the setters and reloads below; only setPhraseGrid, the
// pointer, the wheel, a pinch and the bar ask for it themselves.
class SeekbarScene final : private MixerHost {
public:
    // All of them, and the services, have to outlive it
    SeekbarScene(SceneHost &host, SeekbarPainter &painter, MixerDeck &deck, const Services &services);
    ~SeekbarScene() override;

    // The settings as stored now
    void reloadSettings();
    const settings::SeekbarSettings &options() const { return _settings; }
    // The stored colours for the appearance of now
    void reloadColours();
    settings::ColourPair colours() const { return _colours; }
    // How a host shows it, over the settings; they never change it
    void setPresentation(const SlotPresentation &presentation);
    // BPM Analyzer is there, for the mixer
    void setHaveBeatGrids(bool have) { _haveBeatGrids = have; }

    // The track. The data isn't owned and has to stay until it is replaced.
    void setWaveform(const WaveformData *data);
    const WaveformData *waveform() const { return _data; }
    void setDetail(const WaveformDetail *detail);       // for deep zoom; ignored unless it matches the waveform
    const WaveformDetail *detail() const { return _detail; }
    void setPhraseGrid(const PhraseGrid *grid);
    const PhraseGrid *phraseGrid() const { return _grid; }
    // Lets go of the three above. A beat loop plays on: the mixer has a grid of its own.
    void forgetData();
    void setDuration(double seconds) { _duration = seconds; }
    double trackDuration() const { return _duration; }
    void setTagBpm(double bpm) { _tagBpm = bpm; }
    double tagBpm() const { return _tagBpm; }
    void setAnalyzing(bool on) { _analyzing = on; }
    bool analyzing() const { return _analyzing; }
    void setPlaying(bool on) { _playing = on; }
    bool isPlaying() const { return _playing; }
    void setPosition(double position);                  // 0..1
    double position() const { return _position; }
    // Whether a frame at this position, in seconds, would look different: the
    // cursor at least a quarter pixel on, the chip at the next second, or an
    // effect that moves by itself
    bool changesAt(double seconds);

    // A GPU design below draws the waveform, the played part and the cursor's
    // line: the scene then draws only what goes on top. No zoom.
    void setDesignActive(bool on);
    bool designActive() const { return _designActive; }
    // It waits for the track's analysis: "Analyzing..." is shown
    void setDesignWaiting(bool on);
    bool designWaiting() const { return _designWaiting; }
    Rect designRect();
    // The position while a design is active, at every check: only the time
    // chip moves with it here, so only that is redrawn
    void moveDesignCursor(double position);
    // Says where the mouse is once more, for a design just made
    void tellMouse() { if (_pointer) _host.mouseAt(_pointer); }

    void draw(Canvas &canvas);
    bool opaque() const;                                // it fills all of the view

    // The pointer
    void pointerEntered(Point at);
    void pointerMoved(Point at);
    void pointerLeft();
    bool hovering() const { return _pointer.has_value(); }
    void forgetPointer();                               // it left without saying so
    void press(const PointerInput &input);
    void drag(Point at);
    void release();
    // `dy` above 0: away from the user, zooms in. `dx` above 0: the waveform
    // moves right, to earlier parts of the track. One notch is 1, not the lines
    // the system scrolls for it; `precise`: points. False: not for the seekbar.
    bool wheel(const WheelInput &input, Point at);
    bool magnify(double amount, Point at);

    std::string spokenValue() const { return overlay::spokenPosition(_position, _duration); }
    bool step(double seconds);                          // for accessibility; false without a track

    MixerController &mixer() { return *_mixer; }
    const ViewFollow &view() const { return _view; }
    Rect waveformRect();
    void perform(const BarSegment &segment);

private:
    // MixerHost
    double duration() override { return _duration; }
    bool playing() override { return _playing; }
    bool trackShown() override { return hasTrack(); }
    double cursor() override { return _position * _duration; }
    void showCursor(double seconds) override { setPosition(seconds / _duration); }
    double playbackTime() override { return _host.playbackTime(); }
    void seek(double seconds) override { _host.seek(seconds); }
    void redraw() override { _host.redraw(); }
    bool attended() override { return hovering() || _menuOpen; }
    void settingsChanged() override { _host.settingsChanged(); }
    void jumpAsked() override { _view.holdFollowSpot(_host.now()); }
    void jumpTaken(double from) override { _view.jumpTaken(from); }
    void seekShown() override { _view.seekShown(); }

    bool hasTrack() const;
    bool seeThrough() const { return (_settings.glassBackground && !_designActive) || _presentation.transparent; }
    layout::Scales scales() const;
    const WaveformDetail *usableDetail() const;
    double wavePixels() { return _host.pixels({ waveformRect().w, 0 }).w; }
    void follow();
    int summaryMode() const;
    bool readoutOn() const;

    Bar bar(const Rect &wave);
    std::optional<Rect> zoomButton(const Rect &wave);
    bool overBar();
    bool overZoomButton();
    bool snapLineShown(const Rect &wave);

    void drawPlayed(const overlay::Frame &frame);
    CursorEffectModel::Frame effectFrame(const overlay::Frame &frame);
    bool playedShown() const { return _settings.shadePlayed && _settings.playedDimming > 0.0 && _position > 0.0; }
    void drawCursor(const overlay::Frame &frame);
    void drawOverlays(const overlay::Frame &frame);
    void drawReadout(const overlay::Frame &frame);

    double secondsAt(double x);
    void seekTo(double x);
    void openMenu(const std::vector<MenuItem> &items, const BarSegment &segment, std::function<void(int)> chosen);
    void store(const char *key, int value);
    bool canZoom() const;
    void zoomBy(double factor, Point at);

    SceneHost &_host;
    SeekbarPainter &_painter;
    const std::shared_ptr<SettingsStore> _store;
    const std::shared_ptr<TextMeasurer> _text;
    const std::shared_ptr<Log> _log;

    settings::SeekbarSettings _settings;
    settings::ColourPair _colours;
    WaveformLook _look;
    SlotPresentation _presentation;
    bool _haveBeatGrids = false;

    const WaveformData *_data = nullptr;
    const WaveformDetail *_detail = nullptr;
    const PhraseGrid *_grid = nullptr;
    // The beats, jumps, loops and beat-synced effects go by it (sections that
    // don't fit give way to the master); the markers show the grid as stored
    std::shared_ptr<const TrustedGrid> _trustedGrid;
    double _duration = 0.0, _tagBpm = 0.0, _position = 0.0;
    bool _playing = false, _analyzing = false;
    bool _designActive = false, _designWaiting = false;

    TextSizes _sizes;
    WaveformPicture _picture;
    CursorEffectModel _effects;
    overlay::PhraseLayer _phrases;
    ViewFollow _view;
    std::optional<Rect> _chipDrawn;     // the cursor's time, in the last frame

    std::optional<Point> _pointer;      // over the view
    bool _seeking = false;              // a click on the waveform, until the mouse is up
    bool _menuOpen = false;

    std::unique_ptr<MixerController> _mixer;
    // Gone with the scene, which a menu may outlive
    const std::shared_ptr<bool> _alive = std::make_shared<bool>(true);
};

JL_COMPONENT_END
