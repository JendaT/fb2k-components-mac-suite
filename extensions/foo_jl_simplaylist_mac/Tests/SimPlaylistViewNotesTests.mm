//
//  SimPlaylistViewNotesTests.mm
//  foo_simplaylist_mac
//
//  Notes in the panel's list (docs/NOTES.md): each style drawn in List and Rows, light, dark and glass, right of the covers;
//  one that is lost, one that is long, an emptied list, and Grid, which draws as without notes; and the mouse on one, which
//  reaches its editor and its menu. Core's PanelControllerCases.h has what they do. Run by Scripts/build.sh.
//
// TEST_LIBS: panel
//

#import "HostedView.h"
#import "TestHarness.h"
#import "../src/Integration/PlaylistCallbacks.h"
#import "../src/UI/SimPlaylistNoteDialogs.h"
#include "simplaylist/DisplayStyle.h"

#include <string>
#include <vector>

using namespace fixtures;
using jl::simplaylist::NoteForm;
using jl::simplaylist::ShownNote;

// In place of the dialogs.
struct NoDialogs final : jl::simplaylist::NoteDialogs {
    std::vector<NoteForm> forms;
    void write(NoteForm form, std::function<void(std::optional<NoteForm>)> onMain) override {
        forms.push_back(form);
        onMain(std::nullopt);
    }
    void ask(jl::Prompt, bool, std::function<void(int)>) override { CHECK(false, "nothing is asked"); }
    void copy(const std::string &) override {}
};
static NoDialogs &g_dialogs = *new NoDialogs();
jl::simplaylist::NoteDialogs &simplaylist::noteDialogs() { return g_dialogs; }

namespace {

const std::string kWords = "Keep this order";

ShownNote note(uint64_t id, int64_t at, const std::string &style = "plain", const std::string &words = kWords, bool lost = false) {
    return {.id = id, .words = words, .style = style, .at = at, .lost = lost};
}

// 20 tracks in albums of 5, in List with an 80-point group column, or in Rows or Grid.
HostedView notesHost(std::vector<ShownNote> notes, long style = simplaylist::kDisplayStyleList, bool glass = false) {
    simplaylist::SimPlaylistSettings s = settings(0, glass);
    s.displayStyle = style;
    HostedView host = hostedView(NSMakeSize(400, 300), simplaylist::styledViewSettings(s));
    [host.view applyDisplayLayout:groupedLayout(20, 5)];
    host.view.at.setNotes(std::move(notes));
    return host;
}

NSRect rowOfNote(const HostedView &host, uint64_t id) { return [host.view rectForRow:host.view.at.rowOfNote(id)]; }

void testDraws() {
    for (const long style : {(long)simplaylist::kDisplayStyleList, (long)simplaylist::kDisplayStyleRows}) {
        for (const std::string name : {"plain", "heading", "highlight", "important", "quiet", "sticky", "from a later version"}) {
            for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
                for (const bool glass : {false, true}) {
                    g_context = name + (style ? " Rows" : " List") + (glass ? " glass" : "") + (appearance == NSAppearanceNameAqua ? " light" : " dark");
                    @autoreleasepool {
                        // Inside the first album, so its covers' column runs on beside the note.
                        const bool sticky = name == "sticky";
                        const HostedView with = notesHost({note(1, 2, name)}, style, glass);
                        const HostedView blank = notesHost({note(1, 2, sticky ? "sticky" : "quiet", "")}, style, glass);
                        const NSRect row = rowOfNote(with, 1);
                        if (sticky) CHECK(NSHeight(row) > 50, "a sticky note is taller");
                        else CHECK_DOUBLE_EQ(NSHeight(row), style ? 28 : 22, "the note's height");
                        const Bitmap got = drawHosted(with.view, NSMakeRect(0, 0, 400, 200), appearance);
                        const Bitmap none = drawHosted(blank.view, NSMakeRect(0, 0, 400, 200), appearance);
                        const CGFloat left = style ? 48 : 84;
                        int outside = 0, inside = 0;
                        for (CGFloat y = 0; y < 200; y++) {
                            for (CGFloat x = 0; x < 400; x++) {
                                const RGBA a = got.at(x, y), b = none.at(x, y);
                                if (a.r == b.r && a.g == b.g && a.b == b.b && a.a == b.a) continue;
                                if (x >= left && y >= NSMinY(row) && y < NSMaxY(row)) inside++;
                                else outside++;
                            }
                        }
                        CHECK(inside > 60, "the note is drawn");
                        CHECK_EQ(outside, 0, "in its own row, right of the covers");
                    }
                }
            }
        }
    }

