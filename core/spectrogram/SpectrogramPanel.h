//
//  SpectrogramPanel.h
//
//  The panel apart from its window: the scrolling picture, the frequency axis,
//  gridlines and dB color scale drawn on top, the colours, and the readout
//  while the mouse button is held. The platform passes on sizes, settings and
//  the mouse, puts the picture's tiles on screen, and has the rest drawn.
//  Points, y up. Main thread only.
//

#pragma once

#include "common/Drawing.h"
#include "common/Input.h"
#include "spectrogram/ColumnStrip.h"
#include "spectrogram/SpectrogramLayout.h"
#include <array>
#include <memory>
#include <optional>

JL_COMPONENT_BEGIN(spectrogram)

class SpectrogramPanel {
public:
    explicit SpectrogramPanel(std::shared_ptr<TextMeasurer> text, ColumnStrip::Keep keep = ColumnStrip::Keep::Newest)
        : _text(std::move(text)), _strip(keep) {}

    // Decided by the place the panel is in, never by a stored setting. Set them before reload().
    bool fullScreen = false;            // takes the full-screen orientation setting instead of the panel's
    bool transparent = false;           // no panel background around the plot (the plot stays opaque)
    bool ignoresColourMode = false;     // the colours follow foobar2000's appearance whatever Use says

    // Reads the settings. A picture that would sit at the wrong place against the new axis goes. layout() has to follow.
    void reload(SettingsStore& store);
    // Also for each new size. `now`: host time in seconds. Lets go of the tiles that no longer fit.
    void layout(Size bounds, double columnsPerPoint, double now);
    const PanelLayout& layout() const { return _layout; }

    // Pixel rows each column must have. Held at the previous value until the size has stood still for a moment: the
    // picture there is stretches meanwhile, instead of a new tile per resize step. Ask every frame.
    int rows(double now);
    int wantedRows() const { return _wantedRows; }

    ColumnStrip& strip() { return _strip; }
    void dropPassed(double columnsPerPoint) { _strip.dropPassed(plotSize(), columnsPerPoint); }
    Rect place(const ColumnStrip::Tile& tile, double columnsPerPoint) const { return _strip.place(tile, plotSize(), columnsPerPoint); }

    // The picture's colours by level, 0xFFRRGGBB in lutSpace(), and what the not-yet-filled part shows: silence.
    const std::uint32_t* lut() const { return _lut; }
    ColourSpace lutSpace() const { return _lutSpace; }
    // The same colours as numbers of another space, clamped.
    std::array<std::uint32_t, colormap::kLutSize> lutIn(ColourSpace space) const;
    Colour floor() const { return colourForLevel(0.0); }

    // The appearance that Light or Dark pins, so that system colours match the pair; nothing: foobar2000's.
    std::optional<bool> pinnedToDark() const;
    // The margins take the panel background, not the colormap's floor: some
    // colormaps start at a strong color (Viridis: purple). Nothing: they take none.
    std::optional<Colour> background(bool hostIsDark) const;
    // What lies on the picture and beside it.
    void draw(Canvas& canvas, bool hostIsDark) const;

    // Hold the left button to read the frequency under the cursor; drag to
    // scrub. Drawn anew after Readout and FullScreen, and when drag() and
    // release() say so.
    enum class Pressed { Readout, FullScreen, Menu };
    Pressed press(const PointerInput& p);
    bool drag(Point at);
    bool release();

private:
    struct Colours { Colour background, ink, grid; };

    Size plotSize() const { return {_layout.plot.w, _layout.plot.h}; }
    double frequencyLength() const { return _settings.horizontal ? _layout.plot.w : _layout.plot.h; }
    bool isDark(bool hostIsDark) const;
    Colours colours(bool dark) const;
    Colour lutColour(std::uint32_t c) const { return {Argb{c}.rgba(), _lutSpace}; }
    Colour colourForLevel(double level) const;
    Path markAt(double along) const;
    void drawAxis(Canvas& canvas, const Colours& c) const;
    void drawLegend(Canvas& canvas, const Colours& c) const;
    void drawReadout(Canvas& canvas, const Colours& c, Point at) const;

    std::shared_ptr<TextMeasurer> _text;
    ColumnStrip _strip;
    config::Display _settings;
    std::uint32_t _lut[colormap::kLutSize] = {};
    ColourSpace _lutSpace = ColourSpace::Srgb;
    Size _bounds;
    PanelLayout _layout;
    int _rows = 0;                  // rows columns are rendered at
    int _wantedRows = 0;            // rows the current plot asks for
    double _wantedSince = 0.0;
    std::optional<Point> _held;     // the mouse, while its button is down
};

JL_COMPONENT_END
