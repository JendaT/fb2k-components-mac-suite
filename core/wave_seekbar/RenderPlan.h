//
//  RenderPlan.h
//  foo_wave_seekbar_mac
//
//  The waveform as it is drawn: its layers as masks per track, pixel size and
//  style family, coloured into one picture per theme and style. A frame only
//  draws that picture. A theme change, or a change between the Simple styles,
//  recolours the masks; only a new track, size, zoom or style family rebuilds
//  them. During a live resize the picture is drawn stretched, and the masks
//  are rebuilt once at the new size when it ends.
//

#pragma once

#include "wave_seekbar/ColumnAggregator.h"
#include "wave_seekbar/SeekbarLayout.h"
#include "wave_seekbar/SeekbarPainter.h"
#include "wave_seekbar/ThemeTokens.h"
#include "wave_seekbar/WaveformGeometry.h"
#include "wave_seekbar/ZoomRange.h"

JL_COMPONENT_BEGIN(wave_seekbar)

inline Colour p3(const theme::RGB &c, double alpha = 1.0) { return { { c.r, c.g, c.b, alpha }, ColourSpace::DisplayP3 }; }

// How the waveform is to look
struct WaveformLook {
    int style = 0;
    bool mono = false, split = false;
    int gradientBands = 0;          // Solid's
    float tintStrength = 0.0f;      // Layered's
    theme::Tokens tokens;
};

class WaveformPicture {
public:
    explicit WaveformPicture(SeekbarPainter &painter) : _painter(painter) {}
    ~WaveformPicture() { drop(); }
    WaveformPicture(const WaveformPicture &) = delete;
    WaveformPicture &operator=(const WaveformPicture &) = delete;

    struct Frame {
        const WaveformData *data = nullptr;
        const WaveformDetail *detail = nullptr;     // belongs to the data, or none
        Rect rect;                  // the waveform's
        std::size_t pixelWidth = 0, pixelHeight = 0;    // its size
        double scale = 1.0;         // pixels per point
        ZoomRange zoom;
        bool wider = false;         // more than the view is worth building: it follows the cursor
        bool resizing = false;
    };
    void draw(Canvas &canvas, const Frame &frame, const WaveformLook &look);
    // Only the columns of the whole track, one per pixel, for a hover readout
    // where something else draws the waveform. `points`: the width
    void gather(const WaveformData &data, std::size_t pixelWidth, double points);

    // Another theme or style of the same family
    void recolour() { _painter.dropPicture(); _coloured = false; }
    void drop();

    // What the last frame drew
    bool built() const { return _built; }
    const analysis::Columns &columns() const { return _columns; }       // of the masks, both channels
    const MaskPlacement &placement() const { return _placement; }
    std::size_t maskWidth() const { return _width; }
    // Its column under x, points from the waveform's left edge; outside
    // columns().count where there is none
    std::int64_t columnAt(double x, double scale) const { return maskColumnAt(_placement, x, scale, _width); }

private:
    enum LayeredMask { kPeakFill = 0, kPeakEdge, kBody, kLayeredMasks };
    enum LaneMask { kPeak = 0, kCore };         // Simple has both, Classic the first

    bool build(const Frame &frame, const WaveformLook &look, const ZoomRange &range, std::size_t width);
    bool buildLayered(const analysis::Columns &cols, const WaveformLook &look, double scale);
    bool buildSimple(const analysis::Columns &cols, const WaveformLook &look, double scale);
    bool buildClassic(const Frame &frame, const WaveformLook &look);
    bool colour(double scale, const WaveformLook &look);
    std::vector<PictureLayer> layers(double scale, const WaveformLook &look) const;
    bool drawStretched(Canvas &canvas, const Frame &frame, const WaveformLook &look, double from, double to);

    SeekbarPainter &_painter;
    bool _built = false, _coloured = false;
    std::size_t _width = 0, _height = 0;
    Family _family = Family::Layered;
    bool _mono = false;
    int _laneCount = 0;
    // The part of the track the masks show (more than the view while it
    // follows the cursor, so it can move without rebuilding them), and the
    // view's zoom and pixel width they were built for
    ZoomRange _range;
    double _viewZoom = 1.0;
    std::size_t _viewWidth = 0;
    MaskPlacement _placement;
    analysis::Columns _columns;
    std::vector<float> _bodyTint;       // Layered: tint position per column
    std::vector<float> _lanePeak[2];    // Classic: peak per column and lane (or half in Split), for the colours
    bool _halves = false;               // Classic: L up, R down in one lane
};

JL_COMPONENT_END
