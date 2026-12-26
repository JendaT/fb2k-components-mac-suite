//
//  PlaylistNotesStore.cpp
//  foo_simplaylist_mac
//
//  See PlaylistNotesStore.h.
//

#include "PlaylistNotesStore.h"

#include "PlaylistNotesCodec.h"

#include <algorithm>
#include <exception>
#include <stdexcept>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// Places are written this long after a change, so a run of edits writes once.
constexpr double kWriteDelay = 1.0;

bool isDraft(const Note &note) { return note.draft; }

// Runs work and says what stopped it, nothing if nothing did.
std::optional<std::string> failureOf(const std::function<void()> &work) {
    try {
        work();
        return std::nullopt;
    } catch (const std::exception &e) {
        return std::string(e.what());
    } catch (...) {
        return std::string("unknown exception");
    }
}

}  // namespace

void PlaylistNotesStore::load(const PlaylistRef &ref, Entry &entry) {
    entry = Entry();
    std::optional<std::string> failure = failureOf([&] {
        entry.saved = m_host.readProperty(ref);
        if (entry.saved.empty()) return;  // no bytes hold no note
        std::optional<NoteList> list = decodeNotes(entry.saved);
        if (!list) throw std::runtime_error("not in a form this version reads");
        entry.list = std::move(*list);
        entry.list.refilling = entry.list.count == 0;
        entry.state = State::Loaded;
    });
    if (!failure) return;
    entry = Entry();
    entry.state = State::Unreadable;
    m_host.log("The notes of playlist " + ref.toString() + " can't be read, so they aren't shown or changed: " + *failure);
}

void PlaylistNotesStore::event(const PlaylistRef &ref, const std::function<size_t(size_t)> &countBefore,
                               const std::function<bool(size_t)> &gone,
                               const std::function<void(NoteList &, const NoteTracks &)> &apply) {
    if (m_quitting) return;
    const auto known = m_entries.find(ref);
    const bool fresh = known == m_entries.end();
    if (!fresh && known->second.state != State::Loaded) return;
    if (!fresh && !m_host.takesNotes(ref)) {
        // It has become the Browser or Now Playing since. The property keeps the notes as last saved, and none follows
        // what the router puts here.
        m_entries.erase(known);
        return;
    }
    if (fresh && (!m_host.takesNotes(ref) || !m_host.hasProperty(ref))) {
        m_entries[ref];  // None, until a show asks again
        return;
    }
    Entry &entry = m_entries[ref];
    // What the property says is from before this event, as the event comes first.
    if (fresh) load(ref, entry);
    if (entry.state != State::Loaded) return;

    const std::unique_ptr<NoteTracks> tracks = m_host.tracks(ref);
    if (entry.list.count != countBefore(tracks->count())) {
        if (fresh) notesCheckLoaded(entry.list, *tracks, false);
        else notesCheckMissed(entry.list, *tracks);
    } else {
        const NoteList read = fresh ? entry.list : NoteList();
        apply(entry.list, *tracks);
        if (fresh) notesCheckFirstChange(entry.list, read, gone, *tracks);
    }
    changed(ref, entry);
}

void PlaylistNotesStore::itemsAdded(const PlaylistRef &ref, size_t base, size_t added) {
    event(ref, [added](size_t now) { return now - std::min(now, added); }, {},
          [=](NoteList &list, const NoteTracks &tracks) { notesAfterAdd(list, base, added, tracks); });
}

void PlaylistNotesStore::itemsRemoved(const PlaylistRef &ref, const std::function<bool(size_t)> &removed, size_t oldCount) {
    event(ref, [oldCount](size_t) { return oldCount; }, removed,
          [&removed](NoteList &list, const NoteTracks &tracks) { notesAfterRemove(list, removed, tracks); });
}

void PlaylistNotesStore::itemsReordered(const PlaylistRef &ref, const size_t *order, size_t count) {
    event(ref, [count](size_t) { return count; }, {},
          [order](NoteList &list, const NoteTracks &tracks) { notesAfterReorder(list, order, tracks); });
}

void PlaylistNotesStore::itemsReplaced(const PlaylistRef &ref, const std::function<bool(size_t)> &replaced) {
    event(ref, [](size_t now) { return now; }, replaced,
          [](NoteList &list, const NoteTracks &tracks) { notesAfterReplace(list, tracks); });
}

void PlaylistNotesStore::playlistsRemoved() {
    for (auto entry = m_entries.begin(); entry != m_entries.end();) {
        entry = m_host.exists(entry->first) ? std::next(entry) : m_entries.erase(entry);
    }
}

