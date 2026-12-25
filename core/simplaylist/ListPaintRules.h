//
//  ListPaintRules.h
//  foo_simplaylist_mac
//
//  How List's texts, fills and marks look, and where they go in a row they are given: colours, fonts, corners and widths. The
//  other display styles draw most of them too. ListGeometry.h says where the rows are.
//

#pragma once

#include "common/Colour.h"
#include "common/Drawing.h"
#include "common/Geometry.h"
#include "common/UiMetrics.h"
#include "simplaylist/Columns.h"
#include "simplaylist/LayoutModel.h"

#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// A text's or a line's colour. An alpha takes the place of the role's own, where a Paint's multiplies it: the system's text
// colours are translucent already. HighlightText is the text on a selected row: selectionLook says when it isn't the role's own.
struct Ink {
    Role role = Role::Text;
    std::optional<double> alpha;
    uint32_t rgba = 0;  // 0xRRGGBBAA, a provider's, instead of the role; 0 for none

    bool operator==(const Ink &) const = default;
};

inline constexpr Ink kSupportingInk{Role::Text, 0.76, 0};
inline constexpr Ink kMetadataInk{Role::Text, 0.65, 0};

// Fonts, by the display size setting.
inline ui::SizeVariant sizeVariant(int64_t displaySize) { return static_cast<ui::SizeVariant>(displaySize); }
inline Font textFont(double size, int weight = 400) { return {.size = size, .weight = weight}; }
inline Font digitFont(double size) { return {.size = size, .weight = 400, .fixedDigits = true}; }
inline Font albumFont(int64_t displaySize) { return textFont(ui::rowFontSize(sizeVariant(displaySize)), 600); }
// A disc's header, and with a weight of 600 the title under a cover.
inline Font smallFont(int64_t displaySize, int weight) { return textFont(displaySize == 2 ? 12 : 11, weight); }

// MARK: - Cells

enum class CellFace { Row, Title, Digits };
CellFace cellFace(columns::Presentation presentation);
Font faceFont(CellFace face, int64_t displaySize);

// The height of a row's line, for cellBox and iconPoint: the Row face's, for a cell in another face too. Not the font's line height.
inline double cellTextHeight(const TextMetrics &rowFace) { return rowFace.ascent + rowFace.descent; }

enum class CellTone { Text, Supporting, Metadata, Accent };
// marked: the first cell of the playing row, or of its echo. accent: queueAccent's answer.
CellTone cellTone(columns::Presentation presentation, bool selected, bool marked, bool accent);
Ink cellInk(CellTone tone, bool selected);
// What is in brackets, with that setting on. Not for a cell in the accent colour.
Ink dimmedInk(bool selected);
// A decoration's icon in the gutter.
Ink iconInk(uint32_t rgba, bool selected);
// Its top left, on the row's line of text. textHeight: cellTextHeight.
Point iconPoint(double glyphWidth, double textHeight, const Rect &slot);
// The queue's position in the accent colour: queue style 1, a cell with a text.
bool queueAccent(columns::Kind kind, int64_t queueStyle, bool hasText);

constexpr Align cellAlign(columns::Alignment a) {
    return a == columns::Alignment::Center ? Align::Centre : a == columns::Alignment::Right ? Align::Right : Align::Left;
}
// Where a one-line text that wide is drawn in its cell, which cuts it.
Rect textBox(double textWidth, const Rect &cell, Align align);

// A one-line text as measured. cut: what is left of it with its ellipsis, for one wider than its cell; none if not even the
// ellipsis fits.
struct CutLine {
    double width = 0, ellipsis = 0;
};
struct LineWidths {
    double whole = 0;
    std::optional<CutLine> cut;
};
struct LinePart {
    double from = 0, to = 0;  // in the uncut line, from its start
};
// Where parts of the text are drawn: one that begins in the ellipsis or after it isn't seen, and is empty; the one the cell
// cuts ends at the cell's edge. None for a part the text doesn't have.
std::vector<Rect> partBoxes(std::span<const std::optional<LinePart>> parts, const LineWidths &line, const Rect &cell, Align align);

// MARK: - Headings

// A line one device pixel thick, but not more than a point.
double lineThickness(double scale);

struct HeadingPlace {
    Rect text;                 // cut at its end; the text alone may be narrower
    std::optional<Rect> rule;  // the line after it
};
// One line in its row, from left to 8 before the row's end. Nothing with no room.
std::optional<HeadingPlace> headingPlace(Size text, const Rect &row, double left, bool rule, double scale);
// The text alone, for a hit test. Empty with no room.
Rect headingBox(Size text, const Rect &row, double left);
// The same for wrapped lines under a cover, centred.
Rect captionTextBox(Size text, const Rect &lines);

