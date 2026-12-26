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

void turnOver(const Notes &notes, uint64_t id) {
    runGuarded("Note over track", [&] {
        change(notes, [&] {
            const std::optional<Note> note = notes.find(id);
            return note ? notes.store().setOver(notes.playlist, id, !note->over) : NoteSave::Gone;
        });
        notes.reveal(id);
    });
}

void relook(const Notes &notes, uint64_t id, const std::function<void(NoteLook &)> &edit) {
    runGuarded("Note look", [&] {
        change(notes, [&] {
            const std::optional<Note> note = notes.find(id);
            if (!note) return NoteSave::Gone;
            NoteLook look = note->look;
            edit(look);
            return notes.store().setLook(notes.playlist, id, look);
        });
    });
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
            shown.push_back({.id = note.id, .words = std::move(note.words), .style = std::move(note.style), .at = (int64_t)note.at,
                             .underHeader = note.underHeader, .over = note.over, .lost = note.lost, .look = note.look});
        }
    });
    return shown;
}

// Grid needs a row for each track and nothing else, so it is given none.
bool PanelController::showsNotes() const { return !m_notes.empty() && style() != kDisplayStyleGrid; }

void PanelController::placeNotes() {
    std::vector<LayoutNote> places;
    m_rowNotes.clear();
    m_overNotes.clear();
    if (showsNotes()) {
        const double sticky = lineOf(stickyNoteFont(m_styled.displaySize));
        for (const ShownNote &note : m_notes) {
            if (note.liesOver(m_rows.itemCount)) {
                m_overNotes.push_back(note);
                continue;
            }
            m_rowNotes.push_back(note);
            places.push_back({note.at, note.underHeader, noteHeight(note, style(), m_rows.rowHeight, m_styled.displaySize, sticky)});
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
    const auto found = std::ranges::find(m_rowNotes, id, &ShownNote::id);
    return found == m_rowNotes.end() ? -1 : m_rows.rowForNote(found - m_rowNotes.begin());
}

void PanelController::revealNote(uint64_t id, const PlaylistRef &playlist) {
    if (!open() || m_session->current() != playlist) return;
    if (const int64_t row = rowOfNote(id); row >= 0) reveal(rowBox(row));
    const auto over = std::ranges::find(m_overNotes, id, &ShownNote::id);
    if (over == m_overNotes.end()) return;
    reveal(rowBox(m_rows.rowForPlaylistIndex(over->at)));
    const auto paper = papers().of(id);
    if (!paper || paper->box.empty()) return;
    reveal(paper->box);
    // It keeps to the part shown before a scroll sideways.
    if (m_offset.x > paper->box.x) document({paper->box.x, m_offset.y});
}

NotePapers PanelController::papers() const { return NotePapers(m_rows, paintState(), lineOf(stickyNoteFont(m_styled.displaySize))); }

const ShownNote *PanelController::noteOverTrackAt(Point inDocument) const {
    return m_overNotes.empty() ? nullptr : papers().overTrackAt(inDocument);
}

HasHeader PanelController::headersIn(const PlaylistRef &playlist) {
    if (!open() || m_session->current() != playlist) return [](size_t) { return false; };
    return [this](size_t at) { return m_rows.hasHeader((int64_t)at); };
}

// MARK: - A press on one

std::optional<uint64_t> PanelController::noteAt(Point inDocument) const {
    if (const ShownNote *over = noteOverTrackAt(inDocument)) return over->id;
    const std::optional<int64_t> note = notePressed(*m_list, inDocument);
    if (!note) return std::nullopt;
    return *note >= 0 && (size_t)*note < m_rowNotes.size() ? m_rowNotes[(size_t)*note].id : kNoNote;
}

// Before it is saved. The rows below move along.
void PanelController::showLook(uint64_t id, const NoteLook &look) {
    const auto note = std::ranges::find(m_notes, id, &ShownNote::id);
    if (note == m_notes.end()) return;
    note->look = look;
    placeNotes();
    m_dropRow = -1;
    reload();
}

void PanelController::dragCorner(Point at) {
    if (!m_noteHold.onCorner() || !showsNotes()) return;
    if (const auto look = m_noteHold.drag(papers(), at, lineOf(stickyNoteFont(m_styled.displaySize)))) showLook(*m_notePress, *look);
}

void PanelController::releaseNote(const PanelPointer &p) {
    const uint64_t note = *std::exchange(m_notePress, std::nullopt);   // before the editor, which may run the event loop
    showCornerCursor(m_view->isAt(p.at) ? std::optional(p.at) : std::nullopt);   // the corner may have stopped short of the mouse
    if (!showsNotes()) return;
    const NotePress::Outcome outcome = m_noteHold.end(papers(), m_list->toDocument(p.at), p.clicks);
    if (outcome.look) changeLook(note, *outcome.look);
    else if (outcome.edits) editNote(note);
}

void PanelController::changeLook(uint64_t id, const NoteLook &look) {
    const auto self = shared_from_this();   // what is said of a failure runs the event loop
    const std::optional<PlaylistRef> current = m_session->current();
    if (current && m_parts->callbacks && m_parts->noteDialogs) relook({m_parts, *current, weak_from_this()}, id, [&](NoteLook &now) { now = look; });
    // A new size is shown before it is saved: back to what is kept.
    if (open()) refreshNotes();
}

std::optional<Cursor> PanelController::cornerCursor(Point at) const {
    if (!showsNotes() || std::ranges::none_of(m_notes, &ShownNote::isSticky) || !m_view->isAt(at)) return std::nullopt;
    const Point point = m_list->toDocument(at);
    const auto note = noteAt(point);
    const auto paper = note ? papers().of(*note) : std::nullopt;
    if (!paper || paper->partAt(point) != NotePart::Corner) return std::nullopt;
    return paper->over ? Cursor::ResizeBottomLeft : Cursor::ResizeBottomRight;
}

// After the links have had their say: there is none on a note.
bool PanelController::showCornerCursor(std::optional<Point> at) {
    m_pointer = at;
    if (m_notePress || m_dragging) return false;   // it stays the one the mouse went down with
    const std::optional<Cursor> cursor = at ? cornerCursor(*at) : std::nullopt;
    const bool shown = std::exchange(m_cornerCursor, cursor.has_value());
    if (cursor) m_view->setCursor(PanelPart::List, *cursor);
    // Under another view the cursor is that one's.
    else if (shown && !m_links.handShown && (!at || m_view->isAt(*at))) m_view->setCursor(PanelPart::List, Cursor::Arrow);
    return cursor.has_value();
}

// The notes moved, not the mouse.
void PanelController::recheckCornerCursor() {
    if (m_pointer && (m_cornerCursor || showsNotes())) showCornerCursor(m_view->mouse().value_or(*m_pointer));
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
        menu.items = noteMenu(*note, canMove(true), canMove(false));
    });
    if (menu.items.empty()) return;
    menu.chosen = [notes, id](int chosen) {
        if (const NoteStyle *style = noteStyleChoice(chosen)) return restyle(notes, id, *style);
        switch (static_cast<NoteCommand>(chosen)) {
            case NoteCommand::Edit: edit(notes, id); break;
            case NoteCommand::MoveUp: move(notes, id, true); break;
            case NoteCommand::MoveDown: move(notes, id, false); break;
            case NoteCommand::Delete: askToDelete(notes, id); break;
            case NoteCommand::Over: turnOver(notes, id); break;
            case NoteCommand::Collapse: relook(notes, id, [](NoteLook &look) { look.collapsed = !look.collapsed; }); break;
            case NoteCommand::UsualSize:
                relook(notes, id, [](NoteLook &look) { look = {.collapsed = look.collapsed}; });
                break;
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
    const bool atEnd = command == TrackCommand::NoteAtEnd, over = command == TrackCommand::NoteOverTrack;
    const bool aboveTrack = over || command == TrackCommand::NoteAboveTrack;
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
        const uint64_t draft = there ? notes.store().beginDraft(notes.playlist, at, aboveTrack, over) : 0;
        if (draft == 0) {
            m_parts->noteDialogs->ask(noteNotAdded(), false, {});
        } else {
            write(notes, draft, newNoteForm(over));
        }
    });
    return true;
}

JL_COMPONENT_END
