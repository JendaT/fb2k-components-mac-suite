//
//  DesignPanel.h
//  foo_wave_seekbar_mac
//
//  A GPU design in place of the seekbar's own drawing: what the session asks
//  of the platform that has them. It is drawn below the scene, which then
//  leaves the waveform, the played part and the cursor's line to it. Main
//  thread only.
//
//  The setters are called again with what is set already, setDesign at every
//  change of a setting and place and setPosition at the position checks:
//  a repeat must cost nothing and restart nothing.
//

#pragma once

#include "common/Geometry.h"
#include "wave_seekbar/SeekbarSettings.h"

#include <functional>
#include <memory>
#include <optional>
#include <string>

namespace waveseek::gpu {
struct TrackFeatures;
}

JL_COMPONENT_BEGIN(wave_seekbar)

// What the designs need to know about a track. Its layout is the platform's.
using FeaturesPtr = std::shared_ptr<const waveseek::gpu::TrackFeatures>;

struct DesignPanel {
    virtual ~DesignPanel() = default;

    // The stored choice (storedDesign in DesignChoice.h), by its slug; empty for Classic, the scene's own drawing
    virtual std::string chosen() = 0;
    virtual std::string title(const std::string &design) = 0;
    // Whether this computer can draw any; `reason` when not
    virtual bool available(std::string &reason) = 0;
    virtual const char *computer() const = 0;                   // "Mac"
    virtual bool complete(const waveseek::gpu::TrackFeatures &features) = 0;

    // Compiles it, so that it is ready when the first track starts
    virtual void prepare(const std::string &design) = 0;

    // Its view; nothing below is called without one. show() follows at once.
    virtual void open() = 0;
    virtual bool isOpen() const = 0;
    virtual void close() = 0;           // frees its textures, the tables and the live audio
    virtual void show(bool on) = 0;
    virtual void place(const Rect &rect) = 0;                   // in the scene's points
    virtual void setDesign(const std::string &design) = 0;      // with its stored params and quality
    virtual void setParams(const std::string &design) = 0;      // as stored now
    virtual void setColours(const settings::ColourPair &colours) = 0;
    virtual void setMouse(std::optional<Point> at) = 0;         // in the scene's points; none: it left
    virtual void setFeatures(FeaturesPtr features) = 0;         // null: the background only
    virtual void setDuration(double seconds) = 0;
    // As read now: it runs a clock of its own in between
    virtual void setPosition(double seconds, bool playing) = 0;
    virtual void seek(double from, double to) = 0;
    virtual void jump(double to) = 0;                           // moved without a seek
    virtual void setBeatGrid(double bpm, double anchorSeconds) = 0;     // 0: the features' own

    // With or without a view
    virtual void releaseAudio() = 0;    // until it is read again
    virtual void shutdown() = 0;        // foobar2000 quits: nothing uses the GPU or the audio any more

    // Set by the session: the design can't be drawn. The session usually calls
    // close() on this panel before it returns, so nothing of the view may be
    // used after it.
    std::function<void(const std::string &message)> failed;
};

JL_COMPONENT_END
