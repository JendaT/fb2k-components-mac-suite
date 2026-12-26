//
//  RowPaintPlan.h
//  foo_simplaylist_mac
//
//  Everything a draw of List, Rows or Grid paints: where, in which order, in which fonts and colours. Whoever paints it
//  decides nothing more, and brings the covers and the texts, by the track or the group they are named with here.
//
//  RowPaintPlan's members are painted in their order, one after another, and so are a row's. The sizes of texts that only
//  the painter can measure go into the functions of ListPaintRules.h that a member names. HeadingText.h has the runs of a
//  heading.
//
//  Points of the document. Only what the dirty part meets is in a plan, and all of that.
//

#pragma once

#include "common/Drawing.h"
#include "simplaylist/Columns.h"
#include "simplaylist/GridPaintRules.h"
#include "simplaylist/LayoutModel.h"
#include "simplaylist/LinkSession.h"
#include "simplaylist/ListGeometry.h"
#include "simplaylist/ListPaintRules.h"
#include "simplaylist/NoteLook.h"
#include "simplaylist/RowsViewModel.h"
#include "simplaylist/SelectionModel.h"

#include <cstdint>
#include <functional>
#include <optional>
#include <span>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// MARK: - What is painted

// Under the rows, over the whole band: glowing around its cover; with none beside it (Grid's open album) fading from the
// band's top, over washFade. Nothing for a cover without colours of its own.
struct PaintWash {
    int64_t group = -1, start = 0;  // start: its first track, by which its cover is asked for
    Rect band, cover;
};

struct PaintHeading {
    // Whose text: the album's (headingRuns, underlined whole if hovered), or a disc's in smallFont(500) and kSupportingInk.
    int64_t group = -1, subgroup = -1;
    bool hovered = false;
    Rect row;
    // From here on, placed by headingPlace with the text's size. None: the text goes into row, one line, cut at its end.
    std::optional<double> left;
    bool rule = false;  // headingPlace's, in Role::Separator
};

// A decoration's, placed by iconPoint with the glyph's width.
struct PaintIcon {
    Rect slot;
    size_t font = 0;
    Ink ink;
    double lineHeight = 0;  // iconPoint's textHeight; 0: the glyph's own height
};

struct PaintText {
    int place = 0;          // a shown column's number, or one of BrowserLinks.h's places
    Rect line;              // aligned in it, and cut at its end
    size_t font = 0;        // in RowPaintPlan::fonts
    Align align = Align::Left;
    Ink ink;
    std::optional<Ink> brackets;   // eachDimmedRun's runs, the mark's too
    RowMark mark = RowMark::None;  // markText goes before the text and is part of it
    bool hovered = false;          // underlined: all of it, or RowPaintPlan::hoverPart of it
};

struct PaintRow {
    int64_t row = -1, index = -1;     // index: the track, -1 for a heading or a note
    Rect box;                         // across the view
    Rect content;                     // without the group column, for what follows

    uint32_t tint = 0;                // 0xRRGGBBAA, a decoration's; 0 for none
    std::optional<Rect> line;         // over an album, in Role::Separator
    std::optional<MarkFill> match;
    std::optional<SelectionShape> selection;  // selectionLook
    std::optional<MarkFill> playing;
    std::optional<PaintHeading> heading;
    std::optional<PaintNote> note;    // alone in its row
    std::optional<PaintIcon> icon;
    std::vector<PaintText> texts;
    bool struck = false;              // through every one of them, marks included
    std::optional<Outline> current;   // find's match, in MarkColour::Find

    // With the diagnostics setting on: a small line of text in its box.
    enum class Trouble { None, Unmapped, NoTexts } trouble = Trouble::None;
    std::string troubleText;
    Rect troubleBox;
};

struct PaintCover {
    int64_t group = -1, start = 0;
    Rect box;
    bool sheen = false;    // not on a placeholder
    Rect caption;          // the album's heading under it, wrapped, centred and cut; empty for none
    bool hovered = false;  // the caption, underlined
};

