//
//  GridPaintRules.h
//  foo_simplaylist_mac
//
//  What a draw of the Grid style paints, where and in which colours. In this order: the covers; for each tile the selection's
//  ring, find's, the badge and the caption; the open album's block; the focus; the drop's caret. The block's tracks are List's
//  rows across the view (ListPaintRules.h), as are all tracks with no albums.
//

#pragma once

#include "common/Collections.h"
#include "common/Geometry.h"
#include "simplaylist/GridLayout.h"
#include "simplaylist/ListGeometry.h"
#include "simplaylist/ListPaintRules.h"

#include <array>
#include <cstdint>
#include <functional>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

inline Rect jlRect(const GridRect &r) { return {r.x, r.y, r.width, r.height}; }

// MARK: - Tiles

struct GridTile {
    int64_t group = -1, start = 0;      // its first track, whose cover it has
    Rect cover;
    bool estimated = false;             // nothing but the outline in place of the cover, and the rings
    bool drawsCover = false;            // or the outline: the draw meets it
    std::optional<Outline> selection;   // accent
    std::optional<Outline> match;       // findRing's colours
    bool currentMatch = false;
    enum class Badge { None, Playing, Echo } badge = Badge::None;
    std::optional<Rect> caption;        // two lines of the album's heading in albumFont, words wrapped, the second one cut
};

// An estimated album's, in Role::Separator.
Outline gridTileOutline(const Rect &cover);
// Around the cover, outside. whole: every track of the album is selected, not only some.
Outline gridSelectionRing(const Rect &cover, bool whole);
// The focus on a tile, inside its cover's edge, in focusInk(false).
Outline gridFocusRing(const Rect &cover);
inline bool gridCoverHasSheen(bool glass, double side) { return glass && side >= 200; }

// In a cover's lower left corner. Playing: a disc in the accent colour with a white triangle. Its echo: the disc black at
// kEchoDiscAlpha with a ring in the accent colour along its edge, inside it, and the triangle an outline with round corners.
struct GridBadge {
    Rect disc;
    std::array<Point, 3> triangle;
};
inline constexpr double kEchoDiscAlpha = 0.45, kEchoRingWidth = 2, kEchoTriangleWidth = 1.5;
GridBadge gridBadge(const Rect &cover);

// MARK: - The open album

struct GridBlock {
    int64_t group = -1, start = 0;
    Rect box;                                    // album colours wash all of it, from its top, with no cover beside it
    Rect fill;                                   // in Role::AlternateBackground, under the wash. Not on glass
    std::optional<std::array<Point, 3>> pointer; // up to its tile, filled in the accent colour
    std::optional<Rect> heading;                 // List's, a line after it too: headingPlace from gridHeadingLeft
    RowSpan tracks, ahead;                       // to draw, and to ask decorations for
};
inline double gridHeadingLeft(double iconGutter) { return iconGutter + 8; }

// MARK: - A draw

struct GridMarks {
    const IndexSet &selected;
    std::function<bool(IndexRange)> anyMatch;    // whether find has a match among these tracks; not set with no find
    int64_t currentMatch = -1, playing = -1, echo = -1;
};

// Cheap to make. Keeps the layout only by reference. For a layout with albums.
class GridDraw {
public:
    GridDraw(const GridLayout &grid, double scale, const Rect &dirty) : grid_(grid), scale_(scale), dirty_(dirty) {}

    // The albums whose decorations are asked for, before anything is drawn. Detected ones.
    GridGroupRange albumsAhead() const;
    std::vector<GridTile> tiles(const GridMarks &marks) const;
    std::optional<GridBlock> block() const;
    // Where the focus is: a ring on a tile's cover, or its row in the open album, with List's ring. Neither out of the draw.
    struct Focus {
        std::optional<Outline> tile;
        std::optional<Rect> row;
    };
    Focus focus(int64_t index, bool onTile) const;

private:
    Rect cover(int64_t group) const;
    GridGroupRange groups() const;

    const GridLayout &grid_;
    double scale_;
    Rect dirty_;
};

// Where a cover is drawn: on whole device pixels.
Rect gridCover(const GridLayout &grid, int64_t group, double scale);

// The drop's caret: down the gap between two tiles, or a bar across the view.
Rect gridCaret(const GridDrop &drop, double scale);

// MARK: - Asking for covers and redrawing them

// The albums wanted; nothing to say while nothing is in view.
std::optional<GridArtWindow> gridArtWanted(const GridLayout &grid, const Rect &visible, int pixels, bool albumColors);
// What a cover's arrival redraws, in whole pixels; and what is marked above and below, to draw when it comes into view.
Rect gridArtRedraw(const GridLayout &grid, const Rect &visible, double scale);
std::vector<Rect> gridArtOutside(const GridLayout &grid, const Rect &visible, Size view, double scale);

// The tracks between two heights: all of a tile's album, and the open one's rows. The next item's below if there are none.
RowSpan gridTracksBetween(const GridLayout &grid, double top, double bottom);

JL_COMPONENT_END