    g_context = "colours";
    for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
        const HostedView host = notesHost({note(1, 2, "sticky", "x")});
        const NSRect row = rowOfNote(host, 1);
        const Bitmap drawn = drawHosted(host.view, NSMakeRect(0, 0, 400, 200), appearance);
        CHECK(sameRGB(drawn.at(200, NSMinY(row) + 10), {255, 232, 122, 255}, 3), "yellow paper in light and dark");
        CHECK(sameRGB(drawn.at(323, NSMaxY(row) - 16), {222, 189, 71, 255}, 3), "its turned-up corner");
        CHECK(!sameRGB(drawn.at(332, NSMaxY(row) - 7), {255, 232, 122, 255}, 40), "under which there is no paper");
        const HostedView red = notesHost({note(1, 2, "important")});
        const Bitmap important = drawHosted(red.view, NSMakeRect(0, 0, 400, 200), appearance);
        CHECK(sameRGB(important.at(85, NSMidY(rowOfNote(red, 1))), resolved(NSColor.systemRedColor, appearance), 3), "a red bar");
    }

    g_context = "a lost note";
    for (const char *style : {"quiet", "sticky"}) {
        const HostedView lost = notesHost({note(1, 2, style, "Keep", true)}), kept = notesHost({note(1, 2, style, "Keep")});
        const Bitmap marked = drawHosted(lost.view, rowOfNote(lost, 1), NSAppearanceNameAqua);
        const Bitmap plain = drawHosted(kept.view, rowOfNote(kept, 1), NSAppearanceNameAqua);
        CHECK(marked.bytes != plain.bytes, "is marked");
    }

    g_context = "a long note";
    std::string words;
    while (words.size() < 2000) words += "many words\n";
    const HostedView lengthy = notesHost({note(1, 2, "plain", words)});
    const NSRect row = rowOfNote(lengthy, 1);
    const Bitmap drawn = drawHosted(lengthy.view, NSMakeRect(0, 0, 400, 200), NSAppearanceNameAqua);
    const RGBA paper = drawn.at(398, NSMidY(row));
    CHECK_EQ(inkCount(drawn, 393, NSMinY(row), 400, NSMaxY(row), paper, 8), 0, "ends before the edge");
    CHECK(inkCount(drawn, 300, NSMinY(row), 392, NSMaxY(row), paper, 8) > 20, "on one line that fills the row");
}

// As for the lines the system lays out: two are as high as a new note has room for.
void testStickyLines() {
    g_context = "a sticky note's lines";
    const auto inkedLines = [](const std::string &words) {
        const HostedView host = notesHost({note(1, 2, "sticky", words)});
        const NSRect row = rowOfNote(host, 1);
        const Bitmap drawn = drawHosted(host.view, NSMakeRect(0, 0, 400, 200), NSAppearanceNameAqua);
        const RGBA paper = drawn.at(200, NSMinY(row) + 8);
        const CGFloat line = (NSHeight(row) - 26) / 2;
        int lines = 0;
        for (int i = 0; i < 2; i++) {
            const CGFloat y = NSMinY(row) + 13 + i * line;
            lines += inkCount(drawn, 90, y, 310, y + line, paper, 40) > 10;
        }
        return lines;
    };
    CHECK_EQ(inkedLines("one"), 1, "one line");
    CHECK_EQ(inkedLines("one\ntwo"), 2, "two");
    CHECK_EQ(inkedLines("one\ntwo\nthree"), 2, "and no more");
}

