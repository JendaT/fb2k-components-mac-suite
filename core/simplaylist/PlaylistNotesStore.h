//
//  PlaylistNotesStore.h
//  foo_simplaylist_mac
//
//  Every playlist's notes, kept right as the playlists change and saved in a property of each (docs/NOTES.md of the
//  component). Told of every item event, shown or not. A playlist without notes costs one map lookup an event, and no
//  property is ever written to a playlist that never had a note. fb2k/PlaylistNotesService.h is the host on foobar2000.
//  Main thread only.
//
//  Tested by tests/PlaylistNotesStoreTests.cpp.
//

#pragma once

#include "PlaylistNotes.h"
#include "PlaylistRef.h"

#include <functional>
#include <memory>
#include <string>
#include <unordered_map>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// What the store asks of foobar2000. Any property call may throw.
class NotesHost {
public:
    virtual ~NotesHost() = default;
    virtual bool exists(const PlaylistRef &ref) = 0;
    // False for the Browser and Now Playing, whose contents the router replaces.
    virtual bool takesNotes(const PlaylistRef &ref) = 0;
    // Empty for a playlist that is gone. Good until the playlist changes.
    virtual std::unique_ptr<NoteTracks> tracks(const PlaylistRef &ref) = 0;
    virtual bool hasProperty(const PlaylistRef &ref) = 0;
    virtual std::string readProperty(const PlaylistRef &ref) = 0;
    virtual void writeProperty(const PlaylistRef &ref, const std::string &bytes) = 0;
    virtual void removeProperty(const PlaylistRef &ref) = 0;
    // On the main queue after so many seconds, 0 for its next turn.
    virtual void later(double seconds, std::function<void()> work) = 0;
    virtual void log(const std::string &line) = 0;
};

enum class NoteSave {
    Saved,
    Refused,  // the text or the number of notes isn't allowed
    Failed,   // the host didn't take it: nothing has changed
    Gone,     // the playlist or the note isn't there any more
};

enum class NotesAllowed {
    Yes,
    NotHere,     // the Browser, Now Playing or a playlist that is gone
    Unreadable,  // written by a newer version, or damaged: it's left as it is
    Full,
};

class PlaylistNotesStore {
public:
    explicit PlaylistNotesStore(NotesHost &host) : m_host(host) {}

    // Item events, inside the host's callback, once the playlist has changed. Only reads the host.
    void itemsAdded(const PlaylistRef &ref, size_t base, size_t added);
    void itemsRemoved(const PlaylistRef &ref, const std::function<bool(size_t)> &removed, size_t oldCount);
    void itemsReordered(const PlaylistRef &ref, const size_t *order, size_t count);
    void itemsReplaced(const PlaylistRef &ref, const std::function<bool(size_t)> &replaced);
    void playlistsRemoved();

    // The notes to show, in order, without drafts.
    std::vector<Note> notesOf(const PlaylistRef &ref);
    NotesAllowed allowed(const PlaylistRef &ref);

    // The user's changes, each saved at once and read back. If that fails the notes are as they were.
    NoteSave edit(const PlaylistRef &ref, uint64_t id, const std::string &words, const std::string &style);
    NoteSave remove(const PlaylistRef &ref, uint64_t id);
    NoteSave setLook(const PlaylistRef &ref, uint64_t id, const NoteLook &look);
    NoteSave setOver(const PlaylistRef &ref, uint64_t id, bool over);
    NoteSave move(const PlaylistRef &ref, uint64_t id, bool up, const HasHeader &hasHeader);
    bool canMove(const PlaylistRef &ref, uint64_t id, bool up, const HasHeader &hasHeader);
    // A place for a note still being written, which moves with the playlist's changes. edit() makes a note of it. 0 if
    // the playlist takes no note.
    uint64_t beginDraft(const PlaylistRef &ref, size_t at, bool underHeader = false, bool over = false);
    void dropDraft(const PlaylistRef &ref, uint64_t id);

    // on_quit: what is still to be saved is saved now, and nothing is written later.
    void flushForQuit();

private:
    enum class State { None, Loaded, Unreadable };
    struct Entry {
        State state = State::None;
        NoteList list;
        NoteSnapshots snapshots;
        std::string saved;  // the property's bytes; empty for none
        bool unsure = false;  // a write failed, so the property may hold neither `saved` nor what was written
        bool dirty = false;
        bool settling = false;  // its turn's end is queued
    };

    // One item event: apply does its arithmetic, on a list whose places were right for countBefore tracks. gone: which of
    // those tracks it removed or replaced, empty for neither.
    void event(const PlaylistRef &ref, const std::function<size_t(size_t)> &countBefore, const std::function<bool(size_t)> &gone,
               const std::function<void(NoteList &, const NoteTracks &)> &apply);
    // Null for a playlist without readable notes. Right for the tracks as they are now.
    Entry *current(const PlaylistRef &ref);
    // Reads the property into the entry, places unchecked.
    void load(const PlaylistRef &ref, Entry &entry);
    void changed(const PlaylistRef &ref, Entry &entry);
    void settle(Entry &entry, const NoteTracks &tracks);
    void armWrite();
    void writeDirty();
    void write(const PlaylistRef &ref, Entry &entry, bool readBack);
    NoteSave change(const PlaylistRef &ref, const std::function<NoteSave(Entry &, const NoteTracks &)> &apply);

    NotesHost &m_host;
    std::unordered_map<PlaylistRef, Entry, PlaylistRefHash> m_entries;
    bool m_writeArmed = false;
    bool m_changedSinceArmed = false;
    bool m_quitting = false;
    // Work queued with the host checks this, in case the store is gone first.
    std::shared_ptr<bool> m_alive = std::make_shared<bool>(true);
};

JL_COMPONENT_END