PlaylistNotesStore::Entry *PlaylistNotesStore::current(const PlaylistRef &ref) {
    if (!m_host.takesNotes(ref)) return nullptr;
    const auto known = m_entries.find(ref);
    if (known == m_entries.end() || known->second.state == State::None) {
        // Asked at each show: a restored playlist's property may come after its first events.
        if (!m_host.hasProperty(ref)) return nullptr;
        Entry &entry = m_entries[ref];
        load(ref, entry);
        if (entry.state != State::Loaded) return nullptr;
        const std::unique_ptr<NoteTracks> tracks = m_host.tracks(ref);
        notesCheckLoaded(entry.list, *tracks, entry.list.count == tracks->count());
        entry.snapshots.take(entry.list, *tracks);
        // Written again only if a place or a key isn't what it was.
        if (encodeNotes(entry.list) != entry.saved) changed(ref, entry);
        return &entry;
    }
    Entry &entry = known->second;
    if (entry.state != State::Loaded) return nullptr;
    const std::unique_ptr<NoteTracks> tracks = m_host.tracks(ref);
    if (tracks->count() != entry.list.count) {
        notesCheckMissed(entry.list, *tracks);
        changed(ref, entry);
    }
    notesPlace(entry.list, *tracks, entry.snapshots);
    return &entry;
}

std::vector<Note> PlaylistNotesStore::notesOf(const PlaylistRef &ref) {
    const Entry *entry = current(ref);
    if (!entry) return {};
    std::vector<Note> notes = entry->list.notes;
    notes.erase(std::remove_if(notes.begin(), notes.end(), isDraft), notes.end());
    return notes;
}

NotesAllowed PlaylistNotesStore::allowed(const PlaylistRef &ref) {
    if (m_quitting || !m_host.exists(ref) || !m_host.takesNotes(ref)) return NotesAllowed::NotHere;
    if (const Entry *entry = current(ref)) {
        return entry->list.notes.size() < kMaxNotes ? NotesAllowed::Yes : NotesAllowed::Full;
    }
    const auto known = m_entries.find(ref);
    return known != m_entries.end() && known->second.state == State::Unreadable ? NotesAllowed::Unreadable
                                                                               : NotesAllowed::Yes;
}

void PlaylistNotesStore::settle(Entry &entry, const NoteTracks &tracks) {
    if (tracks.count() != entry.list.count) notesCheckMissed(entry.list, tracks);
    notesSettle(entry.list, tracks, entry.snapshots);
}

void PlaylistNotesStore::changed(const PlaylistRef &ref, Entry &entry) {
    entry.dirty = true;
    armWrite();
    if (entry.settling || m_quitting) return;
    entry.settling = true;
    m_host.later(0, [this, ref, alive = std::weak_ptr<bool>(m_alive)] {
        if (alive.expired() || m_quitting) return;
        const auto known = m_entries.find(ref);
        if (known == m_entries.end()) return;
        known->second.settling = false;
        if (known->second.state == State::Loaded && m_host.exists(ref)) settle(known->second, *m_host.tracks(ref));
    });
}

void PlaylistNotesStore::armWrite() {
    if (m_quitting) return;
    m_changedSinceArmed = m_writeArmed;
    if (m_writeArmed) return;
    m_writeArmed = true;
    m_host.later(kWriteDelay, [this, alive = std::weak_ptr<bool>(m_alive)] {
        if (alive.expired() || m_quitting) return;
        m_writeArmed = false;
        if (m_changedSinceArmed) armWrite();
        else writeDirty();
    });
}

void PlaylistNotesStore::writeDirty() {
    for (auto entry = m_entries.begin(); entry != m_entries.end();) {
        const PlaylistRef &ref = entry->first;
        Entry &notes = entry->second;
        // The Browser and Now Playing keep what was saved before they became that.
        if (!m_host.exists(ref) || (notes.dirty && !m_host.takesNotes(ref))) {
            entry = m_entries.erase(entry);
            continue;
        }
        if (notes.state == State::Loaded && notes.dirty) {
            const std::optional<std::string> failure = failureOf([&] {
                settle(notes, *m_host.tracks(ref));
                write(ref, notes, false);
            });
            // Still dirty, so the next change or quitting tries again.
            if (failure) m_host.log("The places of the notes of playlist " + ref.toString() + " weren't saved: " + *failure);
        }
        ++entry;
    }
}

void PlaylistNotesStore::write(const PlaylistRef &ref, Entry &entry, bool readBack) {
    const bool none = std::all_of(entry.list.notes.begin(), entry.list.notes.end(), isDraft);
    std::string bytes;
    if (!none) {
        std::optional<std::string> encoded = encodeNotes(entry.list);
        if (!encoded) throw std::runtime_error("a note's text can't be written");
        bytes = std::move(*encoded);
    }
    if (entry.unsure || bytes != entry.saved) {
        entry.unsure = true;
        if (none) m_host.removeProperty(ref);
        else m_host.writeProperty(ref, bytes);
        if (readBack && (none ? m_host.hasProperty(ref) : m_host.readProperty(ref) != bytes)) {
            throw std::runtime_error("the playlist doesn't hold what was written");
        }
        entry.unsure = false;
        entry.saved = std::move(bytes);
    }
    entry.dirty = false;
    if (entry.list.notes.empty()) {
        const bool settling = entry.settling;
        entry = Entry();  // None: a playlist without notes again
        entry.settling = settling;
    }
}