ShownNote sticky(uint64_t id, int64_t at, bool over, simplaylist::NoteLook look = {}) {
    return {.id = id, .words = "Keep this order, it works", .style = "sticky", .at = at, .underHeader = true, .over = over, .look = look};
}

// Where these notes are, a draw differs from one without words or notes; and nowhere else.
void checkDrawnIn(const HostedView &with, const HostedView &without, NSRect reach, int least, NSAppearanceName appearance) {
    const Bitmap got = drawHosted(with.view, NSMakeRect(0, 0, 400, 200), appearance);
    const Bitmap none = drawHosted(without.view, NSMakeRect(0, 0, 400, 200), appearance);
    int inside = 0, outside = 0;
    for (CGFloat y = 0; y < 200; y++) {
        for (CGFloat x = 0; x < 400; x++) {
            if (sameRGB(got.at(x, y), none.at(x, y), 0)) continue;
            (NSPointInRect(NSMakePoint(x, y), reach) ? inside : outside)++;
        }
    }
    CHECK(inside > least, "it's drawn");
    CHECK_EQ(outside, 0, "and nothing else changes");
}

void testStickyPaper() {
    for (const long style : {(long)simplaylist::kDisplayStyleList, (long)simplaylist::kDisplayStyleRows}) {
        for (NSAppearanceName appearance : {NSAppearanceNameAqua, NSAppearanceNameDarkAqua}) {
            const std::string in = std::string(style ? ", Rows" : ", List") + (appearance == NSAppearanceNameAqua ? ", light" : ", dark");
            g_context = "a note over a track" + in;
            const HostedView over = notesHost({sticky(1, 2, true), sticky(2, 2, true, {2, 250, true})}, style);
            const HostedView none = notesHost({}, style);
            CHECK_EQ(over.view.rowCount, none.view.rowCount, "takes no row");
            const jl::Rect paper = over.view.at.paperOf(1), tag = over.view.at.paperOf(2);
            checkDrawnIn(over, none, NSInsetRect(NSUnionRect(jl::cg(paper), jl::cg(tag)), -6, -6), 1000, appearance);
            const Bitmap drawn = drawHosted(over.view, NSMakeRect(0, 0, 400, 200), appearance);
            CHECK(sameRGB(drawn.at(paper.x + 11, paper.bottom() - 11), {222, 189, 71, 255}, 3), "its turned-up corner is at the left");
            CHECK(!sameRGB(drawn.at(paper.x + 2, paper.bottom() - 2), {255, 232, 122, 255}, 40), "under which there is no paper");
            CHECK(sameRGB(drawn.at(tag.x + 3, tag.y + 3), {255, 232, 122, 255}, 3), "the tag is of the same paper");
            CHECK(!sameRGB(drawn.at(tag.x + 10, std::floor(tag.centre().y)), {255, 232, 122, 255}, 40), "with writing on it");

            g_context = "a sticky note folded away" + in;
            const HostedView shut = notesHost({sticky(1, 2, false, {2, 250, true})}, style);
            ShownNote empty = sticky(1, 2, false, {2, 250, true});
            empty.words = "";
            const HostedView blank = notesHost({empty}, style);
            CHECK_DOUBLE_EQ(NSHeight(rowOfNote(shut, 1)), style ? 28 : 22, "one row high");
            const jl::Rect folded = shut.view.at.paperOf(1);
            checkDrawnIn(shut, blank, NSMakeRect(folded.x, folded.y, folded.w - 18, folded.h), 60, appearance);
            const Bitmap sign = drawHosted(shut.view, NSMakeRect(0, 0, 400, 200), appearance);
            CHECK(!sameRGB(sign.at(folded.right() - 9, folded.centre().y - 2), {255, 232, 122, 255}, 40), "a plus brings it back");
        }
    }
}

