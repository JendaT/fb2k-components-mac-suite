//
//  ListInputTests.cpp
//  foo_simplaylist_mac
//
//  Presses, keys, commands and the wheel in List and Rows, on a view that writes down what it is told. How the Mac's
//  events come to it is Tests/SimPlaylistPanelInputTests.mm's.
//

#include "FakeListView.h"
#include "simplaylist/ListInput.h"

using namespace fake_list;
using jl::Key;
using jl::ModAlt;
using jl::ModMacControl;
using jl::ModPrimary;
using jl::ModShift;

namespace {

void reads(const std::string &got, const std::string &want, const char *what) {
    if (got != want) printf("    got  %s\n", got.c_str());
    CHECK(got == want, what);
}

jl::KeyInput letter(const char *text, unsigned modifiers = 0, bool repeat = false) {
    return {.key = Key::Character, .text = text, .modifiers = modifiers, .repeat = repeat};
}

void testPress() {
    g_context = "press";
    View view;
    const auto press = [&](Point at, unsigned modifiers = 0) { ListInput::press(view, {.at = at, .modifiers = modifiers, .clicks = 1}); };
    press(view.inRow(4, 200));
    HEARD(view, "select@4:4");
    CHECK_EQ(view.selected.pressed(), 4, "held for the release");
    press(view.inRow(6, 200), ModShift);
    HEARD(view, "select@6:456");
    press(view.inRow(5, 200));
    HEARD(view, "");
    ListInput::release(view, 1);
    HEARD(view, "select@5:5");
    CHECK_EQ(view.selected.pressed(), -1, "let go");
    press(view.inRow(1, 200), ModPrimary);
    HEARD(view, "select@5:15");
    CHECK_EQ(view.selected.focus, 1, "the focus follows after the telling");
    press(view.inHeading(1, 200));
    HEARD(view, "select@3:34567");
    press(view.inHeading(0, 200), ModPrimary);
    HEARD(view, "select@0:01234567");
    press(view.inHeading(2, 200));
    HEARD(view, "");                                         // an estimated group has no tracks to take
    press({200, view.rowBox(4).y + 5});
    HEARD(view, "");                                         // the empty row
    press({200, 5000});
    HEARD(view, "select@0:");

    view.groupWidth = 50;
    press(view.inRow(6, 49));
    HEARD(view, "select@3:34567");
    CHECK_EQ(view.selected.pressed(), 6, "a double click there plays the row's track");
    press(view.inRow(8, 49));
    HEARD(view, "select@8:8");                               // estimated: its row's track
    press(view.inRow(6, 50));
    HEARD(view, "select@6:6");

    View none;
    none.groupWidth = 50;
    none.flat(5);
    ListInput::press(none, {.at = {10, 25}});
    HEARD(none, "select@2:2");                               // with no groups there is no such column
    none.selected.focus = -1;
    none.selected.deselectAll();
    ListInput::press(none, {.at = {10, 35}, .modifiers = ModShift});
    HEARD(none, "select@3:3");
}

// On the first row, which a list without headings has a track on.
void testFirstTrack() {
    g_context = "the first track";
    View view;
    view.flat(10);
    view.redrawsHeard = true;
    const Point first = view.inRow(0, 200);
    ListInput::press(view, {.at = first, .clicks = 2});
    HEARD(view, "select@0:0 redraw");
    ListInput::release(view, 2);
    HEARD(view, "activate:0");
    ListInput::press(view, {.at = view.inRow(2, 200), .modifiers = ModShift});
    HEARD(view, "select@2:012 redraw");
    view.selected.focus = 0;
    ListInput::press(view, {.at = view.inRow(1, 200), .modifiers = ModShift});
    HEARD(view, "select@1:01 redraw");
    ListInput::press(view, {.at = first, .modifiers = ModPrimary});
    HEARD(view, "select@1:1 redraw");
    CHECK_EQ(view.selected.focus, 0, "focused");
    ListInput::menuPress(view, first);
    HEARD(view, "select@0:0 redraw");
    CHECK_EQ(clickedIndex(view, first), 0, "a menu's");
    const ListInput input;
    CHECK(input.key(view, {.key = Key::Return}), "taken");
    HEARD(view, "activate:0");
    view.selected.select(1, false);
    CHECK(input.key(view, {.key = Key::Up}), "taken");
    HEARD(view, "reveal0 select@0:0 redraw");
}

void testReselect() {
    g_context = "a press on what is selected";
    View view;
    view.selected.select(4, false);
    ListInput::press(view, {.at = view.inRow(4, 200)});
    HEARD(view, "select@4:4");                               // the only one: at once
    view.selected.toggle(5);
    ListInput::press(view, {.at = view.inRow(4, 200)});
    HEARD(view, "");                                         // one of two waits
    ListInput::press(view, {.at = {200, 5000}});
    view.take();
    CHECK_EQ(view.selected.pressed(), -1, "a press under the list lets go of it");
    view.selected.deselectAll();
    selectAll(view);
    HEARD(view, "select@4:0123456789");
}

void testReleaseAndDrag() {
    g_context = "release";
    View view;
    ListInput::press(view, {.at = view.inRow(4, 200), .clicks = 2});
    view.take();
    ListInput::release(view, 2);
    HEARD(view, "activate:4");
    ListInput::release(view, 2);
    HEARD(view, "");
    ListInput::press(view, {.at = view.inRow(4, 200)});
    ListInput::release(view, 3);
    HEARD(view, "select@4:4");
    ListInput::press(view, {.at = view.inRow(9, 200)});
    view.flat(5);
    view.take();
    ListInput::release(view, 2);
    HEARD(view, "");                                         // the track is gone

    CHECK(!isDragDistance({3, 3.9}) && isDragDistance({3, -4}) && isDragDistance({-5, 0}), "five points, whichever way");
    View drag;
    CHECK(!ListInput::dragBegins(drag), "nothing selected");
    selectAll(drag);
    ListInput::press(drag, {.at = drag.inRow(4, 200)});
    CHECK(ListInput::dragBegins(drag), "all of them");
    drag.take();
    ListInput::release(drag, 1);
    HEARD(drag, "");                                         // no click any more
}

void testMenu() {
    g_context = "menu";
    View view;
    view.groupWidth = 50;
    const auto menu = [&](Point at) {
        ListInput::menuPress(view, at);
        return clickedIndex(view, at);
    };
    CHECK_EQ(menu(view.inRow(4, 200)), 4, "the row's");
    HEARD(view, "select@4:4");
    CHECK_EQ(menu(view.inRow(4, 200)), 4, "selected already");
    HEARD(view, "");
    CHECK_EQ(menu(view.inRow(6, 10)), 3, "its group's first");
    HEARD(view, "select@6:6");
    CHECK_EQ(menu(view.inHeading(1, 200)), 3, "a heading's too");
    CHECK_EQ(menu(view.inHeading(2, 200)), -1, "none of an estimated group");
    CHECK_EQ(menu({200, view.rowBox(4).y + 5}), -1, "an empty row");
    CHECK_EQ(menu({200, 5000}), -1, "under the list");
    HEARD(view, "");
}

void testKeys() {
    g_context = "keys";
    const ListInput input;
    View view;
    const auto key = [&](Key k, unsigned modifiers = 0, bool repeat = false) {
        return input.key(view, {.key = k, .modifiers = modifiers, .repeat = repeat});
    };
    view.selected.select(0, false);
    CHECK(key(Key::Up), "at the top");
    HEARD(view, "field? reveal20 select@0:0");
    CHECK(key(Key::Up, 0, true) && key(Key::Up, ModAlt), "held or modified it goes nowhere else");
    HEARD(view, "reveal20 select@0:0 reveal20 select@0:0");
    view.answersNo.erase("field");
    CHECK(key(Key::Up), "to the field");
    HEARD(view, "field?");
    view.displayStyle = kDisplayStyleGrid;
    key(Key::Up);
    HEARD(view, "reveal20 select@0:0");
    view.displayStyle = kDisplayStyleList;
    key(Key::Down, ModShift);
    HEARD(view, "reveal30 select@1:01");
    CHECK(key(Key::PageDown), "taken");                                   // three rows: over the empty one and the heading
    HEARD(view, "reveal80 select@3:3");
    CHECK(key(Key::End), "taken");
    HEARD(view, "reveal160 select@9:9");
    CHECK(key(Key::Up), "taken");
    HEARD(view, "reveal150 select@8:8");                     // the row above, not two
    CHECK(key(Key::PageUp), "taken");
    HEARD(view, "reveal110 select@6:6");
    key(Key::End);
    view.take();
    CHECK(key(Key::Home, ModShift), "taken");
    HEARD(view, "reveal20 select@0:0123456789");

    CHECK(!key(Key::Left) && !key(Key::Right), "no other source");
    HEARD(view, "source-1 source1");
    CHECK(!key(Key::Left, ModShift), "not with a modifier");
    HEARD(view, "");
    view.answersNo.erase("source");
    CHECK(key(Key::Right), "shown");
    view.take();

    CHECK(key(Key::Space, ModShift) && key(Key::Space, 0, true), "taken, held too");
    HEARD(view, "playPause");
    CHECK(key(Key::Return) && key(Key::Return, 0, true), "the same");
    HEARD(view, "activate:0");
    key(Key::Return, ModAlt);
    HEARD(view, "browser?0 activate:0");
    view.answersNo.erase("browser");
    CHECK(key(Key::Return, ModAlt), "taken");
    key(Key::Return, ModAlt | ModShift);
    HEARD(view, "browser?0 activate:0");
    CHECK(key(Key::Backspace) && key(Key::Delete), "taken");
    HEARD(view, "delete? remove delete? remove");
    view.answersNo.erase("locked");
    CHECK(key(Key::Delete), "taken");
    HEARD(view, "delete?");
    for (const Key other : {Key::Escape, Key::Tab, Key::F2, Key::None}) CHECK(!key(other), "another's");

    CHECK(input.key(view, letter("A", ModPrimary | ModShift)), "all");
    HEARD(view, "select@0:0123456789");
    CHECK(!input.key(view, letter("a")) && !input.key(view, letter("q", ModPrimary)), "another's");
    CHECK(!input.key(view, {.key = Key::Tab, .text = "q"}), "a named key is no letter");
    CHECK(input.key(view, letter("q")) && input.key(view, letter("Q", ModMacControl)) && input.key(view, letter("q", 0, true)), "taken");
    HEARD(view, "queue queue");
    view.selected.deselectAll();
    CHECK(input.key(view, letter("q")), "with nothing to queue");
    HEARD(view, "");

    View empty;
    empty.flat(0);
    CHECK(input.key(empty, {.key = Key::Down}) && input.key(empty, letter("a", ModPrimary)) && input.key(empty, {.key = Key::Return}),
          "taken with nothing there");
    HEARD(empty, "");
}

void testOtherSystemsKeys() {
    g_context = "another system's keys";
    ListInput input({.backspaceRemoves = false, .showInBrowser = ModPrimary, .resizeColumn = ModShift});
    View view;
    view.selected.focus = 2;
    CHECK(!input.key(view, {.key = Key::Backspace}), "removes nothing");
    HEARD(view, "delete?");
    CHECK(input.key(view, {.key = Key::Delete}), "removes");
    HEARD(view, "delete? remove");
    view.answersNo.erase("locked");
    CHECK(input.key(view, {.key = Key::Backspace}), "the playlist's own");
    HEARD(view, "delete?");
    CHECK(input.key(view, {.key = Key::Return, .modifiers = ModPrimary}), "taken");
    HEARD(view, "browser?2 activate:2");
    input.key(view, {.key = Key::Return, .modifiers = ModAlt});
    HEARD(view, "activate:2");
    view.groupWidth = 100;
    CHECK(input.wheel(view, WheelPhase::None, {.dy = -1, .modifiers = ModShift}), "resizes");
    HEARD(view, "width:110");
}

void testCommands() {
    g_context = "commands";
    const ListInput input;
    CHECK(input.command(letter("z", ModPrimary)) == ListCommand::Undo, "undo");
    CHECK(input.command(letter("Z", ModPrimary | ModShift)) == ListCommand::Redo, "redo");
    CHECK(input.command(letter("f", ModPrimary)) == ListCommand::Find, "find");
    CHECK(!input.command(letter("F", ModPrimary | ModShift)), "no other find");
    CHECK(input.command(letter("g", ModPrimary)) == ListCommand::FindNext, "next");
    CHECK(input.command(letter("G", ModPrimary | ModShift)) == ListCommand::FindPrevious, "previous");
    CHECK(input.command(letter("[", ModPrimary)) == ListCommand::Back, "back");
    CHECK(!input.command(letter("[")) && !input.command(letter("[", ModPrimary | ModShift)), "no other back");
    CHECK(!input.command(letter("z")) && !input.command(letter("z", ModPrimary | ModAlt)) && !input.command(letter("x", ModPrimary)), "none");
    CHECK(!input.command({.key = Key::Return, .modifiers = ModPrimary}) && !input.command({.key = Key::Tab, .text = "z", .modifiers = ModPrimary}),
          "no letter");

    ListKeys keys;
    keys.commands = {{ListCommand::Redo, 'y', ModPrimary}, {ListCommand::FindNext, 0, 0, Key::F2}, {ListCommand::FindPrevious, 0, ModShift, Key::F2}};
    const ListInput others(keys);
    CHECK(others.command(letter("Y", ModPrimary)) == ListCommand::Redo, "another letter");
    CHECK(others.command({.key = Key::F2}) == ListCommand::FindNext, "a key without a letter");
    CHECK(others.command({.key = Key::F2, .modifiers = ModShift}) == ListCommand::FindPrevious, "with a modifier");
    CHECK(!others.command({.key = Key::F2, .modifiers = ModPrimary}) && !others.command({.key = Key::Return}), "not with another, nor another key");
    CHECK(!others.command(letter("z", ModPrimary)), "and none of the Mac's");
}

void testWheel() {
    g_context = "wheel";
    ListInput input;
    View view;
    const auto wheel = [&](WheelPhase phase, double dy, bool precise, unsigned modifiers) {
        return input.wheel(view, phase, {.dy = dy, .precise = precise, .modifiers = modifiers});
    };
    CHECK(!wheel(WheelPhase::None, -3, false, ModMacControl), "no column to resize");
    view.groupWidth = 100;
    CHECK(!wheel(WheelPhase::None, -3, false, 0), "a scroll");
    CHECK(wheel(WheelPhase::None, -3, false, ModMacControl), "a line is ten points");
    HEARD(view, "width:130");
    CHECK(wheel(WheelPhase::Began, 20, true, ModMacControl), "a point half of one");
    HEARD(view, "width:120");
    wheel(WheelPhase::Changed, 400, true, ModMacControl);
    HEARD(view, "width:40");
    CHECK(wheel(WheelPhase::Changed, 400, true, ModMacControl), "at the end of its way");
    HEARD(view, "");
    wheel(WheelPhase::Changed, -4000, true, ModMacControl);
    HEARD(view, "width:300");
    view.redrawsHeard = true;
    wheel(WheelPhase::Changed, 20, true, ModMacControl);
    HEARD(view, "width:290 redraw");
    view.redrawsHeard = false;
    wheel(WheelPhase::Began, -1, true, 0);
    CHECK(!wheel(WheelPhase::Changed, -1, true, ModMacControl), "a scroll stays one");
}

void testNotes() {
    g_context = "notes";
    View view;
    view.groupWidth = 50;
    // Above track 1, above the second album, above its track 4, and at the end.
    view.layout.setNotes({{1, false, 10}, {3, false, 10}, {4, true, 10}, {10, false, 10}});
    const auto beside = [&](int64_t note, double x) { return Point{x, view.rowBox(view.layout.rowForNote(note)).y + 5}; };
    for (int64_t note = 0; note < 4; note++) CHECK(notePressed(view, beside(note, 50)) == note, "a note's own press");
    CHECK(!notePressed(view, beside(0, 49)) && !notePressed(view, beside(2, 49)), "beside one inside an album: the album's");
    CHECK(notePressed(view, beside(1, 49)) == kBetweenAlbums && notePressed(view, beside(3, 49)) == kBetweenAlbums, "between albums: nobody's");
    CHECK(!notePressed(view, view.inRow(4, 200)) && !notePressed(view, view.inHeading(1, 200)) && !notePressed(view, {200, 5000}), "none elsewhere");
    ListInput::press(view, {.at = beside(0, 20), .clicks = 1});
    HEARD(view, "select@0:012");
    CHECK_EQ(clickedIndex(view, beside(0, 20)), 0, "and its menu is on its first track");

    // Keys step over them, both ways.
    view.selected.select(0, false);
    for (int64_t want = 1; want < 10; want++) {
        moveFocus(view, 1, false);
        CHECK_EQ(view.selected.focus, want, "down");
    }
    moveFocus(view, 1, false);
    CHECK_EQ(view.selected.focus, 9, "and not past the last track to the note there");
    for (int64_t want = 8; want >= 0; want--) {
        moveFocus(view, -1, false);
        CHECK_EQ(view.selected.focus, want, "up");
    }
    view.take();
    moveFocus(view, 1, true);
    reads(view.selection_(), "1:01", "Shift takes the tracks on both sides");
    view.selected.select(2, false);
    view.selected.select(4, true);
    reads(view.selection_(), "4:234", "and so does a Shift+click");
    selectAll(view);
    CHECK_EQ(view.selected.selected().count(), 10, "Select All: the tracks");
    view.groupWidth = 0;
    CHECK(notePressed(view, beside(1, 5)) == 1, "with no group column all of the row is the note's");
}

}  // namespace

int main() {
    testPress();
    testFirstTrack();
    testReselect();
    testReleaseAndDrag();
    testMenu();
    testKeys();
    testOtherSystemsKeys();
    testCommands();
    testWheel();
    testNotes();
    TEST_MAIN_END();
}
