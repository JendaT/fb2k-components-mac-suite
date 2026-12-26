//
//  OverlayModel.h
//  foo_wave_seekbar_mac
//
//  Everything drawn around and over the waveform: guides, scales, the cursor
//  with its time, phrase and clip markers, the loop, the summary badge, the
//  hover readout and the bottom bar; its menus, and what accessibility says.
//  Drawn on a Canvas with y up.
//

#pragma once

#include "common/Input.h"
#include "common/Log.h"
#include "wave_seekbar/ColumnAggregator.h"
#include "wave_seekbar/PhraseMarkers.h"
#include "wave_seekbar/SeekbarLayout.h"
#include "wave_seekbar/SeekbarPainter.h"
#include "wave_seekbar/ThemeTokens.h"
#include "wave_seekbar/WaveformData.h"
#include "wave_seekbar/ZoomRange.h"

#include <optional>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(wave_seekbar)
namespace overlay {

// Where and on what one frame is drawn
struct Frame {
    Canvas &canvas;
    TextSizes &sizes;
    const theme::Tokens &tokens;
    Rect bounds;            // the view
    Rect wave;              // the waveform
    Rect cursor;            // the waveform with its margins
    double scale = 1.0;     // pixels per point
    ZoomRange zoom;
    double duration = 0.0;  // seconds

    double text(double points) const { return points * sizes.scale(); }
    double across(double seconds) const { return zoom.acrossOf(seconds / duration); }
};

// One line of text in several colours
struct TextRun {
    std::string text;
    std::uint32_t rgb = 0;
};
using TextLine = std::vector<TextRun>;

// Behind the waveform. Layered: each lane's centre line and, with `full`, the
// -12 / -24 dB lines on both sides of it. Simple: each lane's centre line.
// Classic: none.
void drawGuides(const Frame &f, int style, int lanes, bool full);
void drawPlaceholder(const Frame &f, TextMeasurer &text, bool analyzing);
// Strip under the waveform, `height` high: border, major ticks with m:ss
// labels, minor ticks at a quarter of the major interval
void drawRuler(const Frame &f, double height);
// Gutter on the waveform's right. Layered: per lane 0 / -12 / -24 / -inf
// mirrored, with the unit. Simple and Classic: per lane 0 / -6 / -inf / -6
// (-6 dB = half amplitude). L / R beside stereo lanes, or in `split` halves.
void drawLevelScale(const Frame &f, int style, int lanes, bool split);
// 2 x 5 pt ticks on the top edge, one per clip run (one per pixel at most)
void drawClipMarkers(const Frame &f, const WaveformData &data, double opacity, SeekbarPainter &painter);
void drawLoop(const Frame &f, const BeatLoop &loop);

// The cursor's place at a position of the track; none when zoomed in on
// another part
std::optional<double> cursorX(const ZoomRange &zoom, double scale, const Rect &cursor, double position);
inline std::optional<double> cursorX(const Frame &f, double position) { return cursorX(f.zoom, f.scale, f.cursor, position); }
void drawCursorLine(const Frame &f, double x);
// Where the chip for `text` goes beside a line at x, at the top of `cursor`
// (left of the line towards the right edge); none in a view too short for it
std::optional<Rect> chipRect(TextSizes &sizes, const Rect &cursor, const std::string &text, double x);
void drawChip(const Frame &f, const std::string &text, double x);
// Where a click would go with Snap on: a line at the beat closest to the
// mouse (at any zoom; zoomed out the beats are a few points apart) and its
// time in the cursor's chip
void drawSnapLine(const Frame &f, double beat);

// A hairline at every phrase start, coloured by how well the beats sit on
// the grid there: quiet when locked, a warning tick when drifting, an alert
// tick when broken, dashed and dim without pulse, and a triangle on the top
// edge where a new grid begins. On the master grid, or following each new
// grid (its own tempo and phrase count). Thinned to keep them
// kMinPhraseSpacing apart; neutral when colours are off or the tempo is
// uncertain.
class PhraseLayer {
public:
    void configure(bool shown, int beats, bool breakColours, bool followGrid);
    void setGrid(const PhraseGrid *grid);
    void draw(const Frame &f, Log &log);
    // About the marker at x (within 4 pt), for the readout; empty when none
    TextLine lineAt(double x) const;
    // For the summary: the grid and how much of it holds; empty without markers
    TextLine summary() const;
    int beatsAsked() const { return _beats; }
    int beatsDrawn() const { return _beatsDrawn; }

private:
    bool neutral() const;

    bool _shown = false;
    int _beats = 0;
    bool _breakColours = false, _followGrid = false;
    const PhraseGrid *_grid = nullptr;
    std::vector<PhraseMarker> _markers;     // of the grid _markersFor, _beatsDrawn apart
    const PhraseGrid *_markersFor = nullptr;
    int _beatsDrawn = 0;
    std::vector<std::pair<double, std::size_t>> _hits;      // x in the last frame, index into _markers
    int _noneLogged = 0;                    // why none are drawn, as last noted
};

// A line of text in a badge; its box ends left of `right`
void drawSummary(const Frame &f, const LoudnessSummary &summary, const TextLine &grid, double right,
                 SeekbarPainter &painter);
void drawZoomButton(const Frame &f, const Rect &box, bool hot);

struct Readout {
    double mouseX = 0.0;
    const analysis::Columns *columns = nullptr;
    std::int64_t column = 0;    // under the mouse; outside the columns beyond the track's ends
    int position = 0;           // settings::ReadoutPosition
    bool overBadges = false;    // at the bottom right it sits above their row
    TextLine phrase;
    int phraseBeats = 0;        // thinned to this many, 0: as asked
};
// Dashed line at the mouse, and the readout for its column
void drawReadout(const Frame &f, const Readout &readout, SeekbarPainter &painter);

struct BarState {
    std::optional<Point> mouse;     // over the view
    bool menuOpen = false;
    bool looping = false, snapping = false;
};
void drawBar(const Frame &f, const Bar &bar, const BarState &state, SeekbarPainter &painter);

// The cog's menu: the controls, and how a zoomed view follows the cursor.
// An item's id is its settings::ControlsMode, or kFollowItems + its
// settings::FollowMode.
inline constexpr int kFollowItems = 100;
std::vector<MenuItem> controlsMenu(int controlsMode, bool haveBeatGrids, int followMode, bool zoomEnabled);
// The size for the jumps and the loop; the id is the number of beats
std::vector<MenuItem> sizeMenu(int beats);

// "12 of 60 seconds"
std::string spokenPosition(double position, double duration);

}  // namespace overlay
JL_COMPONENT_END
