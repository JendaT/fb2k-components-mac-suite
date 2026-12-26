//
//  NoteLook.h
//  foo_simplaylist_mac
//
//  A note between two tracks as List and Rows show it (docs/NOTES.md of the component): the styles and their names, how high
//  its row is, where a sticky note's paper and the parts of it are, and what is painted. PlaylistNotes.h has where the notes
//  stand, NotePapers.h where the papers are in a list.
//

#pragma once

#include "common/Drawing.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/ListPaintRules.h"
#include "simplaylist/PlaylistNotes.h"

#include <array>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// name: what the note keeps. One that isn't here, from a later version, looks plain.
struct NoteStyle {
    const char *name, *title;
};
std::span<const NoteStyle> noteStyles();  // the first is a new note's

// A note of the playlist on screen, as PlaylistNotes.h's Note.
struct ShownNote {
    uint64_t id = 0;
    std::string words, style;
    int64_t at = 0;
    bool underHeader = false, over = false, lost = false;
    NoteLook look;                 // a sticky note's

    bool isSticky() const { return style == kStickyStyle; }
    // Over its track, where there is one, and in no row.
    bool liesOver(int64_t tracks) const { return over && isSticky() && at < tracks; }
    bool operator==(const ShownNote &) const = default;
};

// All of its words, and why it is marked.
std::string noteToolTip(const ShownNote &note);

// MARK: - Its row

Font stickyNoteFont(int64_t displaySize);
// stickyLine, here and below: cellTextHeight of stickyNoteFont. A sticky note is as high as its lines whatever its words, so no
// text is measured for a row. Folded away it is one of the other notes' rows.
double noteHeight(const ShownNote &note, DisplayStyle in, double rowHeight, int64_t displaySize, double stickyLine);

// MARK: - A sticky note's paper

double stickyLineHeight(double stickyLine);
// In its own row, from left on; a narrow panel narrows it. Empty with no room.
Rect stickyPaperInRow(const Rect &row, double left, const NoteLook &look);
// Over a track: against the right of the panel, from the track's top down over what follows, or up from the bottom of the
// list. place: how many others lie over the track before it. Empty with no room.
Rect stickyPaperOver(const Rect &track, double left, double right, double bottom, const NoteLook &look, double stickyLine, int place);
// The turned-up corner, which resizes: the one away from the edge the paper is held at.
Rect stickyCorner(const Rect &paper, bool over);
Rect stickyButton(const Rect &paper);

enum class NotePart { Beside, Body, Button, Corner };
// All of a paper that is folded away is its button, which brings it back.
NotePart stickyPartAt(const Rect &paper, const NoteLook &look, bool over, Point at);

// MARK: - What is painted

struct NoteFill {
    Rect box;
    double radius = 0;
    std::optional<MarkFill> mark;  // its colour, else ink's. Over what is there, so glass and album colours show through
    Ink ink;
};

// Yellow paper with a turned-up corner and dark words, in light and dark alike. In this order.
struct StickyPaper {
    std::optional<Rect> clip;                  // for the shadow, which stays in the note's own row
    Shadow shadow;
    std::array<Point, 6> sheet;
    std::vector<Rect> writing;                 // over a track and folded away it is a tag with these lines, and nothing more
    std::optional<std::array<Point, 3>> fold;
    std::vector<std::array<Point, 2>> sign;    // a minus that folds it away, a plus that brings it back: one path, kStickySignWidth wide
    Rect lines;                                // the words, wrapped, the last line there is room for cut at its end
};
inline constexpr Colour kStickyPaper{{1.0, 0.91, 0.48, 1}}, kStickyFold{{0.87, 0.74, 0.28, 1}}, kStickyInk{{0.20, 0.16, 0.05, 1}};
inline constexpr Colour kStickyPale{{0.20, 0.16, 0.05, 0.55}};   // the writing and the sign
inline constexpr double kStickySignWidth = 1.2;

struct PaintNote {
    std::string mark, words;    // one text, the mark first
    Font font;
    Ink markInk, ink;           // of one line. A sticky note's are kStickyInk
    // One line: the fills, then the text placed by headingPlace in row from left on.
    std::vector<NoteFill> fills;
    Rect row;
    double left = 0;
    bool rule = false;
    std::optional<StickyPaper> sticky;  // in place of all that
};
// From left to the end of the row. None with no room.
std::optional<PaintNote> notePaint(const ShownNote &note, const Rect &row, double left, int64_t displaySize, double stickyLine);
// None on an empty paper.
std::optional<PaintNote> stickyPaint(const ShownNote &note, const Rect &paper, bool over, int64_t displaySize, double stickyLine);

JL_COMPONENT_END
