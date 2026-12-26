//
//  NoteMenu.h
//  foo_simplaylist_mac
//
//  What the user reads about a note between two tracks: Add Note in the track menu, a note's own menu, its editor and what
//  is said when a change couldn't be made. fb2k/PanelControllerNotes.cpp does what they ask for.
//

#pragma once

#include "common/Input.h"
#include "simplaylist/NoteLook.h"
#include "simplaylist/PlaylistNotesStore.h"

#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// MARK: - The menus

// The Add Note submenu's, with TrackMenu.h's ids. None where the playlist takes no note.
std::optional<std::vector<MenuItem>> addNoteItems(NotesAllowed allowed, bool onTrack, bool onAlbum);

enum class NoteCommand : int { None, Edit, StyleMenu, MoveUp, MoveDown, Delete, Over, Collapse, UsualSize };
inline constexpr int kNoteStyleId = 0x40;   // and the index in noteStyles()
const NoteStyle *noteStyleChoice(int id);   // null for another item
std::vector<MenuItem> noteMenu(const Note &note, bool canMoveUp, bool canMoveDown);   // a sticky note has more items

// MARK: - The editor

struct NoteForm {
    std::string title;
    std::string problem;          // why the last try wasn't saved, empty for the first: how a note looks, and what key makes a line
    std::string words, style;     // a style that isn't in noteStyles() stays unless another is picked
};
NoteForm newNoteForm(bool over);                            // over: over its track, so a sticky note
NoteForm noteForm(std::string words, std::string style);   // of one that is there
// Why it wasn't saved and the editor opens again. Null: it was, or its place is gone.
const char *noteProblem(NoteSave result);

// MARK: - What is asked and said

inline constexpr int kFirstButton = 0;
Prompt noteNotAdded();
Prompt noteUnsaved(const std::string &words);             // its place is gone. The first button copies the text
std::optional<Prompt> noteUnchanged(NoteSave result);     // after a change from its menu. None: it was made
Prompt deleteNoteQuestion(const std::string &words);      // the first button deletes

// The dialogs. They belong to no panel, as the one that asked can close meanwhile. One in a process, never destroyed; main
// thread. An answer comes once, before the call returns or later.
class NoteDialogs {
public:
    virtual ~NoteDialogs() = default;
    // Save is off while noteTextAllowed says no. None: Cancel.
    virtual void write(NoteForm form, std::function<void(std::optional<NoteForm>)> onMain) = 0;
    // destroys: the first button can't be undone. onMain: the button, or prompt.cancel; may be empty.
    virtual void ask(Prompt prompt, bool destroys, std::function<void(int button)> onMain) = 0;
    virtual void copy(const std::string &words) = 0;      // to the clipboard
};

JL_COMPONENT_END
