//
//  LinkSessionTests.cpp
//  foo_simplaylist_mac
//
//  The links under the mouse and the wait of a click, on a list that writes down what it is asked. A panel's
//  answers are in fb2k/tests/PanelControllerTests.cpp.
//

#include "FakeListView.h"

using namespace fake_list;
using BrowserLinks::InputEvent;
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

    view.overlay = {0, view.inRow(4, 0).y - 5, 100, 10};
    view.move(view.inRow(4, 10));
    HEARD(view, "");
    CHECK(!view.links.hover, "under a note there is no link");
    view.overlay = {};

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

void testHoverMore() {
    g_context = "hover, more";
    Links view;
    view.move(view.inRow(4, 10));
    view.texts[{4, 0}] = "artists";
    view.move(view.inRow(4, 10));
    CHECK_DOUBLE_EQ(view.links.hoverBox.w, 42, "the same link in another box");
    view.take();
    view.links.mouseGone(view);
    view.links.mouseGone(view);
    HEARD(view, "arrow");                                    // once

    Links first;
    first.flat(5);
    first.texts[{0, 0}] = "artist";
    first.move({0, 0});
    HOVERS(first, kArtist, 0, 0);

    Links rows;
    rows.displayStyle = kDisplayStyleRows;
    rows.texts[{4, BrowserLinks::kArtistLinePlace}] = "artist";
    rows.move({10, rows.inRow(4, 0).y + 2});
    HEARD(rows, "key4 hand");
    HOVERS(rows, kArtist, 4, BrowserLinks::kArtistLinePlace);
    rows.move({10, rows.inRow(4, 0).y - 3});
    CHECK(!rows.links.hover, "the title leads nowhere");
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
    view.texts[{4, 1}] = "Trance";
    view.genres[4] = {"Trance"};
    view.move(view.inRow(4, 110));
    HEARD(view, "values4");
    CHECK(view.links.hover.value == "Trance", "one as wide too");
    view.links.mouseGone(view);
    view.take();
    view.move(view.inRow(4, 110));
    HEARD(view, "values4 hand");                             // forgotten with the mouse gone
    view.texts[{4, 1}] = "Other";
    view.move(view.inRow(4, 110));
    CHECK(!view.links.hover, "a text that isn't its tag's");
    view.texts[{4, 1}] = "?";
    view.genres[4] = {"?"};
    view.move(view.inRow(4, 102));
    CHECK(!view.links.hover, "nor what stands for a missing one");
    Links middle;
    middle.move(middle.inRow(4, 136));
    CHECK(middle.links.hover.value == "House", "halfway between two, the first");
    middle.rechecks = false;
    middle.move(middle.inRow(4, 10));
    middle.links.textsChanged(middle);
    CHECK(!middle.rechecks && !middle.links.genres.place, "the genres are read again only under the mouse");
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

void testHeadingsMore() {
    g_context = "headings, more";
    const auto groups = [](Links &view, int64_t items, std::vector<int64_t> starts) {
        DisplayLayout display;
        display.itemCount = (size_t)items;
        display.detectedGroups = {0, starts.size()};
        display.groupHeaders = std::vector<std::string>(starts.size(), "One");
        display.groupPaddingRows = std::vector<int64_t>(starts.size(), 0);
        display.subgroupCountPerGroup = std::vector<int64_t>(starts.size(), 0);
        display.groupStarts = std::move(starts);
        static_cast<View &>(view).take(display);
    };
    Links view;
    groups(view, 200, {0});
    view.move(view.inHeading(0, 20));
    HEARD(view, "heading0-200");
    CHECK(!view.links.hover && view.marks.empty(), "one that leads nowhere is drawn as before");
    Links large;
    groups(large, 201, {0});
    large.move(large.inHeading(0, 20));
    HEARD(large, "");                                        // too many tracks to look at
    Links late;
    groups(late, 300, {0, 150});
    late.move(late.inHeading(1, 20));
    HEARD(late, "heading150-300");                           // its own count
    Links under;
    under.groupWidth = 90;
    under.layout.setHeaderDisplayStyle(3);
    groups(under, 10, {0});
    under.texts[{0, 0}] = "artist";
    under.move({90, 5});
    HEARD(under, "key0 hand");                               // where the group column ends the rows begin
}

// What each change drops, and what it leaves.
void testChanges() {
    g_context = "changes";
    Links view;
    const auto fill = [&] {
        view.headings[0] = LinkKind::Album;
        view.move(view.inHeading(0, 20));
        view.move(view.inRow(4, 110));
        view.links.press(view, view.inRow(4, 10));
        view.rechecks = false;
        CHECK(!view.links.headerKinds.empty() && view.links.genres.place && view.links.pressed, "there is something");
    };
    const auto dropped = [&] { return view.links.headerKinds.empty() && !view.links.genres.place && !view.links.pressed; };
    fill();
    view.links.layoutReloaded(view);
    CHECK(dropped() && view.rechecks, "a reload");
    view.rechecks = false;
    view.links.layoutReloaded(view);
    CHECK(!view.rechecks, "looks again once a turn");
    view.links.recheck(view, view.edit);
    view.links.layoutReloaded(view);
    CHECK(view.rechecks, "and in the next again");
    view.links.recheck(view, view.edit);

    fill();
    view.browser = false;
    view.links.offeredChanged(view, view.edit);
    CHECK(dropped() && view.links.hover, "no headings any more: the hovered text stays");
    view.browser = true;
    view.move(view.inHeading(0, 20));
    view.links.offeredChanged(view, view.edit);
    CHECK(view.links.hover.place == kHeaderPlace, "as a heading in the Browser does");

    view.click(view.inRow(4, 10), 100);
    view.offered = false;
    view.links.offeredChanged(view, view.edit);
    CHECK(!view.links.waiting(view.edit) && !view.watching, "links off end the wait");
    view.rechecks = view.links.recheckQueued = false;
    view.links.mouseInside = true;
    view.links.layoutReloaded(view);
    CHECK(!view.rechecks, "and nothing is looked for");
    view.links.press(view, view.inRow(4, 10));
    CHECK(!view.links.pressed, "nor pressed");
    view.offered = true;
    view.covered = true;
    view.links.press(view, view.inRow(4, 10));
    CHECK(!view.links.pressed, "nor under another view");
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
    view.headings[0] = LinkKind::Album;
    view.rechecks = false;
    view.scrolled = view.inHeading(0, 0).y - view.inRow(4, 0).y;
    view.links.viewportMoved(view, view.edit);
    HEARD(view, "arrow");
    CHECK(view.rechecks, "a heading that comes under it is asked about a turn later");
    view.links.recheck(view, view.edit);
    view.scrolled = 10;
    view.links.viewportMoved(view, view.edit);
    view.links.layoutReloaded(view);
    CHECK(!view.links.hover && view.rechecks, "none until the next turn");
    view.links.recheck(view, view.edit);
    HOVERS(view, kArtist, 5, 0);
    view.offered = false;
    view.links.offeredChanged(view, view.edit);
    CHECK(!view.links.hover && !view.links.mouseInside, "no links any more");
    view.offered = true;
    view.take();
    view.links.viewportMoved(view, view.edit);
    HEARD(view, "");                                         // the mouse isn't there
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
    view.links.sawEvent(view, view.edit, InputEvent::Modifiers, 0);
    waits("a modifier let go", true);
    view.links.sawEvent(view, view.edit, InputEvent::Modifiers, ModShift);
    waits("a modifier", false);
    for (const InputEvent event : {InputEvent::Press, InputEvent::Key}) {
        view.click(at, 100);
        view.links.sawEvent(view, view.edit, event, 0);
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
    view.links.sawWheel(view, view.edit, {.dx = 0.48});
    waits("and no more", true);
    view.click(at, 100);
    view.links.sawWheel(view, view.edit, {.dy = 4.5, .precise = true});
    waits("each wait counts for itself", true);
    view.links.tracksMayHaveChanged(view, view.edit);
    waits("a link's wait goes on with other tracks", true);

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
    view.links.cancel(view, view.edit);
    view.release(view.inHeading(0, 20), 100);
    none("a release without a press");

    view.selected.select(4, false);
    view.move(at);
    view.press(at);
    view.links.dragBegan(view, view.edit);
    CHECK(!view.links.hover && !view.links.handShown, "a drag has no underline and no hand");
    CHECK(!view.edit.pressed && !view.links.pressed, "nor a press");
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
    CHECK(!view.links.pendingEdit, "in place of the click's");
    CHECK(!view.links.tagCame(view, view.edit, view.lastSerial + 1), "another question's");
    const auto place = view.links.tagCame(view, view.edit, view.lastSerial);
    CHECK(place == (TextPlace{4, 2}), "the field opens there");
    CHECK(!view.links.waiting(view.edit) && !view.watching, "over");
    CHECK(!view.links.tagCame(view, view.edit, view.lastSerial), "once");

    asked();
    view.links.timerFired(view, view.edit, 102.7);
    HEARD(view, "tag builtin.title %title% of 4");
    CHECK(!view.links.waiting(view.edit) && !view.links.tagCame(view, view.edit, view.lastSerial), "it came too late");
    view.click(at, 100);
    CHECK(view.links.pendingEdit == (TextPlace{4, 2}), "waits");
    view.links.cancel(view, view.edit);
    CHECK(!view.links.pendingEdit && !view.edit.asked, "no more");
    view.click(at, 100);
    const columns::Columns before = std::exchange(view.columnList, {});
    view.links.timerFired(view, view.edit, 100.6);
    HEARD(view, "");
    CHECK(!view.links.waiting(view.edit), "its column is gone");
    view.columnList = before;
    asked();
    view.links.sawEvent(view, view.edit, InputEvent::Key, 0);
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
    view.links.timerFired(view, view.edit, 100.6);
    asked();
    view.click(artist, 101);
    CHECK(view.links.pending && !view.edit.preparing && !view.edit.asked, "a click on it drops the question before");
    view.clicks = TagEdit::LinkClick::Edit;
    view.click(artist, 100);
    CHECK(!view.links.pending && view.links.pendingEdit == (TextPlace{4, 0}), "edits");
}

void testKeyThatEdits() {
    g_context = "a key that edits";
    Links view;
    view.click(view.inRow(5, 10), 100);
    view.take();
    CHECK(view.links.editTag(view, view.edit, {4, 2}, 100.1), "a title has a tag");
    HEARD(view, "tag builtin.title %title% of 4");
    CHECK(!view.links.pending && view.edit.preparing && view.timer == 2 && view.watching, "asked for at once, and no click waits");
    const auto place = view.links.tagCame(view, view.edit, view.lastSerial);
    CHECK(place == (TextPlace{4, 2}) && !view.links.waiting(view.edit), "the field opens there");
    CHECK(view.links.editTag(view, view.edit, {0, 2}, 100), "the first track's too");
    view.links.sawEvent(view, view.edit, InputEvent::Key, 0);
    CHECK(!view.links.tagCame(view, view.edit, view.lastSerial), "the next key drops the question");

    view.columnList.push_back(column("builtin.duration", "%length%"));
    view.click(view.inRow(4, 10), 100);
    view.take();
    for (const TextPlace &none : {TextPlace{4, 3}, TextPlace{4, 4}, TextPlace{10, 2}, TextPlace{}}) {
        CHECK(!view.links.editTag(view, view.edit, none, 100), "no tag there");
    }
    view.displayStyle = kDisplayStyleGrid;
    CHECK(!view.links.editTag(view, view.edit, {4, 2}, 100), "nor in Grid");
    HEARD(view, "");
    CHECK(view.links.pending, "and the click goes on waiting");

    Links first;
    first.flat(5);
    CHECK(first.links.editTag(first, first.edit, {0, 2}, 100), "the first track on the first row");
}

}  // namespace

int main() {
    testHover();
    testHoverMore();
    testClicksThatEdit();
    testGenres();
    testHeadings();
    testHeadingsMore();
    testChanges();
    testScrollAndReload();
    testWait();
    testWhatStartsNoWait();
    testWaitThatEdits();
    testKeyThatEdits();
    TEST_MAIN_END();
}