struct RowPaintPlan {
    DisplayStyle style = kDisplayStyleList;
    bool noTracks = false;                 // kEmptyListText alone, by centredText
    std::vector<Font> fonts;               // the rows'
    std::optional<text::Match> hoverPart;  // bytes of the hovered text, without its mark

    std::vector<Rect> columnFills;         // in Role::Background, as the draw's whole rect before everything
    std::vector<PaintWash> washes;
    // Grid: every tile's cover, then each tile's rings, badge and caption. tileSheen: the covers', not on a placeholder.
    std::vector<GridTile> tiles;
    bool tileSheen = false;
    // Grid's open album: its fill, unless on glass; its wash; its pointer; its heading, List's.
    std::optional<GridBlock> block;
    bool blockFill = false;
    std::optional<PaintWash> blockWash;
    std::optional<PaintHeading> blockHeading;
    std::vector<PaintRow> rows;
    std::vector<PaintCover> covers;        // Rows has one for each track, those of an album one after another
    std::optional<Outline> focus;          // on a row or a tile, in focusInk
    Ink focusInk;
    std::vector<PaintNote> notesOver;      // sticky notes that lie over tracks, the last on top
    std::optional<Rect> dropMark;          // dropFill
};

// MARK: - What it is made of

// The view as it is now.
struct PaintState {
    DisplayStyle style = kDisplayStyleList;
    ListMetrics metrics;
    int64_t displaySize = 1, queueStyle = 0, gridTile = 1;
    bool glass = false;           // nothing of the view's own behind the rows
    bool glassFinish = false;
    bool shading = false;         // the playing row's
    bool dimBrackets = false;
    bool diagnostics = false;
    bool decorations = false;     // a provider is there
    int64_t playing = -1, echo = -1;
    std::function<bool(IndexRange)> anyMatch;  // whether find has a match among these tracks; not set with no find
    int64_t currentMatch = -1;
    bool focused = false;         // the view has the keyboard, and no drag has just ended
    bool dragging = false;
    int64_t dropRow = -1;
    Rect caret;                   // Grid's, in place of the mark at dropRow
    bool focusOnTile = false;     // GridViewModel's answer
    std::span<const ShownNote> notes;  // those with a row, by the layout's numbers of them
    std::span<const ShownNote> notesOver;  // those that lie over a track (ShownNote::liesOver), by their tracks
    double visibleWidth = 0;      // the viewport's, which those keep to the right of
};

// Of a decoration, what the plan needs.
struct RowDecorationLook {
    uint32_t tint = 0, iconRgba = 0;
    bool icon = false;  // one that has a glyph
    bool struck = false;
};

// The view's texts and decorations, and their sizes. While a plan is made: decorations ahead first, then row by row from
// above.
class PaintSource {
public:
    virtual ~PaintSource() = default;
    virtual void prepareRows(RowSpan rows) = 0;
    virtual void prepareGroups(IndexRange groups) = 0;
    virtual RowDecorationLook decoration(int64_t index) = 0;
    virtual bool hasTexts(int64_t index) = 0;             // may work them out. False: none now, asked again at the next draw
    virtual bool hasText(int64_t index, int place) = 0;   // after hasTexts, whether that one isn't empty
    // On one line. mark: markText goes before it and counts.
    virtual double textWidth(int64_t index, int place, RowMark mark, const Font &font) = 0;
    virtual double textHeight(const Font &font) = 0;      // cellTextHeight

    // Not for a plan, but for TextPlaces.h's hit tests.
    virtual std::string text(int64_t index, int place) = 0;  // after hasTexts, without a mark
    // A heading's with all its runs, on one line, or wrapped and cut in this much room, as under a cover.
    virtual Size headingSize(int64_t group, const std::optional<Size> &room) = 0;
};

// grid: for that style alone. shown: the style's columns. visible: the viewport.
RowPaintPlan rowPaintPlan(const LayoutModel &layout, const GridLayout *grid, const SelectionModel &selection, const LinkSession &links,
                          const columns::Columns &shown, const PaintState &state, PaintSource &source, const Rect &visible,
                          const Rect &dirty);

JL_COMPONENT_END
