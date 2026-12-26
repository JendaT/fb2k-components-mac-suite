//
//  LinkSession.h
//  foo_simplaylist_mac
//
//  The artist, album, date, genre and BPM links in List and Rows, and the wait of a click on a link or on a text whose tag
//  can be edited (TagEditSession.h). BrowserLinks.h has the rules, docs/TAG_EDITING.md the way of an edit.
//
//  - The link under the mouse is underlined and brings the pointing hand. Each move asks first whether links lead anywhere
//    now, and whether a press there would come to the view.
//  - What a group's heading leads to takes a look at all its tracks. So it is asked for once a group and from a move of the
//    mouse alone: after a scroll or a change of the rows, one turn later.
//  - A cell has a link for each genre it shows. The comma between two is the nearer one's.
//  - A click waits until no second one can make it a double click, which plays the track. Meanwhile any press, any key, a
//    modifier going down or a scroll ends it.
//
//  What a view tells it, beside what ListInput.h's order has:
//  - Each move and entry of the mouse (mouse), its going away (mouseGone), and the document moving under it (viewportMoved).
//  - The wheel (sawWheel) before anything scrolls; while watchInput is on, the whole app's presses, keys and modifiers
//    (sawEvent), and its own view's at all times.
//  - cancel, when the view loses the focus, leaves its window or is hidden, when the display style, the display size or the
//    rows' height changes, and when its owner says so, as another playlist is shown. mouseGone too when it leaves its window
//    or is hidden.
//  - offeredChanged, layoutReloaded, textsChanged and tracksMayHaveChanged. With the last goes the press (dropPressed).
//
//  Points of the mouse are in the window, which doesn't scroll: the host says where in the document they are now.
//

#pragma once

#include "common/Drawing.h"
#include "common/Text.h"
#include "simplaylist/BrowserLinks.h"
#include "simplaylist/ListInput.h"
#include "simplaylist/TagEditRules.h"
#include "simplaylist/TagEditSession.h"

#include <cstdint>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

class LinkHost : public TextHost {
public:
    virtual bool linksOffered() const = 0;
    virtual bool showsBrowser() const = 0;         // whose headings link too
    virtual TagEdit::LinkClick linkClick() const = 0;
    virtual bool dragging() const = 0;             // tracks from this view
    virtual uint64_t generation() const = 0;       // another one after each change of the rows

    virtual Point toDocument(Point inWindow) const = 0;
    virtual bool isHitAt(Point inWindow) const = 0;  // no other view is over it
    virtual Point mouseNow(Point last) const = 0;    // last: if the host can't tell

    // Where parts of that text's value are drawn, empty for one out of sight: partBoxes (ListPaintRules.h) of what the host
    // measures in TextPlaces.h's place, a mark before the value included.
    virtual std::vector<Rect> partsAt(const TextPlace &place, const std::string &value, const std::vector<text::Match> &parts) const = 0;
    virtual bool isUnderNote(Point at) const = 0;       // a note lies over the rows there (NotePapers.h); at in the document
    virtual Rect headingBox(int64_t group) const = 0;   // TextPlaces.h's; empty for a group without a heading

    // --- What the panel knows ---
    virtual bool linksLive() = 0;
    virtual std::string linkKey(BrowserLinks::LinkKind kind, int64_t index) = 0;
    virtual std::vector<std::string> linkValues(BrowserLinks::LinkKind kind, int64_t index) = 0;
    virtual BrowserLinks::LinkKind headingLink(IndexRange tracks) = 0;
    virtual void navigate(const BrowserLinks::Link &link) = 0;

    // --- What the system does ---
    virtual void showHand(bool hand) = 0;          // or the arrow
    virtual void recheckNextTurn() = 0;            // calls LinkSession::recheck
    virtual double doubleClickTime() const = 0;    // seconds
    virtual void startTimer(double seconds) = 0;   // calls LinkSession::timerFired; replaces the one that runs
    virtual void stopTimer() = 0;
    virtual void watchInput(bool on) = 0;          // LinkSession::sawEvent gets the app's presses, keys and modifiers
    virtual bool buttonsDown() = 0;
    virtual bool inputQueued() = 0;                // a press or a key, which stays queued
};

struct LinkSession {
    using Link = BrowserLinks::Link;

