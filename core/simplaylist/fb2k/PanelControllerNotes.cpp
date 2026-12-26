//
//  PanelControllerNotes.cpp
//
//  The notes between the tracks (docs/NOTES.md of the component): which are shown and where, and what the user does with
//  them. PlaylistNotesService.h keeps them. The dialogs' answers come through objects that outlive the panel, which can close
//  while one is open.
//

#include "PanelControllerSides.h"

#include "SDKGuard.h"
#include "simplaylist/NoteMenu.h"
#include "simplaylist/TrackMenu.h"

#include <algorithm>

JL_COMPONENT_BEGIN(simplaylist)

// What an Add Note item was made for: the track clicked and its number, and its album's first. No track: only the end.
struct PanelController::NotePlace {
    PlaylistRef playlist;
    metadb_handle_ptr track;
    size_t index = 0, album = 0;
};

namespace {

// Of one playlist, and the panel that asked: it may be gone.
struct Notes {
    std::shared_ptr<const PanelParts> parts;
    PlaylistRef playlist;
    std::weak_ptr<PanelController> panel;

    PlaylistNotesStore &store() const { return parts->callbacks->notes(); }
    void flush() const { parts->callbacks->events().flush(); }
    std::optional<Note> find(uint64_t id) const {
        for (Note &note : store().notesOf(playlist)) {
            if (note.id == id) return std::move(note);
        }
        return std::nullopt;
    }
    void changed() const {
        if (!parts->panels) return;
        for (const auto &each : parts->panels->alive()) runGuarded("Notes", [&] { each->notesChanged(playlist); });
    }
    void reveal(uint64_t id) const {
        if (const auto asked = panel.lock()) asked->revealNote(id, playlist);
    }
};

NoteSave saved(const std::function<NoteSave()> &change) {
    NoteSave result = NoteSave::Failed;
    runGuarded("Note save", [&] { result = change(); });
    return result;
}

// Until it is saved or the user gives up. A draft moves with its playlist's changes until then.
void write(const Notes &notes, uint64_t id, NoteForm form) {
    notes.parts->noteDialogs->write(std::move(form), [notes, id](std::optional<NoteForm> written) {
        runGuarded("Note edit", [&] {
            if (!written) {
                notes.store().dropDraft(notes.playlist, id);
                return;
            }
            notes.flush();
            const NoteSave result = saved([&] { return notes.store().edit(notes.playlist, id, written->words, written->style); });
            if (const char *problem = noteProblem(result)) {
                written->problem = problem;
                write(notes, id, std::move(*written));
            } else if (result == NoteSave::Gone) {
                notes.parts->noteDialogs->ask(noteUnsaved(written->words), false, [notes, words = written->words](int button) {
                    if (button == kFirstButton) notes.parts->noteDialogs->copy(words);
                });
            } else {
                notes.changed();
                notes.reveal(id);
            }
        });
    });
}

void edit(const Notes &notes, uint64_t id) {
    runGuarded("Note edit", [&] {
        notes.flush();
        if (std::optional<Note> note = notes.find(id)) write(notes, id, noteForm(std::move(note->words), std::move(note->style)));
    });
}

// From a note's menu, with nothing written to lose.
void change(const Notes &notes, const std::function<NoteSave()> &body) {
    notes.flush();
    const NoteSave result = saved(body);
    notes.changed();
    if (std::optional<Prompt> why = noteUnchanged(result)) notes.parts->noteDialogs->ask(std::move(*why), false, {});
}

void restyle(const Notes &notes, uint64_t id, const NoteStyle &style) {
    runGuarded("Note style", [&] {
        change(notes, [&] {
            const std::optional<Note> note = notes.find(id);
            return note ? notes.store().edit(notes.playlist, id, note->words, style.name) : NoteSave::Gone;
        });
    });
}

// Another playlist's headers aren't known.
HasHeader headersOf(const Notes &notes) {
    const auto asked = notes.panel.lock();
    return asked ? asked->headersIn(notes.playlist) : [](size_t) { return false; };
}

void move(const Notes &notes, uint64_t id, bool up) {
    runGuarded("Note move", [&] {
        change(notes, [&] { return notes.store().move(notes.playlist, id, up, headersOf(notes)); });
        notes.reveal(id);
    });
}

void askToDelete(const Notes &notes, uint64_t id) {
    runGuarded("Note delete", [&] {
        const std::optional<Note> note = notes.find(id);
        if (!note) return;
        notes.parts->noteDialogs->ask(deleteNoteQuestion(note->words), true, [notes, id](int button) {
            if (button != kFirstButton) return;
            runGuarded("Note delete", [&] { change(notes, [&] { return notes.store().remove(notes.playlist, id); }); });
        });
    });
}

}  // namespace

