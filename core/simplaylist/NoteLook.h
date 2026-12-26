//
//  NoteLook.h
//  foo_simplaylist_mac
//
//  A note between two tracks as List and Rows show it (docs/NOTES.md of the component): the styles and their names, how high
//  its row is, and what is painted in it. PlaylistNotes.h has where the notes stand.
//

#pragma once

#include "common/Drawing.h"
#include "simplaylist/DisplayStyle.h"
#include "simplaylist/ListPaintRules.h"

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
    bool underHeader = false, lost = false;

    bool operator==(const ShownNote &) const = default;
};

// All of its words, and why it is marked.
std::string noteToolTip(const ShownNote &note);

// MARK: - Its row

Font stickyNoteFont(int64_t displaySize);
// stickyLine: cellTextHeight of stickyNoteFont. A sticky note is three lines high whatever its words, so no text is measured
// for a row.
double noteHeight(std::string_view style, DisplayStyle in, double rowHeight, int64_t displaySize, double stickyLine);

// MARK: - What is painted

struct NoteFill {
    Rect box;
    double radius = 0;
    std::optional<MarkFill> mark;  // its colour, else ink's. Over what is there, so glass and album colours show through
    Ink ink;
};

// Yellow paper with a turned-up corner and dark words, in light and dark alike.
struct StickyPaper {
    Rect clip;                  // for the shadow, which stays in the row
    std::array<Point, 5> sheet;
    std::array<Point, 3> fold;
    Rect lines;                 // the words, wrapped, the last line there is room for cut at its end
};
inline constexpr Colour kStickyPaper{{1.0, 0.91, 0.48, 1}}, kStickyFold{{0.87, 0.74, 0.28, 1}}, kStickyInk{{0.20, 0.16, 0.05, 1}};
inline constexpr Shadow kStickyShadow{0, -1, 3, {{0, 0, 0, 0.35}}};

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
std::optional<PaintNote> notePaint(const ShownNote &note, const Rect &row, double left, int64_t displaySize);

JL_COMPONENT_END
