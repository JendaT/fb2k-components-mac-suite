//
//  RowsViewModel.h
//  foo_simplaylist_mac
//
//  The Rows style: tall rows, each with its album's cover on the left, the title over the artist, and columns on the right
//  (RowsBand.h); a light one-line heading over an album, or none. It has no rows of its own: LayoutModel, with this style's
//  heights (DisplayStyle.h) and no disc headers or empty rows, says where they are and what a click or a key means, as in List.
//  Here is what is drawn in them and where. Fills, marks, outlines, a cover's finish and the washes are ListPaintRules.h's.
//

#pragma once

#include "common/Drawing.h"
#include "simplaylist/Columns.h"
#include "simplaylist/ListGeometry.h"
#include "simplaylist/ListPaintRules.h"
#include "simplaylist/RowsBand.h"

#include <cstdint>
#include <optional>
#include <span>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// MARK: - A track's texts

enum class RowsFace { Title, Artist, Digits };
Font rowsFont(RowsFace face, int64_t displaySize);
inline Font rowsIconFont(int64_t displaySize) { return faceFont(CellFace::Row, displaySize); }
// Digits of one width for lengths, numbers and whatever lines up on the right.
RowsFace rowsColumnFace(columns::Presentation presentation, columns::Alignment alignment);
// Every line is cut at its end. What is in the title's brackets is in dimmedInk with that setting on, an icon in iconInk.
Ink rowsInk(RowsFace face, bool selected);

// The mark before a track's title. It is part of the text: a strikethrough and an underline go through it too.
enum class RowMark { None, Playing, Echo };
RowMark rowMark(int64_t index, int64_t playing, int64_t echo);  // the playing row isn't its echo
const char *markText(RowMark mark);

// Heights of a line, cellTextHeight of each face.
struct RowsLineHeights {
    double title = 0, artist = 0, digits = 0;

    double of(RowsFace face) const { return face == RowsFace::Title ? title : face == RowsFace::Artist ? artist : digits; }
};

struct RowsColumn {
    RowsFace face = RowsFace::Artist;
    Align align = Align::Left;
    bool accent = false;  // in the accent colour, unless its row is selected
};

// Where a track's texts go. Boxes of lines, in which a text is aligned and cut.
struct RowsTrack {
    struct Cell {
        size_t column = 0;  // among the shown ones
        Rect line;
    };
    std::vector<Cell> columns;  // left to right, without those that a narrow view has no room for
    std::optional<Rect> icon;   // a decoration's, centred in it with iconPoint; none with no room
    Rect title, artist;         // both empty with no room; the artist's without one, and the title is then in the row's middle
};

// The same for every row of a draw.
class RowsTracks {
public:
    // Rows start their texts at textLeft and end at right. icons: a provider of row icons is there.
    RowsTracks(double textLeft, double right, bool icons, const columns::Columns &shown, int64_t queueStyle,
               const RowsLineHeights &heights);

    double textLeft() const { return textLeft_; }
    std::span<const RowsColumn> columns() const { return columns_; }
    // The columns are Duration alone, which takes the width of its text: place and columnAt need that, 0 for no text.
    bool sizedToText() const { return sizedToText_; }
    RowsTrack place(const Rect &row, bool hasArtist, double durationWidth = 0) const;
    int64_t columnAt(const Rect &row, double x, double durationWidth = 0) const;  // -1 for the title, the artist and the gaps
    int64_t columnsShown() const;

private:
    rows::Band band(const Rect &row, double durationWidth) const;

    double textLeft_;
    bool icons_;
    bool sizedToText_;
    RowsLineHeights heights_;
    std::vector<RowsColumn> columns_;
    rows::Band band_;  // every row's, unless it goes by the text
};

// MARK: - The view

struct RowsMetrics {
    int64_t displaySize = 1;
    Size view;                 // the document's size on screen, at least the visible part's
    double scale = 1;          // device pixels per point
    bool albumColors = false;  // a cover brings a wash across the view
};

// Cheap to make, for one question or one draw. Keeps the layout only by reference.
class RowsViewModel {
public:
    RowsViewModel(const LayoutModel &layout, const RowsMetrics &metrics);

    // Rows, spans of them and the viewport are List's, with no group column.
    const ListGeometry &list() const { return list_; }
    bool grouped() const { return !layout_.groupStarts().empty(); }
    double textLeft() const;

    // --- Covers: in each track's row of a detected album, over the row's fills ---
    double artSide() const { return rowsArtSide(m_.displaySize); }
    double coverColumn() const { return artSide() + 2 * art::kArtColumnGap; }  // the width that covers keep to themselves
    Rect coverBox(const Rect &row) const;
    // A draw of the covers' column alone, as after a cover's arrival, needs no texts and no rules.
    bool onlyCovers(const Rect &dirty) const;
    // Album colours: under everything else, across the view from the album's heading to its last track, glowing around the
    // cover in its first row. None for an estimated album.
    struct Wash {
        Rect band, cover;
    };
    std::optional<Wash> wash(int64_t group) const;
    IndexRange groupsOf(RowSpan rows) const;  // estimated ones too

    // --- Between albums ---
    bool hasHeading(int64_t group) const;     // a row of its own, with a text
    Rect headingLine(const Rect &row, double textHeight) const;  // in albumFont, cut at its end. textHeight: cellTextHeight
    std::optional<Rect> headingRule(const Rect &row) const;      // along its top, but not the document's
    // Without headings, over an album's first track: in Role::Separator as the other, under find's fill.
    std::optional<Rect> albumRule(int64_t row, bool selected) const;

    // --- Asking for covers and redrawing them ---
    std::optional<ArtWanted> artWanted(const Rect &visible) const;  // nothing to say while nothing is in view
    Rect artRedraw(const Rect &visible) const;
    art::ArtColumnOutside artOutside(const Rect &visible) const;
    // Of each detected album with rows in view, the first cover that reaches below the view's top. It may be out of view.
    struct Cover {
        int64_t group = -1;
        Rect box;
    };
    std::vector<Cover> firstCovers(const Rect &visible) const;

private:
    const LayoutModel &layout_;
    RowsMetrics m_;
    ListGeometry list_;
};

JL_COMPONENT_END
