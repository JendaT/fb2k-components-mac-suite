//
//  ListInputTests.cpp
//  foo_simplaylist_mac
//
//  Presses, keys, commands and the wheel in List and Rows, on a view that writes down what it is told. The Mac view's own
//  answers to the same are in Tests/SimPlaylistViewInputTests.mm.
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
    key(Key::PageDown);                                      // three rows: over the empty one and the heading
    HEARD(view, "reveal80 select@3:3");
    key(Key::End);
    HEARD(view, "reveal160 select@9:9");
    key(Key::Home, ModShift);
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
    key(Key::Return, ModAlt);
    key(Key::Return, ModAlt | ModShift);
    HEARD(view, "browser?0 activate:0");
    key(Key::Backspace);
    key(Key::Delete);
    HEARD(view, "delete? remove delete? remove");
    view.answersNo.erase("locked");
    key(Key::Delete);
    HEARD(view, "delete?");
    for (const Key other : {Key::Escape, Key::Tab, Key::F2, Key::None}) CHECK(!key(other), "another's");

    CHECK(input.key(view, letter("A", ModPrimary | ModShift)), "all");
    HEARD(view, "select@0:0123456789");
    CHECK(!input.key(view, letter("a")) && !input.key(view, letter("q", ModPrimary)), "another's");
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
    CHECK(input.key(view, {.key = Key::Return, .modifiers = ModPrimary}), "taken");
    HEARD(view, "browser?2 activate:2");
    input.key(view, {.key = Key::Return, .modifiers = ModAlt});
    HEARD(view, "activate:2");
    view.groupWidth = 100;
    CHECK(input.wheel(view, WheelPhase::None, {.dy = 1, .modifiers = ModShift}), "resizes");
    HEARD(view, "width:110");
}

void testCommands() {
    g_context = "commands";
    CHECK(commandFor(letter("z", ModPrimary)) == ListCommand::Undo, "undo");
    CHECK(commandFor(letter("Z", ModPrimary | ModShift)) == ListCommand::Redo, "redo");
    CHECK(commandFor(letter("f", ModPrimary)) == ListCommand::Find, "find");
    CHECK(!commandFor(letter("F", ModPrimary | ModShift)), "no other find");
    CHECK(commandFor(letter("g", ModPrimary)) == ListCommand::FindNext, "next");
    CHECK(commandFor(letter("G", ModPrimary | ModShift)) == ListCommand::FindPrevious, "previous");
    CHECK(!commandFor(letter("z")) && !commandFor(letter("z", ModPrimary | ModAlt)) && !commandFor(letter("x", ModPrimary)), "none");
    CHECK(!commandFor({.key = Key::Return, .modifiers = ModPrimary}), "no letter");
}

void testWheel() {
    g_context = "wheel";
    ListInput input;
    View view;
    const auto wheel = [&](WheelPhase phase, double dy, bool precise, unsigned modifiers) {
        return input.wheel(view, phase, {.dy = dy, .precise = precise, .modifiers = modifiers});
    };
    CHECK(!wheel(WheelPhase::None, 3, false, ModMacControl), "no column to resize");
    view.groupWidth = 100;
    CHECK(!wheel(WheelPhase::None, 3, false, 0), "a scroll");
    CHECK(wheel(WheelPhase::None, 3, false, ModMacControl), "a line is ten points");
    HEARD(view, "width:130");
    CHECK(wheel(WheelPhase::Began, -20, true, ModMacControl), "a point half of one");
    HEARD(view, "width:120");
    wheel(WheelPhase::Changed, -400, true, ModMacControl);
    HEARD(view, "width:40");
    CHECK(wheel(WheelPhase::Changed, -400, true, ModMacControl), "at the end of its way");
    HEARD(view, "");
    wheel(WheelPhase::Changed, 4000, true, ModMacControl);
    HEARD(view, "width:300");
    wheel(WheelPhase::Began, 1, true, 0);
    CHECK(!wheel(WheelPhase::Changed, 1, true, ModMacControl), "a scroll stays one");
}

}  // namespace

int main() {
    testPress();
    testReleaseAndDrag();
    testMenu();
    testKeys();
    testOtherSystemsKeys();
    testCommands();
    testWheel();
    TEST_MAIN_END();
}