// MARK: - What is shown

std::vector<ShownNote> PanelController::readNotes() const {
    std::vector<ShownNote> shown;
    const std::optional<PlaylistRef> &current = m_session->current();
    if (!current || !m_parts->callbacks) return shown;
    runGuarded("Notes", [&] {
        for (Note &note : m_parts->callbacks->notes().notesOf(*current)) {
            shown.push_back({note.id, std::move(note.words), std::move(note.style), (int64_t)note.at, note.underHeader, note.lost});
        }
    });
    return shown;
}

// Grid needs a row for each track and nothing else, so it is given none.
bool PanelController::showsNotes() const { return !m_notes.empty() && style() != kDisplayStyleGrid; }

void PanelController::placeNotes() {
    std::vector<LayoutNote> places;
    if (showsNotes()) {
        const double sticky = lineOf(stickyNoteFont(m_styled.displaySize));
        for (const ShownNote &note : m_notes) {
            places.push_back({note.at, note.underHeader, noteHeight(note.style, style(), m_rows.rowHeight, m_styled.displaySize, sticky)});
        }
    }
    m_rows.setNotes(std::move(places));
}

// The top track keeps its place, but at the very top of the list a new first note comes into view.
void PanelController::setNotes(std::vector<ShownNote> notes) {
    if (notes == m_notes) return;
    const bool showed = showsNotes();
    const std::optional<ScrollAnchor> anchor = style() != kDisplayStyleGrid && m_offset.y > 0 ? capture() : std::nullopt;
    m_notes = std::move(notes);
    if (!showed && !showsNotes()) return;
    placeNotes();
    m_dropRow = -1;   // every row below the first change has another number
    reload();
    if (anchor) apply(*anchor);
}

void PanelController::refreshNotes() {
    std::vector<ShownNote> now = readNotes();
    if (now == m_notes) return;
    setNotes(std::move(now));
    rowsReplaced();
}

void PanelController::notesChanged(const PlaylistRef &playlist) {
    if (open() && m_session->current() == playlist) refreshNotes();
}

int64_t PanelController::rowOfNote(uint64_t id) const {
    if (!showsNotes()) return -1;
    const auto found = std::ranges::find(m_notes, id, &ShownNote::id);
    return found == m_notes.end() ? -1 : m_rows.rowForNote(found - m_notes.begin());
}

void PanelController::revealNote(uint64_t id, const PlaylistRef &playlist) {
    if (!open() || m_session->current() != playlist) return;
    if (const int64_t row = rowOfNote(id); row >= 0) reveal(rowBox(row));
}

HasHeader PanelController::headersIn(const PlaylistRef &playlist) {
    if (!open() || m_session->current() != playlist) return [](size_t) { return false; };
    return [this](size_t at) { return m_rows.hasHeader((int64_t)at); };
}

// MARK: - A press on one

std::optional<uint64_t> PanelController::noteAt(Point inDocument) const {
    const std::optional<int64_t> note = notePressed(*m_list, inDocument);
    if (!note) return std::nullopt;
    return *note >= 0 && (size_t)*note < m_notes.size() ? m_notes[(size_t)*note].id : kNoNote;
}