// MARK: - Fills and marks

// The system's highlight with a little graphite in it, which subdues a saturated accent.
inline constexpr double kSelectionBlack = 0.13;
// A selected row, in every display style. active: the view's window is the key one, or there is none.
struct SelectionLook {
    Role fill = Role::Highlight;
    double black = kSelectionBlack;  // mixed into the fill, in sRGB
    bool plainText = false;          // HighlightText is the system's text on an inactive selection, not on an active one
};
constexpr SelectionLook selectionLook(bool active) {
    return active ? SelectionLook{} : SelectionLook{Role::InactiveHighlight, 0, true};
}

// Colours of the system that have no Role: its yellow, its colour for a match of find, its blue.
enum class MarkColour { Playing, Find, Drop };
struct MarkFill {
    MarkColour colour = MarkColour::Playing;
    double alpha = 1;       // in place of the colour's own
    bool replaces = false;  // what is below goes, the view's background too, and what is behind the view shows through

    bool operator==(const MarkFill &) const = default;
};
// The echo is the playing row's fill at this much of its alpha.
inline constexpr double kEchoStrength = 0.5;
// Under both of these are a decoration's tint and then find's fill. A selected row has its selection instead.
constexpr MarkFill playingFill(bool echo, bool albumColors) {
    return {MarkColour::Playing, echo ? ui::kNowPlayingAlpha * kEchoStrength : ui::kNowPlayingAlpha, !albumColors};
}
// A match's row. A current match has an outline too, in the same colour.
constexpr double findAlpha(bool current) { return current ? 0.55 : 0.28; }
constexpr MarkFill findFill(bool current) { return {MarkColour::Find, findAlpha(current), false}; }
constexpr MarkFill dropFill() { return {MarkColour::Drop, 1, true}; }

// Whether a selected track's fill goes on into the row delta away, which has square corners between them. selected: that
// neighbour's track is. withinGroup: only inside a group, as in Grid's open album.
bool selectionJoins(const LayoutModel &layout, int64_t row, int64_t index, int64_t delta, bool selected, bool withinGroup);

// Filled in box, clipped to it, as a rounded rectangle that reaches beyond it on the sides that join; radius 0: box itself.
struct SelectionShape {
    Rect box, rounded;
    double radius = 0;
    std::optional<Rect> shine;  // white at kShineAlpha, inside the shape
};
inline constexpr double kShineAlpha = 0.22;
std::optional<SelectionShape> selectionShape(const Rect &row, bool first, bool last, bool glass);

// A stroke along a rounded rectangle.
struct Outline {
    Rect line;
    double radius = 0, width = 1;
};
Outline findOutline(const Rect &row);                 // MarkColour::Find, opaque
Outline findRing(const Rect &cover, bool current);    // the same colour, opaque for the current one, else findAlpha(true)
Outline focusRing(const Rect &row, bool selected);
Ink focusInk(bool selected);

// MARK: - Covers

double coverRadius(double side);
struct CoverFinish {
    double radius = 0;
    double edgeWhite = 0, edgeAlpha = 0, edgeWidth = 0;  // a stroke along the edge, its outer half clipped away
    std::optional<Point> sheenEnd;                       // from white at kSheenAlpha in the corner to nothing there
};
inline constexpr double kSheenAlpha = 0.19;
CoverFinish coverFinish(const Rect &cover, double scale, bool sheen);
// Whether List's cover gets the sheen: small ones have only the edge.
inline bool coverHasSheen(bool glass, double side) { return glass && side >= 90; }

// Album colours: a square around the cover with its colours, through a round mask that is white in the middle.
Rect glowSquare(const Rect &cover);
inline constexpr int kGlowMaskSide = 64;
std::vector<uint8_t> glowMask();  // kGlowMaskSide rows of as many grey bytes
// With no cover beside the band: how far from its top the colour fades to its floor.
double washFade(double bandHeight);

// MARK: - Texts

inline constexpr const char *kEmptyListText = "Playlist is empty";
inline Font emptyListFont() { return textFont(14); }
Point centredText(Size text, const Rect &visible);

// With the diagnostics setting on: a row that is nothing, and a track without texts.
std::string unmappedRowText(const LayoutModel &layout, int64_t row);
std::string missingValuesText(int64_t index);

JL_COMPONENT_END