    // The genres of the cell under the mouse: found once while its text and place stay.
    struct GenreCell {
        TextPlace place;
        std::string drawn;
        Rect text;
        struct Part {
            std::string value;  // as the tag has it
            text::Match range;    // of drawn
            Rect box;
        };
        std::vector<Part> parts;  // those in view
    };

    Link hover;                          // underlined
    Rect hoverBox;
    std::optional<text::Match> hoverPart;  // a genre's, of hoverText, which the column shows; none: the whole text
    std::string hoverText;
    GenreCell genres;
    bool handShown = false;
    bool mouseInside = false;            // as of the last event, and where
    Point mouseAt;
    Link pressed;                        // under the press in progress; none once it is a drag
    // The click that waits, never both. deadline is in the events' clock.
    Link pending;
    TextPlace pendingEdit;
    double deadline = 0, scrolled = 0;
    std::unordered_map<int64_t, BrowserLinks::LinkKind> headerKinds;  // of the rows of headerGeneration
    uint64_t headerGeneration = 0;
    bool recheckQueued = false;

    // The place in the track's row to underline, or the heading's of a group that starts there. -1 for none.
    int hoveredPlace(int64_t index) const { return hover && hover.index == index ? hover.place : -1; }

    // The link at a point of the document. asksHeadings: as mouse has it.
    struct Hit {
        Link link;
        Rect box;
        std::optional<text::Match> part;
        bool undecided = false;  // a heading that has to be asked about
    };
    Hit linkAt(LinkHost &host, Point at, bool asksHeadings);

    // --- The mouse over the view ---
    // asksHeadings: what a heading leads to is asked for now, or else a turn later. entering: the cursor is another view's.
    // False: the cursor isn't the links' to set.
    bool mouse(LinkHost &host, const TagEditSession &edit, Point inWindow, bool asksHeadings, bool entering);
    void mouseGone(LinkHost &host);
    void viewportMoved(LinkHost &host, const TagEditSession &edit);
    void recheck(LinkHost &host, const TagEditSession &edit);

    // --- What changes under it ---
    void offeredChanged(LinkHost &host, TagEditSession &edit);  // linksOffered or showsBrowser
    void layoutReloaded(LinkHost &host);
    void textsChanged(LinkHost &host);

    // --- A press ---
    void press(LinkHost &host, Point inWindow);
    void dropPressed(TagEditSession &edit);
    void dragBegan(LinkHost &host, TagEditSession &edit);
    void release(LinkHost &host, TagEditSession &edit, Point inWindow, const PointerInput &input, double now);

    // --- The wait ---
    // Also while the tag of a clicked text is asked for.
    bool waiting(const TagEditSession &edit) const { return pending || pendingEdit || edit.preparing; }
    void cancel(LinkHost &host, TagEditSession &edit);
    void sawEvent(LinkHost &host, TagEditSession &edit, BrowserLinks::InputEvent event, unsigned modifiers);
    void sawWheel(LinkHost &host, TagEditSession &edit, const WheelInput &input);
    void timerFired(LinkHost &host, TagEditSession &edit, double now);
    // The host has the tag, or can't edit it: where the field opens, if the wait for it still lasts.
    std::optional<TextPlace> tagCame(LinkHost &host, TagEditSession &edit, uint64_t serial);
    // Asks for that text's tag at once, for a key that edits it: after sawEvent has had the key. False for a text without a
    // tag, and then nothing changes.
    bool editTag(LinkHost &host, TagEditSession &edit, const TextPlace &text, double now);
    // Another track, perhaps, where the text clicked was.
    void tracksMayHaveChanged(LinkHost &host, TagEditSession &edit);

private:
    Hit headingAt(LinkHost &host, Point at, int64_t row, bool asksHeadings);
    Hit genreAt(LinkHost &host, Point at, Link link, const TextCellPlace &cell);
    void readGenres(LinkHost &host);
    Link clickedAt(LinkHost &host, Point inWindow);
    void setHover(LinkHost &host, const Hit &hit);
    void setHand(LinkHost &host, bool hand, bool always);
    void queueRecheck(LinkHost &host);
    void beginWait(LinkHost &host, TagEditSession &edit, double now, const Link &link, const TextPlace &text);
    void waitUntil(LinkHost &host, double until, double now);
    void askForTag(LinkHost &host, TagEditSession &edit, double now);
};

JL_COMPONENT_END