void PanelController::editNote(uint64_t id) {
    const std::optional<PlaylistRef> current = m_session->current();
    if (current && m_parts->callbacks && m_parts->noteDialogs) edit({m_parts, *current, weak_from_this()}, id);
}

void PanelController::showNoteMenu(uint64_t id, Point at) {
    const std::optional<PlaylistRef> current = m_session->current();
    if (!current || !m_parts->callbacks || !m_parts->noteDialogs) return;
    const Notes notes{m_parts, *current, weak_from_this()};
    PanelMenu menu;
    runGuarded("Note menu", [&] {
        const std::optional<Note> note = notes.find(id);
        if (!note) return;
        const auto canMove = [&](bool up) { return notes.store().canMove(notes.playlist, id, up, headersIn(notes.playlist)); };
        menu.items = noteMenu(note->style, canMove(true), canMove(false));
    });
    if (menu.items.empty()) return;
    menu.chosen = [notes, id](int chosen) {
        if (const NoteStyle *style = noteStyleChoice(chosen)) return restyle(notes, id, *style);
        switch (static_cast<NoteCommand>(chosen)) {
            case NoteCommand::Edit: edit(notes, id); break;
            case NoteCommand::MoveUp: move(notes, id, true); break;
            case NoteCommand::MoveDown: move(notes, id, false); break;
            case NoteCommand::Delete: askToDelete(notes, id); break;
            case NoteCommand::None:
            case NoteCommand::StyleMenu: break;
        }
    };
    m_view->showMenu(PanelPart::List, at, std::move(menu));
}

// MARK: - Add Note

std::shared_ptr<PanelController::NotePlace> PanelController::notePlace(int64_t index, std::optional<std::vector<MenuItem>> &items) {
    const std::optional<PlaylistRef> &current = m_session->current();
    if (!current || !m_parts->callbacks || !m_parts->noteDialogs || style() == kDisplayStyleGrid) return nullptr;
    auto place = std::make_shared<NotePlace>(NotePlace{.playlist = *current, .track = trackAt(index)});
    const bool onTrack = place->track.is_valid();
    const int64_t album = onTrack ? m_rows.albumStart(index) : -1;
    if (onTrack) place->index = (size_t)index;
    if (album >= 0) place->album = (size_t)album;
    items = addNoteItems(m_parts->callbacks->notes().allowed(*current), onTrack, album >= 0);
    return place;
}

bool PanelController::addNote(int id, const std::shared_ptr<NotePlace> &place) {
    const auto command = static_cast<TrackCommand>(id);
    const bool atEnd = command == TrackCommand::NoteAtEnd, aboveTrack = command == TrackCommand::NoteAboveTrack;
    if (!place || (!atEnd && !aboveTrack && command != TrackCommand::NoteAboveAlbum)) return false;
    runGuarded("Add note", [&] {
        const Notes notes{m_parts, place->playlist, weak_from_this()};
        notes.flush();
        // The index can mean another track by now, or none.
        const size_t playlist = m_host->indexOf(notes.playlist);
        auto manager = playlist_manager::get();
        size_t at = 0;
        bool there = playlist != SIZE_MAX;
        if (there && !atEnd) {
            metadb_handle_ptr now;
            at = aboveTrack ? place->index : place->album;
            there = manager->playlist_get_item_handle(now, playlist, place->index) && now == place->track;
        } else if (there) {
            at = manager->playlist_get_item_count(playlist);
        }
        place->track.release();
        const uint64_t draft = there ? notes.store().beginDraft(notes.playlist, at, aboveTrack) : 0;
        if (draft == 0) {
            m_parts->noteDialogs->ask(noteNotAdded(), false, {});
        } else {
            write(notes, draft, newNoteForm());
        }
    });
    return true;
}

JL_COMPONENT_END
