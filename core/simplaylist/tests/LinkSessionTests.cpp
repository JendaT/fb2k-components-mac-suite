//
//  LinkSessionTests.cpp
//  foo_simplaylist_mac
//
//  The links under the mouse and the wait of a click, on a list that writes down what it is asked. The Mac view's own
//  answers are in Tests/SimPlaylistViewNavigateTests.mm.
//

#include "FakeListView.h"

using namespace fake_list;
using BrowserLinks::kHeaderPlace;
using jl::ModPrimary;
using jl::ModShift;

namespace {

constexpr int kArtist = (int)LinkKind::Artist, kGenre = (int)LinkKind::Genre;

struct Links : View {
    LinkSession links;
    TagEditSession edit;

    // Artist over "artist", genres, and a title, from x 0.
    Links() {
        columnList = {column("builtin.artist", "[%artist%]"), column("builtin.genre", "[%genre%]"), column("builtin.title", "%title%")};
        texts[{4, 0}] = "artist";
        texts[{5, 0}] = "artist";
        texts[{4, 1}] = "House, Techno";
        texts[{4, 2}] = "title";
        genres[4] = {"House", "Techno"};
    }
    bool move(Point at, bool asks = true, bool enters = false) { return links.mouse(*this, edit, at, asks, enters); }
    void press(Point at, unsigned modifiers = 0) {
        edit.press(*this, toDocument(at), modifiers, false);
        links.press(*this, at);
    }
    void release(Point at, double now, int clicks = 1, unsigned modifiers = 0) {
        links.release(*this, edit, at, {.at = toDocument(at), .modifiers = modifiers, .clicks = clicks}, now);
    }
    void click(Point at, double now) {
        press(at);
        release(at, now);
    }
};

#define HOVERS(view, kind_, index_, place_)                                                               \
    CHECK((int)(view).links.hover.kind == (kind_) && (view).links.hover.index == (index_) && (view).links.hover.place == (place_), \
          "the link under the mouse")

void testHover() {
    g_context = "hover";
    Links view;
    CHECK(view.move(view.inRow(4, 10)), "the cursor is the links'");
    HEARD(view, "key4 hand");
    HOVERS(view, kArtist, 4, 0);
    CHECK_EQ(view.links.hoveredPlace(4), 0, "in its row");
    CHECK_EQ(view.links.hoveredPlace(5), -1, "in no other");
    CHECK(view.marks == std::vector<Rect>{(Rect{0, view.inRow(4, 0).y - 5, 36, 10}.inset(-2, -2))}, "its text is drawn again");
    view.marks.clear();
    view.move(view.inRow(4, 20));
    HEARD(view, "key4");
    CHECK(view.marks.empty(), "the same link");
    view.move(view.inRow(5, 20));
    HEARD(view, "key5");
    CHECK_EQ(view.marks.size(), 2, "the old one and the new one");
    view.move(view.inRow(5, 60));
    HEARD(view, "arrow");
    CHECK(!view.links.hover, "beside the text");
    view.move(view.inRow(4, 210));
    HEARD(view, "");
    CHECK(!view.links.hover, "a title leads nowhere");

    view.move(view.inRow(4, 10));
    view.take();
    view.covered = true;
    CHECK(view.move(view.inRow(4, 10)), "another view is over it");
    HEARD(view, "");
    CHECK(!view.links.hover && !view.links.handShown, "whose cursor it is");
    view.covered = false;
    view.move(view.inRow(4, 10));
    view.take();
    view.live = false;
    CHECK(!view.move(view.inRow(4, 10)), "no links now");
    HEARD(view, "arrow");
    view.live = true;
    view.move(view.inRow(4, 10));
    view.take();
    view.links.mouseGone(view);
    HEARD(view, "arrow");
    CHECK(!view.links.mouseInside && !view.links.hover, "gone");

    view.isDragging = true;
    CHECK(!view.move(view.inRow(4, 10)), "in a drag");
    view.isDragging = false;
    view.edit.opened({4, 0});
    CHECK(!view.move(view.inRow(4, 10)), "beside an open field");
    view.edit.closed();
    view.displayStyle = kDisplayStyleGrid;
    view.move(view.inRow(4, 10));
    CHECK(!view.links.hover, "Grid has none");
}

void testClicksThatEdit() {
    g_context = "clicks that edit";
    Links view;
    view.clicks = TagEdit::LinkClick::Edit;
    view.move(view.inRow(4, 10));
    CHECK(!view.links.hover, "a row's text promises no opening");
    view.headings[3] = LinkKind::Album;
    view.move(view.inHeading(1, 20));
    HOVERS(view, (int)LinkKind::Album, 3, kHeaderPlace);
}

void testGenres() {
    g_context = "genres";
    Links view;
    view.move(view.inRow(4, 110));
    HEARD(view, "values4 hand");
    HOVERS(view, kGenre, 4, 1);
    CHECK(view.links.hover.value == "House" && view.links.hoverPart && view.links.hoverPart->at == 0 && view.links.hoverPart->length == 5,
          "the first");
    view.move(view.inRow(4, 100 + 6 * 5 + 2));
    CHECK(view.links.hover.value == "House", "the comma is the nearer one's");
    view.move(view.inRow(4, 100 + 6 * 7 - 2));
    CHECK(view.links.hover.value == "Techno" && view.links.hoverPart->at == 7, "from there on the second's");
    HEARD(view, "");
    CHECK(view.links.hoverText == "House, Techno", "of the text shown");

    view.links.textsChanged(view);
    CHECK(view.rechecks, "found again, a turn later");
    view.links.recheck(view, view.edit);
    HEARD(view, "values4");
    view.texts[{4, 1}] = "Techno";
    view.genres[4] = {"Techno"};
    view.move(view.inRow(4, 110));
    HEARD(view, "values4");
    CHECK(view.links.hover.value == "Techno", "another text is read again");
    view.texts[{4, 1}] = "Other";
    view.move(view.inRow(4, 110));
    CHECK(!view.links.hover, "a text that isn't its tag's");
}

void testHeadings() {
    g_context = "headings";
    Links view;
    view.headings[0] = LinkKind::Artist;
    view.headings[3] = LinkKind::Album;
    view.move(view.inHeading(0, 20), false);
    HEARD(view, "");
    CHECK(!view.links.hover && view.rechecks, "asked for a turn later");
    view.rechecks = false;
    view.links.recheck(view, view.edit);
    HEARD(view, "heading0-3 hand");
    HOVERS(view, kArtist, 0, kHeaderPlace);
    view.move(view.inHeading(0, 30));
    HEARD(view, "");
    view.move(view.inHeading(1, 200));
    HEARD(view, "arrow");                                    // past the text nothing is asked
    view.move(view.inHeading(2, 20));
    HEARD(view, "");                                         // an estimated group
    view.generationNumber++;
    view.move(view.inHeading(0, 30));
    HEARD(view, "heading0-3 hand");                          // other rows
    view.browser = false;
    view.links.offeredChanged(view, view.edit);
    CHECK(!view.links.hover, "headings link in the Browser alone");
    view.move(view.inHeading(0, 30));
    HEARD(view, "arrow");

    Links under;                                             // the heading under the cover, beside the rows
    under.groupWidth = 90;
    under.layout.setHeaderDisplayStyle(3);
    under.take(DisplayLayout{.itemCount = 10, .groupStarts = std::vector<int64_t>{0}, .groupHeaders = std::vector<std::string>{"One"},
                             .groupPaddingRows = std::vector<int64_t>{0}, .subgroupCountPerGroup = std::vector<int64_t>{0},
                             .detectedGroups = {0, 1}});
    under.headings[0] = LinkKind::Album;
    under.move({20, 5});
    HEARD(under, "heading0-10 hand");
}

void testScrollAndReload() {
    g_context = "scroll and reload";
    Links view;
    view.move(view.inRow(4, 10));
    view.take();
    view.scrolled = 10;
    view.links.viewportMoved(view, view.edit);
    HEARD(view, "key5");
    HOVERS(view, kArtist, 5, 0);
    view.links.layoutReloaded(view);
    CHECK(!view.links.hover && view.rechecks, "none until the next turn");
    view.links.recheck(view, view.edit);
    HOVERS(view, kArtist, 5, 0);
    view.offered = false;
    view.links.offeredChanged(view, view.edit);
    CHECK(!view.links.hover && !view.links.mouseInside, "no links any more");
}

void testWait() {
    g_context = "wait";
    Links view;
    const Point at = view.inRow(4, 10);
    view.click(at, 100);
    CHECK(view.links.waiting(view.edit) && view.timer == 0.5 && view.watching, "for a second click");
    view.take();
    view.links.timerFired(view, view.edit, 100.4);
    HEARD(view, "");
    CHECK(view.links.waiting(view.edit) && std::abs(view.timer - 0.1) < 1e-9, "not yet");
    view.links.timerFired(view, view.edit, 100.6);
    HEARD(view, "go " + std::to_string(kArtist) + " 4");
    CHECK(!view.links.waiting(view.edit) && view.timer < 0 && !view.watching, "over");
    view.links.timerFired(view, view.edit, 101);
    HEARD(view, "");

    const auto waits = [&](const char *what, bool still) {
        CHECK(view.links.waiting(view.edit) == still, what);
        view.take();
    };
    view.click(at, 100);
    view.links.sawEvent(view, view.edit, BrowserLinks::kFlagsChanged, 0);
    waits("a modifier let go", true);
    view.links.sawEvent(view, view.edit, BrowserLinks::kFlagsChanged, ModShift);
    waits("a modifier", false);
    for (const uint64_t type : {BrowserLinks::kLeftMouseDown, BrowserLinks::kRightMouseDown, BrowserLinks::kOtherMouseDown, BrowserLinks::kKeyDown}) {
        view.click(at, 100);
        view.links.sawEvent(view, view.edit, type, 0);
        waits("a press or a key", false);
    }
    view.click(at, 100);
    view.links.sawWheel(view, view.edit, {.dy = 3, .precise = true});
    waits("a small scroll", true);
    view.links.sawWheel(view, view.edit, {.dy = -3, .precise = true});
    waits("they add up", false);
    view.click(at, 100);
    view.links.sawWheel(view, view.edit, {.dx = 0.6});
    waits("a line is ten points", false);

    view.click(at, 100);
    view.buttons = true;
    view.links.timerFired(view, view.edit, 101);
    waits("a button down when it is due", false);
    view.buttons = false;
    view.click(at, 100);
    view.live = false;
    view.links.timerFired(view, view.edit, 101);
    HEARD(view, "key4 key4");                                // of the press and the release alone
    view.live = true;
    view.click(at, 100);
    view.whileAsked = [&] { view.links.cancel(view, view.edit); };
    view.take();
    view.links.timerFired(view, view.edit, 101);
    HEARD(view, "");                                         // ended by what the look at the queue ran
    view.whileAsked = nullptr;
}

void testWhatStartsNoWait() {
    g_context = "what starts no wait";
    Links view;
    const Point at = view.inRow(4, 10);
    const auto none = [&](const char *what) {
        CHECK(!view.links.waiting(view.edit), what);
        view.links.cancel(view, view.edit);
    };
    view.press(at);
    view.release(view.inRow(5, 10), 100);
    none("released over another");
    view.press(at);
    view.release(at, 100, 2);
    none("the second click");
    view.press(at, ModPrimary);
    view.release(at, 100, 1, ModPrimary);
    none("a modifier");
    view.press(at);
    view.links.dragBegan(view, view.edit);
    view.release(at, 100);
    none("a drag");
    view.press(at);
    view.links.dropPressed(view.edit);
    view.release(at, 100);
    none("a press let go");
    view.headings[0] = LinkKind::Album;
    view.click(view.inHeading(0, 20), 100);
    none("a heading not asked about yet");
    view.move(view.inHeading(0, 20));
    view.click(view.inHeading(0, 20), 100);
    CHECK(view.links.pending.place == kHeaderPlace, "one known to lead somewhere");
}

void testWaitThatEdits() {
    g_context = "wait that edits";
    Links view;
    const Point at = view.inRow(4, 210);
    const auto asked = [&] {
        view.selected.select(4, false);
        view.click(at, 100);
        view.links.timerFired(view, view.edit, 100.6);
    };
    view.click(at, 100);
    CHECK(!view.links.waiting(view.edit), "the press selects first");
    asked();
    HEARD(view, "tag builtin.title %title% of 4");
    CHECK(view.edit.preparing && view.timer == 2 && view.watching, "the wait goes on until the answer");
    CHECK(!view.links.tagCame(view, view.edit, view.lastSerial + 1), "another question's");
    const auto place = view.links.tagCame(view, view.edit, view.lastSerial);
    CHECK(place == (TextPlace{4, 2}), "the field opens there");
    CHECK(!view.links.waiting(view.edit) && !view.watching, "over");
    CHECK(!view.links.tagCame(view, view.edit, view.lastSerial), "once");

    asked();
    view.links.timerFired(view, view.edit, 102.7);
    CHECK(!view.links.waiting(view.edit) && !view.links.tagCame(view, view.edit, view.lastSerial), "it came too late");
    asked();
    view.links.sawEvent(view, view.edit, BrowserLinks::kKeyDown, 0);
    CHECK(!view.links.tagCame(view, view.edit, view.lastSerial), "the user went on");
    asked();
    view.links.tracksMayHaveChanged(view, view.edit);
    CHECK(view.links.waiting(view.edit), "the same track");
    view.shift = 1;
    view.links.tracksMayHaveChanged(view, view.edit);
    CHECK(!view.links.waiting(view.edit), "another one");
    view.shift = 0;

    // On a link the setting decides, and the other way needs Option.
    const Point artist = view.inRow(4, 10);
    view.selected.select(4, false);
    view.click(artist, 100);
    CHECK(view.links.pending && !view.links.pendingEdit, "opens");
    view.clicks = TagEdit::LinkClick::Edit;
    view.click(artist, 100);
    CHECK(!view.links.pending && view.links.pendingEdit == (TextPlace{4, 0}), "edits");
}

}  // namespace

int main() {
    testHover();
    testClicksThatEdit();
    testGenres();
    testHeadings();
    testScrollAndReload();
    testWait();
    testWhatStartsNoWait();
    testWaitThatEdits();
    TEST_MAIN_END();
}
