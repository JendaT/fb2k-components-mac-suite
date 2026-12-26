//
//  DesignViewModel.h
//  foo_wave_seekbar_mac
//
//  The view that draws the seekbar with a GPU design, without its drawing: when
//  a frame is drawn, at which size and rate, what it shows, and the clock that
//  runs between the positions it is told. One thread, the main one.
//

#pragma once

#include "common/Geometry.h"
#include "wave_seekbar/DesignFrame.h"

#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

// A design ready to draw; the platform keeps its pipelines with it
struct CompiledDesign {
    virtual ~CompiledDesign() = default;
    DesignProgram design;
};
using CompiledDesignPtr = std::shared_ptr<const CompiledDesign>;

struct DesignFrameJob {
    FrameInput input;
    CompiledDesignPtr design;       // null, as the features: only the background
    FeaturesPtr features;
    std::uint64_t generation = 0;   // the request its errors belong to
};

struct DesignViewPlatform {
    struct Surface {
        Size size;                  // of the view, points
        double scale = 0;           // the screen's pixels a point
        bool resizing = false;      // by the user, right now
        bool upwards = false;       // the mouse's y counts from the bottom
    };

    virtual ~DesignViewPlatform() = default;

    virtual double now() = 0;       // seconds, the clock ticks are given in
    virtual Surface surface() = 0;
    virtual bool shown() = 0;       // somebody can see it
    virtual double screenRate() = 0;    // the screen's frames a second, 0: unknown

    // Calls tick() about `rate` times a second. False: it can't now.
    virtual bool startTicking(double rate) = 0;
    virtual void setRate(double rate) = 0;          // while it ticks
    virtual void stopTicking() = 0;

    // Answers with compiled(), never before this returns. An overtaken request
    // may be skipped without an answer.
    virtual void compile(const std::string &design, std::uint64_t generation) = 0;
    virtual void resizeTarget(PixelSize size) = 0;
    virtual void warmUp() = 0;      // RenderGate's
    virtual bool behind() = 0;
    virtual void draw(std::shared_ptr<const DesignFrameJob> job) = 0;
    // kLiveBands and kLiveSamples pairs; false: nothing new, the last ones stay
    virtual bool readLive(float *bands, float *stereo) = 0;
    // The design can't be drawn. The owner may shut the view down in here.
    virtual void failed(const std::string &message) = 0;
};

class DesignViewModel {
public:
    // Not `canDraw`: every design fails to compile, and nothing is drawn
    DesignViewModel(DesignViewPlatform &platform, bool canDraw);
    DesignViewModel(const DesignViewModel &) = delete;
    DesignViewModel &operator=(const DesignViewModel &) = delete;

    // ---------- the owner ----------
    void setDesign(const std::string &design, const std::vector<float> &params);
    void setParams(const std::vector<float> &params);
    void setFeatures(FeaturesPtr features);
    void setDuration(double seconds) { _duration = seconds; }
    void setReducedQuality(bool reduced);
    bool reducedQuality() const { return _reduced; }
    bool ticking() const { return _ticking; }
    void setPosition(double seconds, bool playing);
    void seek(double from, double to);
    void jump(double seconds);
    void setMouse(std::optional<Point> at);             // in the view's points; none: it left
    // What isn't given stays, but a missing highlight is an orange that fits
    void setColours(std::optional<LinearColour> background, std::optional<LinearColour> wave, std::optional<LinearColour> highlight);
    void setBeatGrid(double bpm, double anchor);
    void shutdown();                                    // for good

    // ---------- the platform ----------
    void compiled(CompiledDesignPtr design, const std::string &error, std::uint64_t generation);
    void drawingFailed(const std::string &message, std::uint64_t generation);
    void tick(double now);
    void sizeChanged();                                 // or its scale, or resizing ended
    void screenChanged();                               // or its rate
    void movedToWindow();                               // what ticked belonged to the old one
    void visibilityChanged(bool mayShow);

private:
    bool shouldTick(double now);
    void touch();
    void updateRate();
    void updateTicking();
    void stopTicking();
    void advanceClock(double now);
    bool fitTarget(double now);

    DesignViewPlatform &_platform;
    const bool _canDraw;
    bool _shutdown = false, _failed = false;

    // The design
    std::string _slug;                  // asked for
    std::vector<float> _slugParams;
    CompiledDesignPtr _design;          // drawn
    std::array<float, kMaxParams> _params{};
    bool _compiling = false;
    std::uint64_t _generation = 0, _designGeneration = 0;   // of the request, and of the design drawn

    FeaturesPtr _features;
    double _duration = 0;
    bool _blankShown = false;           // the background is up; nothing more to draw

    // The clock
    double _position = 0, _reported = 0, _reportedAt = 0;
    double _seekAt = -1000, _sinceSeek = 1000, _seekFrom = 0, _seekTo = 0;      // seconds
    bool _playing = false, _ticking = false;
    double _lastTick = 0, _lastFrame = 0, _activeUntil = 0;
    double _rate;                       // frames a second to draw

    PixelSize _target;
    double _targetScale = 0;            // pixels a point
    double _resizedAt = 0;
    bool _nativeResolution = false;     // the drawn design's
    bool _reduced = false;
    bool _qualityChanged = false;       // and the target has not followed yet

    std::optional<Point> _mouse;
    Point _lastMouse;                   // stays while the hover fades
    double _hover = 0;
    LinearColour _background, _accent, _hot;
    double _bpm = 0, _anchor = 0;
    std::array<float, kLiveBands> _bands{};
    std::array<float, kLiveSamples * 2> _samples{};
};

JL_COMPONENT_END
