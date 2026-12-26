//
//  NoteMenu.cpp
//  foo_simplaylist_mac
//

#include "simplaylist/NoteMenu.h"

#include "simplaylist/TrackMenu.h"

#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

using Kind = MenuItem::Kind;

template <class Id>
MenuItem item(Id id, std::string title, bool enabled = true) {
    return {.id = static_cast<int>(id), .title = std::move(title), .enabled = enabled};
}

Prompt said(std::string title, std::string message, std::vector<std::string> buttons = {}) {
    return {.title = std::move(title), .message = std::move(message), .buttons = std::move(buttons), .warning = true};
}

}  // namespace

std::optional<std::vector<MenuItem>> addNoteItems(NotesAllowed allowed, bool onTrack, bool onAlbum) {
    using enum TrackCommand;
    switch (allowed) {
        case NotesAllowed::NotHere: break;
        case NotesAllowed::Unreadable: return {{item(None, "This Playlist's Notes Can't Be Read by This Version", false)}};
        case NotesAllowed::Full: return {{item(None, "This Playlist Has as Many Notes as It Can", false)}};
        case NotesAllowed::Yes:
            return {{item(NoteAboveTrack, "Above This Track...", onTrack), item(NoteOverTrack, "Over This Track...", onTrack),
                     item(NoteAboveAlbum, "Above This Album...", onAlbum), item(NoteAtEnd, "At End of Playlist...")}};
    }
    return std::nullopt;
}

const NoteStyle *noteStyleChoice(int id) {
    const auto styles = noteStyles();
    return id >= kNoteStyleId && static_cast<size_t>(id - kNoteStyleId) < styles.size() ? &styles[static_cast<size_t>(id - kNoteStyleId)] : nullptr;
}

std::vector<MenuItem> noteMenu(const Note &note, bool canMoveUp, bool canMoveDown) {
    MenuItem styles = item(NoteCommand::StyleMenu, "Style");
    styles.kind = Kind::Submenu;
    for (const NoteStyle &one : noteStyles()) {
        styles.children.push_back(item(kNoteStyleId + static_cast<int>(styles.children.size()), one.title));
        styles.children.back().checked = note.style == one.name;
    }
    std::vector<MenuItem> menu = {item(NoteCommand::Edit, "Edit Note..."), std::move(styles)};
    if (note.style == kStickyStyle) {
        const NoteLook usual;
        menu.push_back(item(NoteCommand::Over, "Over the Track", note.next.has_value() || note.over));
        menu.back().checked = note.over;
        menu.push_back(item(NoteCommand::Collapse, note.look.collapsed ? "Expand" : "Collapse"));
        menu.push_back(item(NoteCommand::UsualSize, "Default Size", note.look.lines != usual.lines || note.look.width != usual.width));
    }
    menu.push_back({.kind = Kind::Separator});
    menu.push_back(item(NoteCommand::MoveUp, "Move Up", canMoveUp));
    menu.push_back(item(NoteCommand::MoveDown, "Move Down", canMoveDown));
    menu.push_back({.kind = Kind::Separator});
    menu.push_back(item(NoteCommand::Delete, "Delete Note..."));
    return menu;
}

NoteForm noteForm(std::string words, std::string style) {
    return {.title = "Edit Note", .problem = {}, .words = std::move(words), .style = std::move(style)};
}

NoteForm newNoteForm(bool over) {
    NoteForm form = noteForm({}, over ? std::string(kStickyStyle) : noteStyles().front().name);
    form.title = "Add Note";
    return form;
}

const char *noteProblem(NoteSave result) {
    switch (result) {
        case NoteSave::Refused: return "The text is blank or too long, or this playlist has as many notes as it can.";
        case NoteSave::Failed: return "foobar2000 did not save the note. Try again, or copy its text.";
        case NoteSave::Saved:
        case NoteSave::Gone: break;
    }
    return nullptr;
}

Prompt noteNotAdded() { return said("No note was added", "The playlist changed while the menu was open. Try again."); }

Prompt noteUnsaved(const std::string &words) {
    return said("The note could not be saved, because its place is gone", words, {"Copy Text", "Close"});
}

std::optional<Prompt> noteUnchanged(NoteSave result) {
    constexpr const char *kTitle = "The note was not changed";
    switch (result) {
        case NoteSave::Failed: return said(kTitle, "foobar2000 did not save the change. Try again.");
        case NoteSave::Gone: return said(kTitle, "It is no longer there.");
        case NoteSave::Refused: return said(kTitle, "It can't go there, or its text is longer than a note may be.");
        case NoteSave::Saved: break;
    }
    return std::nullopt;
}

Prompt deleteNoteQuestion(const std::string &words) {
    return said("Delete this note?", words + "\n\nThis can't be undone.", {"Delete", "Cancel"});
}

JL_COMPONENT_END
