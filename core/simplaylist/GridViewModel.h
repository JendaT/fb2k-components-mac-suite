//
//  GridViewModel.h
//  foo_simplaylist_mac
//
//  The Grid style: one tile per album and, under the row of tiles, the tracks of the album that is open. GridLayout.h has
//  the places and what a point is on, GridPaintRules.h what a draw paints; here is which album is open, where the viewport
//  stays when the tiles move, and what clicks, keys and drags do. The rows are LayoutModel's with this style's settings, one
//  a track and nothing else, so a row's number is its track's.
//
//  With no albums the tracks are List's rows, and all input but drags is List's.
//

#pragma once

#include "common/Drawing.h"
#include "common/Input.h"
#include "simplaylist/GridLayout.h"
#include "simplaylist/LayoutModel.h"
#include "simplaylist/SelectionModel.h"

#include <cstdint>
#include <functional>
#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

// A line of a caption, albumFont's, on whole points. measured: TextMetrics::lineHeight.
double gridCaptionLine(double measured);
GridMetrics gridMetrics(int64_t tileSize, double rowHeight, double captionLine);
// For the detection's window, whatever the playlist in view now.
double gridPointsPerTrack(double width, const GridMetrics &metrics, double viewportHeight, double screenHeight);

// The view, as GridViewModel needs it.
class GridHost {
public:
    struct Viewport {
        double top = 0, height = 0;
    };

    virtual ~GridHost() = default;
    virtual const LayoutModel &rows() const = 0;
    virtual uint64_t generation() const = 0;  // another one after each change of the rows
    virtual double width() const = 0;         // the viewport's: the document is as wide
    virtual GridMetrics metrics() const = 0;
    virtual std::optional<Viewport> viewport() const = 0;  // none for a view that isn't in one
    virtual PressedTrackPtr trackAt(int64_t index) const = 0;

    virtual const SelectionModel &selection() const = 0;
    virtual void changeSelection(const std::function<void(SelectionModel &)> &change) = 0;
    virtual void selectionChanged() = 0;      // after the last of an input's changes: tells whoever listens
    virtual void takesPress() = 0;            // a press isn't List's: a drag may start from it

    virtual void resizeDocument() = 0;        // to the layout's height
    virtual void scrollTo(double top) = 0;    // no further than the document goes
    virtual void reveal(const Rect &item) = 0;  // scrolls as little as it takes
    virtual void redraw() = 0;
    virtual void redraw(const Rect &area) = 0;
};

class GridViewModel {
public:
    // Built again only if the rows, the width, the metrics or the open album are others than the last time. The reference
    // holds until then.
    const GridLayout &layout(const GridHost &host);

    // --- The viewport ---
    // What is in view, to come back to after a change: the place anchorApplied noted while nothing has moved since, else
    // the first item below the viewport's top.
    std::optional<GridAnchor> anchor(const GridHost &host);
    // The view has scrolled there, or as near as it goes.
    void anchorApplied(const GridHost &host, int64_t index, double offset);
    // Around a change of the viewport's width and the document's size after it. They nest: a scroll bar may come or go inside.
    // width() may give the new width already, but nothing may have asked for layout() since it does, a draw or a hit test
    // included: the place to come back to is read from the layout of the width before.
    void widthWillChange(const GridHost &host);
    void widthChanged(GridHost &host);
    bool widthChanging() const { return m_widthDepth > 0; }
    // Another style is shown by the time a change ends: nothing is scrolled then.
    void dropWidthAnchor() { m_widthAnchor.reset(); }

    // --- Changes of the playlist ---
    // The rows are new: an album stays open while one that is detected starts at its track. In any style.
    void rowsChanged(const GridHost &host);
    // Tracks may have come, gone or moved, before the rows say so. The selection has dropped its press already if it did.
    void tracksMayHaveChanged(const GridHost &host);
    void otherPlaylist();   // closes the open album
    void letGoOfTracks();   // at quit, and of what was pressed. An album stays open until the rows change

    // --- The open album ---
    int64_t openStart() const { return m_openStart; }  // its first track, -1 for none
    void toggle(GridHost &host, int64_t group);
    // Whether the focus is on the album's tile, not on its first track's row below.
    bool focusOnTile(const GridLayout &grid, int64_t focus) const;

    // --- Input. False, or nothing: List's to handle. Points are the document's: the viewport's top is added already ---
    bool press(GridHost &host, const PointerInput &input);
    // moved: how far from the press, in the window, so that a scroll in between doesn't count. dragging: a drag of tracks is on.
    void release(GridHost &host, int clicks, Point moved, bool dragging);
    // The track a menu opens on, for the selection as it is then.
    std::optional<int64_t> menuPress(GridHost &host, Point at);
    bool key(GridHost &host, const KeyInput &input);

    // --- A drag over the view ---
    // The row to insert before, the row count for the end. at: in the document. shown: a caret is on screen, and moves.
    int64_t drag(GridHost &host, Point at, double scale, bool shown);
    const Rect &caret() const { return m_caret; }  // to fill with dropFill, over everything. Empty before any drag
    Rect caretArea() const;                        // to redraw for it

private:
    struct Hint {
        GridAnchor anchor;
        double top = 0, width = 0, itemTop = 0;
        int64_t openGroup = -1;
        PressedTrackPtr track;
    };
    struct WidthAnchor {
        GridAnchor anchor;
        int64_t columns = 0;
        bool fromHint = false;
    };

    int64_t groupStartingAt(const GridHost &host, int64_t start) const;
    bool hintHolds(const GridLayout &grid, double top) const;
    void open(GridHost &host, int64_t group, int64_t keptGroup);
    void selectGroup(GridHost &host, IndexRange tracks, bool command, bool shift);

    std::optional<GridLayout> m_layout;
    struct BuiltFrom {
        uint64_t generation = 0;
        double width = 0;
        GridMetrics metrics;
        int64_t openStart = -1;
        bool operator==(const BuiltFrom &) const = default;
    } m_builtFrom;

    int64_t m_openStart = -1;
    PressedTrackPtr m_openTrack;  // what the rows' next change knows the album by
    // An album's first track, -1 for none. A plain press on its tile, which the release makes a click; and the tile that the
    // last click opened or closed: a second click goes there, wherever it has moved.
    int64_t m_pressedTile = -1, m_toggledTile = -1;
    bool m_pressKeptSelection = false;
    bool m_focusOnTile = true;    // counts only at the open album's first track
    std::optional<Hint> m_hint;
    int m_widthDepth = 0;
    std::optional<WidthAnchor> m_widthAnchor;
    Rect m_caret;
};

JL_COMPONENT_END
