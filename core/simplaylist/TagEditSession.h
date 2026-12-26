//
//  TagEditSession.h
//  foo_simplaylist_mac
//
//  Editing a tag in its place in List and Rows: which text a press is on, whose tag is asked for, and where the field goes.
//  LinkSession.h has the wait of the click. TagEditRules.h has the rules, docs/TAG_EDITING.md the whole way.
//
//  Only a click on the track that was the one selected before the press edits, in a view that had the focus. The field ends
//  in the host: Return saves, leaving it saves, Escape doesn't.
//

#pragma once

#include "common/Drawing.h"
#include "simplaylist/Columns.h"
#include "simplaylist/ListInput.h"

#include <cstdint>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)

// A text of a track's row: a shown column's number, or one of BrowserLinks.h's places.
struct TextPlace {
    int64_t index = -1;
    int place = -1;

    explicit operator bool() const { return index >= 0; }
    bool operator==(const TextPlace &) const = default;
};

// Where that text is. cell: the line across all the width it may take, empty with no such row or no room. text: what is
// drawn in it, a mark before it included, empty for none. value: the column's, without the mark.
struct TextCellPlace {
    Rect cell, text;
    Align align = Align::Left;
    std::string value;
};

// TextPlaces.h has columnAt and textAt.
class TextHost : public ListHost {
public:
    virtual Size documentSize() const = 0;
    virtual columns::Columns shownColumns() const = 0;               // the style's
    virtual int64_t columnAt(Point at, int64_t index) const = 0;     // -1 for none; in Rows for its title and artist too
    virtual TextCellPlace textAt(const TextPlace &place) const = 0;
    // Answers later or at once, with LinkSession::tagCame.
    virtual void askForTag(const std::string &columnId, const std::string &pattern, int64_t index, uint64_t serial) = 0;
};

struct TagEditSession {
    // The press in progress, if it is on a text that has a tag.
    TextPlace pressed;
    unsigned pressModifiers = 0;
    bool wasOnlySelected = false;
    // The text whose click waits or whose tag is asked for, and its track, to know it again.
    TextPlace asked;
    PressedTrackPtr track;
    bool preparing = false;  // the host has been asked
    uint64_t serial = 0;     // an answer to an older question is dropped
    // The open field's.
    TextPlace place;
    double offsetInRow = 0;

    struct Column {
        std::string id, pattern;
    };
    static std::optional<Column> columnOf(const TextHost &host, const TextPlace &place);
    // At least 24 points wide, so that a lone "?" can be hit. In Rows a column without a text takes the click all over, as
    // nothing else shows where a tag could be added.
    static TextPlace placeAt(const TextHost &host, Point at);

    // Before the press selects. focuses: the view gets the focus by it.
    void press(const TextHost &host, Point at, unsigned modifiers, bool focuses);
    void dropPressed();

    void waitBegins(const TextHost &host, const TextPlace &text);
    void dropAsked();

    bool open() const { return (bool)place; }
    void opened(const TextPlace &text) { place = text; }
    void closed() { place = {}; }
    // The field's frame, its text over the cell's and its border in the margin. now: its frame, kept but for the height above
    // the page while the cell can't be told, as in a row without texts yet. None: the row is gone, and the field goes too.
    std::optional<Rect> frame(const TextHost &host, const Rect &now);
};

// The same columns, by id and pattern, whatever their widths: a text keeps its place among them.
bool sameTexts(const columns::Columns &a, const columns::Columns &b);

JL_COMPONENT_END
