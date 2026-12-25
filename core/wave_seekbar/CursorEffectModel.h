//
//  CursorEffectModel.h
//  foo_wave_seekbar_mac
//
//  The played part and the cursor effects as drawn in one frame: what is
//  dimmed and how much, and for Glow, Particles, Firewall and Earthcrusher
//  their light, sparks, fire and cracks, from the maths in CursorFx.h. Keeps
//  what lasts between frames: the track's level envelope, the burning fire
//  and the crack images.
//

#pragma once

#include "wave_seekbar/CursorFx.h"
#include "wave_seekbar/RenderPlan.h"

#include <array>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)

class CursorEffectModel {
public:
    explicit CursorEffectModel(SeekbarPainter &painter) : _painter(painter) {}
    CursorEffectModel(const CursorEffectModel &) = delete;
    CursorEffectModel &operator=(const CursorEffectModel &) = delete;

    // Places are in a rect at the origin, `width` and `height` big: the
    // waveform's with its margins
    struct Frame {
        int effect = 0;                 // settings::CursorEffect
        double dimming = 0.0;           // 0..1
        double width = 0.0, height = 0.0;
        double across = 0.0;            // the cursor, as a fraction of the width; past 1 out of view on the right
        double position = 0.0, duration = 0.0;      // 0..1 of the track, and its seconds
        ZoomRange zoom;
        double scale = 1.0;             // pixels per point
        Colour background, wave;        // of the dimming
        theme::Tokens tokens;
        // The effects' clock and tempo (0: none), and the time of day
        double time = 0.0, beatsPerMinute = 0.0;
        bool sync = false;
        double tagBpm = 0.0;
        double now = 0.0;
        // The waveform drawn in the frame
        const WaveformData *data = nullptr;
        const WaveformPicture *picture = nullptr;
        int style = 0;
        bool split = false;
        int lanes = 1;
        double waveY = 0.0, waveHeight = 0.0;       // within the rect
    };
    // The played part, under the loop and the marks
    void draw(const Frame &frame);
    // Firewall and Earthcrusher draw the cursor themselves
    static bool drawsCursor(int effect);
    // The cursor at x in `rect`, in the view's own points: flames, or a jagged line
    void drawCursor(const Frame &frame, const Rect &rect, double x);

    // Another track, even at the same address
    void forgetTrack() { _levels.clear(); _levelsFor = nullptr; }

private:
    static constexpr int kAlphaSteps = 6;       // sparks are filled in this many batches by alpha

    double frequency(const Frame &f, double defaultHz) const;
    float pulse(const Frame &f) const;
    const fx::LevelEnvelope &levels(const Frame &f);
    float level(const Frame &f);
    double xAt(const Frame &f, double seconds) const;
    void edgesAt(const Frame &f, double x, int lane, double amplitude, double &top, double &bottom) const;

    void scanlines(const Frame &f, double played);
    void shimmer(const Frame &f, double played);
    void bloom(const Frame &f, double x, const Colour &halo, const Colour &core, float pulse, float strength, bool screen,
               float coreShare);
    void sparks(const Frame &f, const Colour &hot, const Colour &cool, bool screen);
    void stepFire(double height, float fuel, double now);
    void fireRow(const Frame &f, double cursorX);
    void embers(const Frame &f, bool screen);
    void earthcrusher(const Frame &f, double played);
    void sendDots(const Rect *clip, bool screen);

    SeekbarPainter &_painter;
    fx::LevelEnvelope _levels;
    const WaveformData *_levelsFor = nullptr;

    std::vector<DimStep> _steps;
    std::vector<fx::Spark> _sparks;
    std::vector<DotBatch> _dots;

    fx::FireField _fire;
    fx::FireHistory _fireHistory;
    double _fireCell = 0.0;             // points a field cell covers
    double _fireClock = -1.0;
    std::vector<fx::FirePlace> _firePlaces;
    std::vector<fx::FireColumn> _fireColumns;
    std::vector<std::uint8_t> _rowHeat, _rowSoft, _wallPixels;

    fx::CrackTile _crackTile;
    bool _cracksMade = false;
    fx::EarthShades _crackShades;       // the images' colours
    std::vector<std::array<float, 2>> _jags;
    std::vector<Point> _line;
};

JL_COMPONENT_END
