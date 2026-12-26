//
//  NoteMenuTests.cpp
//  foo_simplaylist_mac
//
//  The items for notes between tracks and what is said about them.
//

#include "TestHarness.h"
#include "simplaylist/NoteMenu.h"
#include "simplaylist/TrackMenu.h"

using namespace jl::simplaylist;
using jl::MenuItem;
using jl::Prompt;

namespace {

void reads(const std::string &got, const std::string &want, const char *what) {
    if (got != want) printf("    got  %s\n", got.c_str());
    CHECK(got == want, what);
}

std::string titles(const std::vector<MenuItem> &menu) {
    std::string out;
    for (const MenuItem &item : menu) {
        if (!out.empty()) out += " | ";
        out += item.kind == MenuItem::Kind::Separator ? "-" : item.title;
        if (!item.enabled) out += " (off)";
        if (item.checked) out += " (on)";
    }
    return out;
}

void testAdd() {
    g_context = "Add Note";
    CHECK(!addNoteItems(NotesAllowed::NotHere, true, true), "none in the Browser and Now Playing");
    reads(titles(*addNoteItems(NotesAllowed::Unreadable, true, true)), "This Playlist's Notes Can't Be Read by This Version (off)", "a later version's");
    reads(titles(*addNoteItems(NotesAllowed::Full, true, true)), "This Playlist Has as Many Notes as It Can (off)", "full");
    const auto all = *addNoteItems(NotesAllowed::Yes, true, true);
    reads(titles(all), "Above This Track... | Over This Track... | Above This Album... | At End of Playlist...", "on a track of an album");
    CHECK(all[0].id == (int)TrackCommand::NoteAboveTrack && all[1].id == (int)TrackCommand::NoteOverTrack &&
              all[2].id == (int)TrackCommand::NoteAboveAlbum && all[3].id == (int)TrackCommand::NoteAtEnd,
          "their ids");
    reads(titles(*addNoteItems(NotesAllowed::Yes, true, false)), "Above This Track... | Over This Track... | Above This Album... (off) | At End of Playlist...", "with no groups");
    reads(titles(*addNoteItems(NotesAllowed::Yes, false, false)), "Above This Track... (off) | Over This Track... (off) | Above This Album... (off) | At End of Playlist...", "on none");
}

void testMenu() {
    g_context = "a note's menu";
    std::vector<MenuItem> menu = noteMenu({.style = "heading"}, true, false);
    reads(titles(menu), "Edit Note... | Style | - | Move Up | Move Down (off) | - | Delete Note...", "the items");
    reads(titles(menu[1].children), "Plain | Sticky Note | Heading (on) | Highlight | Important | Quiet", "its style is checked");
    CHECK(menu[1].kind == MenuItem::Kind::Submenu, "a submenu");
    for (const MenuItem &item : menu[1].children) {
        const NoteStyle *style = noteStyleChoice(item.id);
        CHECK(style && item.title == style->title, "each item's style");
    }
    CHECK(!noteStyleChoice(0) && !noteStyleChoice((int)NoteCommand::Delete) && !noteStyleChoice(kNoteStyleId + 6), "no other item is one");
    reads(titles(noteMenu({.style = "sparkling"}, false, false)[1].children), "Plain | Sticky Note | Heading | Highlight | Important | Quiet", "a later version's");

    g_context = "a sticky note's menu";
    Note note{.style = "sticky", .next = TrackKey{"a", 0}};
    menu = noteMenu(note, false, true);
    reads(titles(menu), "Edit Note... | Style | Over the Track | Collapse | Default Size (off) | - | Move Up (off) | Move Down | - | Delete Note...", "more items");
    CHECK(menu[2].id == (int)NoteCommand::Over && menu[3].id == (int)NoteCommand::Collapse && menu[4].id == (int)NoteCommand::UsualSize, "their ids");
    note.over = true;
    note.look = {.lines = 3, .collapsed = true};
    menu = noteMenu(note, true, true);
    reads(titles({menu[2], menu[3], menu[4]}), "Over the Track (on) | Expand | Default Size", "as the note is");
    note.next.reset();
    CHECK(noteMenu(note, true, true)[2].enabled, "back into a row anyway");
    note.over = false;
    CHECK(!noteMenu(note, true, true)[2].enabled, "nothing to lie over at the end");
}

void testWords() {
    g_context = "what is said";
    NoteForm form = newNoteForm(false);
    CHECK(form.title == "Add Note" && form.words.empty() && form.style == "plain" && form.problem.empty(), "a new note");
    CHECK(newNoteForm(true).style == "sticky" && newNoteForm(true).title == "Add Note", "one over a track is a sticky note");
    form = noteForm("Keep", "quiet");
    CHECK(form.title == "Edit Note" && form.words == "Keep" && form.style == "quiet" && form.problem.empty(), "one that is there");
    CHECK(!noteProblem(NoteSave::Saved) && !noteProblem(NoteSave::Gone), "the editor doesn't open again");
    reads(std::string(noteProblem(NoteSave::Refused)), "The text is blank or too long, or this playlist has as many notes as it can.", "refused");
    reads(std::string(noteProblem(NoteSave::Failed)), "foobar2000 did not save the note. Try again, or copy its text.", "failed");

    CHECK(!noteUnchanged(NoteSave::Saved), "nothing to say");
    const auto message = [](NoteSave result) { return noteUnchanged(result)->title + ": " + noteUnchanged(result)->message; };
    reads(message(NoteSave::Failed), "The note was not changed: foobar2000 did not save the change. Try again.", "failed");
    reads(message(NoteSave::Gone), "The note was not changed: It is no longer there.", "gone");
    reads(message(NoteSave::Refused), "The note was not changed: It can't go there, or its text is longer than a note may be.", "refused");
    reads(noteNotAdded().title + ": " + noteNotAdded().message, "No note was added: The playlist changed while the menu was open. Try again.", "not added");

    const Prompt unsaved = noteUnsaved("My words");
    CHECK(unsaved.title == "The note could not be saved, because its place is gone" && unsaved.message == "My words" &&
              unsaved.buttons == std::vector<std::string>({"Copy Text", "Close"}), "the text is shown, to be copied");
    const Prompt question = deleteNoteQuestion("My words");
    CHECK(question.title == "Delete this note?" && question.message == "My words\n\nThis can't be undone." &&
              question.buttons == std::vector<std::string>({"Delete", "Cancel"}) && question.cancel != kFirstButton, "before a note goes");
}

}  // namespace

int main() {
    testAdd();
    testMenu();
    testWords();
    TEST_MAIN_END();
}
