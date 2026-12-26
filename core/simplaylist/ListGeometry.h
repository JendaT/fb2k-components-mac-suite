//
//  ListGeometry.h
//  foo_simplaylist_mac
//
//  Where List's things are in the view: the group column on the left with a cover per group, a gutter for decoration icons, and
//  the columns; and where to scroll. LayoutModel.h has the rows' heights, ListPaintRules.h what is drawn in them. In points
//  from the document's top left, y down. Rows' track rows use it too, with no group column.
//

#pragma once

#include "common/Geometry.h"
#include "simplaylist/ArtColumnMarks.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/LayoutModel.h"
#include "simplaylist/ScrollAnchor.h"
#include "simplaylist/SimPlaylistSettings.h"

#include <cstdint>
#include <optional>
#include <span>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// A cover is never smaller, however short its group.
inline constexpr double kMinArtSide = 32;

// What the settings make of the rows. A layout derived from the same settings goes with them.
struct RowMetrics {
    double rowHeight = 22, headerHeight = 28, albumInset = 0;
    int64_t headerStyle = 0;
    int64_t spacingRows = 0;  // of the empty rows after a group, those that part it from the next
};
RowMetrics rowMetrics(const SimPlaylistSettings &settings);
void setRowMetrics(LayoutModel &layout, const RowMetrics &metrics);

// What a cover is drawn at unless its group is too short, in any display style.
double configuredArtSide(DisplayStyle style, int64_t headerStyle, double artSize, double rowHeight, int64_t displaySize, int64_t gridTile);

// The view's own numbers.
struct ListMetrics {
    double groupWidth = 0, gutter = 0;
    Size view;                 // the document's size on screen, at least the visible part's
    double scale = 1;          // device pixels per point
    double artSide = 0;        // configuredArtSide
    int64_t spacingRows = 0;   // RowMetrics'
    bool albumColors = false;  // a cover brings a wash across the view
};

struct RowSpan {
    int64_t first = 0, last = -1;  // both in it; none if last is before first

    bool operator==(const RowSpan &) const = default;
};

struct ArtPlace {
    double top = 0, height = 0;  // the group's, without the empty space under it
    double artBottom = 0;        // before the move to whole pixels, for what is drawn under the cover
    Rect art;
};

// The groups whose covers a view wants: those in view, and as far as a screen away. Detected ones only.
struct ArtWanted {
    IndexRange groups, visible;
};

// A square for a cover: on whole device pixels, and a whole number of them on a side, so one decoded to that size isn't
// resampled.
Rect artBox(double x, double y, double side, double scale);

// Cheap to make, for one question or one draw. Keeps the layout only by reference.
class ListGeometry {
public:
    ListGeometry(const LayoutModel &layout, const ListMetrics &metrics) : layout_(layout), m_(metrics) {}

    // --- Rows and columns ---
    Size contentSize(std::span<const double> columnWidths) const;
    Rect rowBox(int64_t row) const;               // the view's width; empty for no such row
    Rect besideGroups(const Rect &row) const;     // without the group column: what fills and marks cover
    Rect iconSlot(const Rect &row) const;         // the gutter's part
    Rect diagnosticBox(const Rect &row) const;
    double columnsLeft() const { return m_.groupWidth + m_.gutter; }
    double columnX(std::span<const double> widths, size_t column) const;
    int64_t columnAt(std::span<const double> widths, double x) const;  // -1 for none; the right edge is the next one's
    // A cell's line of text, centred in the row. textHeight: cellTextHeight, whatever the cell's own font.
    static Rect cellBox(const Rect &row, double columnX, double columnWidth, double textHeight);

    // --- What a draw covers ---
    RowSpan rowsIn(double top, double bottom) const;     // rows there; outside them, up to that end
    RowSpan withOverscan(RowSpan rows) const;            // whose decorations are asked for ahead
    IndexRange groupsBetween(double top, double bottom) const;
    IndexRange detectedGroupsOf(RowSpan rows) const;     // that have a cover beside them
    bool hasGroupColumn() const { return m_.groupWidth > 0 && !layout_.groupStarts().empty(); }
    // A draw no wider than the group column needs no rows, but for the headings that are in it.
    bool drawsRow(int64_t row, const Rect &dirty) const;
    // The group column's background, but for the headings in it.
    std::vector<Rect> groupColumnFills(RowSpan rows, const Rect &visible, const Rect &dirty) const;

    // --- Headings ---
    double headingLeft(int64_t group) const;
    Rect headingRow(const Rect &headerRow) const;        // without the space above it
    bool headingHasRule() const { return layout_.headerDisplayStyle() != 2; }
    bool headingUnderCover() const { return layout_.headerDisplayStyle() == 3; }
    std::optional<Rect> divider(int64_t group, const Rect &headerRow) const;   // the line above a group
    Rect captionBox(const ArtPlace &place) const;        // the lines under a cover; empty with no room
    double subgroupLeft() const { return columnsLeft() + 24; }

    // --- Covers ---
    double largestArt() const { return std::max(m_.artSide, kMinArtSide); }
    int artPixels() const { return art::artDecodePixels(largestArt(), m_.scale); }
    double albumGap(int64_t group) const;                // the empty rows after a group that no wash covers
    ArtPlace artPlace(int64_t group) const;
    Rect washBand(int64_t group) const;
    std::optional<ArtWanted> artWanted(const Rect &visible) const;  // nothing to say while nothing is in view
    // What a cover's arrival redraws, and what is marked outside the view so that it draws when it comes back.
    Rect artRedraw(const Rect &visible) const;
    art::ArtColumnOutside artOutside(const Rect &visible) const;
    // The same for album colours, whatever the display style.
    Rect washRedraw(const Rect &visible) const;
    art::ArtColumnOutside washOutside(const Rect &visible) const;

    // --- The drop mark, above that row, or under the last ---
    Rect dropMark(int64_t row) const;
    Rect dropMarkArea(int64_t row) const;                // what to redraw for it

    // --- The viewport ---
    // The first track in view and how far the view's top is below its row: less than 0 with a heading above it in view.
    std::optional<ScrollAnchor> anchorAt(double top) const;

private:
    double dropY(int64_t row) const;

    const LayoutModel &layout_;
    ListMetrics m_;
};

// Where the view's top goes, for a row or a tile in any display style.
double clampedTop(double top, double contentHeight, double viewHeight);
double centringTop(const Rect &item, double viewHeight);
// Nothing if all of it is in view already. The first goes no further than it takes, the second to the middle.
std::optional<double> nearestTop(const Rect &item, const Rect &visible);
std::optional<double> revealingTop(const Rect &item, const Rect &visible);

JL_COMPONENT_END