void testEmptied() {
    g_context = "an emptied list";
    const HostedView empty = notesHost({note(1, 0), note(2, 0)});
    [empty.view applyDisplayLayout:fixtures::flatLayout(0)];
    CHECK_EQ(empty.view.rowCount, 2, "still shows its notes");
    const Bitmap drawn = drawHosted(empty.view, NSMakeRect(0, 0, 400, 100), NSAppearanceNameAqua);
    CHECK(inkCount(drawn, 84, 0, 390, 22, drawn.at(398, 60), 8) > 60, "and draws them");
    FakeDraggingInfo *info = [[FakeDraggingInfo alloc] init];
    info.pasteboard = [NSPasteboard pasteboardWithUniqueName];
    info.location = NSMakePoint(200, 200);
    CHECK_EQ([empty.view draggingUpdated:info], NSDragOperationCopy, "and takes any drag");
    CHECK_EQ([empty.view insertionPlaylistIndexForDropRow:0], -1, "at its end");
    [info.pasteboard releaseGlobally];
}

void testGrid() {
    g_context = "Grid";
    const HostedView with = notesHost({note(1, 0), note(2, 7), note(3, 20)}, simplaylist::kDisplayStyleGrid);
    const HostedView without = notesHost({}, simplaylist::kDisplayStyleGrid);
    CHECK_EQ(with.view.rowCount, 20, "a row is a track");
    CHECK(NSEqualSizes(with.view.frame.size, without.view.frame.size), "the same document");
    CHECK(drawHosted(with.view, NSMakeRect(0, 0, 400, 300), NSAppearanceNameAqua).bytes ==
              drawHosted(without.view, NSMakeRect(0, 0, 400, 300), NSAppearanceNameAqua).bytes,
          "and the same draw");
    // Switched to while the notes are up, before a new layout comes.
    const HostedView switched = notesHost({note(1, 0), note(2, 7)});
    simplaylist::SimPlaylistSettings s = settings();
    s.displayStyle = simplaylist::kDisplayStyleGrid;
    [switched.view applySettings:simplaylist::styledViewSettings(s)];
    CHECK_EQ([switched.view playlistIndexForRow:7], 7, "the notes are out of its rows at once");
    CHECK_EQ(switched.view.at.notes().size(), 2, "the notes are kept");
    [switched.view applyDisplayLayout:groupedLayout(20, 5)];
    s.displayStyle = simplaylist::kDisplayStyleList;
    [switched.view applySettings:simplaylist::styledViewSettings(s)];
    [switched.view applyDisplayLayout:groupedLayout(20, 5)];
    CHECK_EQ(switched.view.rowCount, 20 + 4 + 2, "and back in List");
}

NSMenuItem *named(NSMenu *menu, NSString *title) {
    for (NSMenuItem *item in menu.itemArray) if ([item.title isEqualToString:title]) return item;
    return nil;
}