NoteSave PlaylistNotesStore::change(const PlaylistRef &ref,
                                    const std::function<NoteSave(Entry &, const NoteTracks &)> &apply) {
    if (m_quitting || !m_host.exists(ref)) return NoteSave::Gone;
    Entry *entry = current(ref);
    // A draft in a playlist without the property yet has its entry all the same.
    if (!entry) return NoteSave::Gone;
    const std::unique_ptr<NoteTracks> tracks = m_host.tracks(ref);
    settle(*entry, *tracks);
    const NoteList list = entry->list;
    const NoteSnapshots snapshots = entry->snapshots;
    const NoteSave outcome = apply(*entry, *tracks);
    if (outcome != NoteSave::Saved) return outcome;
    entry->snapshots.take(entry->list, *tracks);
    const std::optional<std::string> failure = failureOf([&] { write(ref, *entry, true); });
    if (!failure) return NoteSave::Saved;
    entry->list = list;
    entry->snapshots = snapshots;
    // What it held before is written again, in case the host took part of it.
    entry->dirty = true;
    armWrite();
    m_host.log("A note of playlist " + ref.toString() + " wasn't saved: " + *failure);
    return NoteSave::Failed;
}

NoteSave PlaylistNotesStore::edit(const PlaylistRef &ref, uint64_t id, const std::string &words, const std::string &style) {
    return change(ref, [&](Entry &entry, const NoteTracks &tracks) {
        const Note *note = noteWithId(entry.list, id);
        if (!note) return NoteSave::Gone;
        const bool wasLost = note->lost;
        if (!noteEdit(entry.list, id, words, style, tracks)) return NoteSave::Refused;
        if (wasLost) entry.snapshots.forget(id);
        return NoteSave::Saved;
    });
}

NoteSave PlaylistNotesStore::remove(const PlaylistRef &ref, uint64_t id) {
    return change(ref, [&](Entry &entry, const NoteTracks &) {
        return noteDelete(entry.list, id) ? NoteSave::Saved : NoteSave::Gone;
    });
}

NoteSave PlaylistNotesStore::setLook(const PlaylistRef &ref, uint64_t id, const NoteLook &look) {
    return change(ref, [&](Entry &entry, const NoteTracks &) {
        return noteSetLook(entry.list, id, look) ? NoteSave::Saved : NoteSave::Gone;
    });
}

NoteSave PlaylistNotesStore::setOver(const PlaylistRef &ref, uint64_t id, bool over) {
    return change(ref, [&](Entry &entry, const NoteTracks &tracks) {
        if (!noteWithId(entry.list, id)) return NoteSave::Gone;
        if (!noteSetOver(entry.list, id, over, tracks)) return NoteSave::Refused;
        entry.snapshots.forget(id);
        return NoteSave::Saved;
    });
}

NoteSave PlaylistNotesStore::move(const PlaylistRef &ref, uint64_t id, bool up, const HasHeader &hasHeader) {
    return change(ref, [&](Entry &entry, const NoteTracks &tracks) {
        if (!noteWithId(entry.list, id)) return NoteSave::Gone;
        if (!noteMove(entry.list, id, up, tracks, hasHeader)) return NoteSave::Refused;
        entry.snapshots.forget(id);
        return NoteSave::Saved;
    });
}

bool PlaylistNotesStore::canMove(const PlaylistRef &ref, uint64_t id, bool up, const HasHeader &hasHeader) {
    const Entry *entry = current(ref);
    return entry && noteCanMove(entry->list, id, up, hasHeader);
}

uint64_t PlaylistNotesStore::beginDraft(const PlaylistRef &ref, size_t at, bool underHeader, bool over) {
    if (allowed(ref) != NotesAllowed::Yes) return 0;
    const std::unique_ptr<NoteTracks> tracks = m_host.tracks(ref);
    Entry &entry = m_entries[ref];
    if (entry.state == State::None) {
        entry.state = State::Loaded;
        entry.list.count = tracks->count();
    }
    settle(entry, *tracks);
    return noteAddDraft(entry.list, at, *tracks, underHeader, over);
}

void PlaylistNotesStore::dropDraft(const PlaylistRef &ref, uint64_t id) {
    const auto known = m_entries.find(ref);
    if (known == m_entries.end()) return;
    Entry &entry = known->second;
    const Note *note = noteWithId(entry.list, id);
    if (!note || !note->draft) return;
    noteDelete(entry.list, id);
    if (entry.list.notes.empty() && entry.saved.empty() && !entry.unsure) m_entries.erase(known);
}

void PlaylistNotesStore::flushForQuit() {
    if (m_quitting) return;
    writeDirty();
    m_quitting = true;
}

JL_COMPONENT_END