// A whole panel, whose playlist has the note.
void testMouse() {
    using namespace panel_fixture;
    g_context = "the mouse on a note";
    // The hosted views' own.
    fake_host::services<jl_row_decorator_provider> = {};
    fake_host::textOf = nullptr;
    g_artOf = nullptr;
    activate(addPlaylist("Noted", 9));
    const auto ref = jl::simplaylist::PlaylistRef::fromGuid(state().playlists[state().active].guid);
    auto &store = simplaylist::playlistNotes().store();
    const uint64_t first = store.beginDraft(ref, 0);
    CHECK(store.edit(ref, first, "Before it", "plain") == jl::simplaylist::NoteSave::Saved, "another note above");
    const uint64_t added = store.beginDraft(ref, 1);
    CHECK(store.edit(ref, added, "On the way", "quiet") == jl::simplaylist::NoteSave::Saved, "a note");
    Panel p;
    const int64_t row = p.at().rowOfNote(added);
    CHECK(row >= 0, "the panel shows it");
    const jl::Rect box = p.at().rowBox(row);
    const NSPoint at = [p.view() convertPoint:NSMakePoint(300, box.y + box.h / 2) toView:nil];
    const NSPoint inView = [p.view() convertPoint:at fromView:nil];
    const id tips = p.view();
    CHECK([[tips view:p.view() stringForToolTip:0 point:inView userData:nullptr] isEqualToString:@"On the way"], "its tool tip");
    const std::string before = chosen(state().active);
    p.click(p.view(), at);
    CHECK(g_dialogs.forms.empty(), "one click opens nothing");
    p.click(p.view(), at, 0, 2);
    CHECK(g_dialogs.forms.size() == 1 && g_dialogs.forms[0].words == "On the way" && g_dialogs.forms[0].style == "quiet", "a double-click opens it");
    CHECK_STR(chosen(state().active), before, "and nothing is selected");

    for (const bool control : {false, true}) {
        g_menu = nil;
        if (control) [p.view() mouseDown:p.mouse(NSEventTypeLeftMouseDown, at, NSEventModifierFlagControl)];
        else [p.view() rightMouseDown:p.mouse(NSEventTypeRightMouseDown, at)];
        NSMutableArray<NSString *> *titles = [NSMutableArray array];
        for (NSMenuItem *item in g_menu.itemArray) [titles addObject:item.separatorItem ? @"-" : item.title];
        CHECK_STR(std::string([titles componentsJoinedByString:@" | "].UTF8String),
                  "Edit Note... | Style | - | Move Up | Move Down | - | Delete Note...", "its own menu, by either click");
        CHECK(named(named(g_menu, @"Style").submenu, @"Quiet").state == NSControlStateValueOn, "with its style");
    }

    CHECK(store.edit(ref, added, "On the way", "sticky") == jl::simplaylist::NoteSave::Saved, "a sticky note");
    simplaylist::openPanels().alive()[0]->notesChanged(ref);
    const jl::Rect paper = p.at().paperOf(added);
    const auto inWindow = [&](CGFloat x, CGFloat y) { return [p.view() convertPoint:NSMakePoint(x, y) toView:nil]; };
    const auto look = [&] { return store.notesOf(ref)[1].look; };
    [p.view() mouseDown:p.mouse(NSEventTypeLeftMouseDown, inWindow(paper.right() - 4, paper.bottom() - 4))];
    [p.view() mouseDragged:p.mouse(NSEventTypeLeftMouseDragged, inWindow(paper.right() - 54, paper.bottom() - 4))];
    CHECK_DOUBLE_EQ(p.at().paperOf(added).w, 200, "its corner goes with the mouse");
    CHECK_EQ(look().width, 250, "and nothing is saved yet");
    [p.view() mouseUp:p.mouse(NSEventTypeLeftMouseUp, inWindow(paper.right() - 54, paper.bottom() - 4))];
    CHECK(look() == (simplaylist::NoteLook{2, 200, false}), "it is, once let go");
    p.click(p.view(), inWindow(p.at().paperOf(added).right() - 8, paper.y + 8));
    CHECK(look() == (simplaylist::NoteLook{2, 200, true}), "its button folds it away");
    CHECK_STR(chosen(state().active), before, "still nothing is selected");

    NSMenu *menu = p.trackMenu(NSMakeRange(2, 1));
    CHECK([named(menu, @"Add Note").submenu.itemArray.lastObject.title isEqualToString:@"At End of Playlist..."], "a track's has Add Note");
    for (const uint64_t id : {first, added}) CHECK(store.remove(ref, id) == jl::simplaylist::NoteSave::Saved, "gone");
}

}  // namespace

int main() {
    @autoreleasepool {
        startHostedViews();
        testDraws();
        testStickyLines();
        testStickyPaper();
        testEmptied();
        testGrid();
        testMouse();
    }
    TEST_MAIN_END();
}
