//
//  PlaylistNotes.h
//  foo_simplaylist_mac
//
//  Notes between the tracks of a playlist, and where each one stands after the playlist changes (docs/NOTES.md of the
//  component). A note's place is a number from 0 to the track count: it stands directly above that track, or at the end.
//  The numbers are kept right by arithmetic at each change. When that can't be done, because the list was emptied and
//  filled again (which is what the host's undo does) or changed while nobody listened, a note is found again by the tracks
//  it stood between. Main thread only.
//
//  Tested by tests/PlaylistNotesTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

inline constexpr size_t kMaxNoteLength = 2000;  // characters
inline constexpr size_t kMaxNotes = 500;        // in one playlist

// The style drawn as a sheet of paper. Only it has a look, and only it can lie over its track.
inline constexpr std::string_view kStickyStyle = "sticky";

// A sticky note's paper: the text's lines it has room for, its width in points, and whether it is folded away.
struct NoteLook {
    static constexpr int kMinLines = 1, kMaxLines = 20;
    static constexpr int kMinWidth = 80, kMaxWidth = 1000;
    int lines = 2;
    int width = 250;
    bool collapsed = false;
    bool operator==(const NoteLook &) const = default;
};
// The nearest one allowed.
inline NoteLook allowedLook(NoteLook look) {
    look.lines = std::clamp(look.lines, NoteLook::kMinLines, NoteLook::kMaxLines);
    look.width = std::clamp(look.width, NoteLook::kMinWidth, NoteLook::kMaxWidth);
    return look;
}

// A track by its location. The path's bytes stay the playlist's until the list changes.
struct TrackAt {
    std::string_view path;
    uint32_t subsong = 0;
};

// The same, kept.
struct TrackKey {
    std::string path;
    uint32_t subsong = 0;
    bool operator==(const TrackKey &other) const { return subsong == other.subsong && path == other.path; }
};

// Whether both are one track. The UUID of a mac-volume:// path changes from mount to mount, so it isn't compared.
bool sameTrack(const TrackAt &a, const TrackAt &b);

// A playlist's tracks as they are now.
class NoteTracks {
public:
    virtual ~NoteTracks() = default;
    virtual size_t count() const = 0;
    virtual TrackAt at(size_t i) const = 0;
};

struct Note {
    uint64_t id = 0;  // this session's, never stored
    std::string words;
    std::string style;  // a name; one this version doesn't know is kept
    size_t at = 0;
    // Directly above its track, below that one's album or disc header if it has one; else above the header.
    bool underHeader = false;
    // It lies over its track and takes no row. Sticky notes only, and at the end, where there's no track, it has its row.
    bool over = false;
    NoteLook look;
    std::optional<TrackKey> next;  // the track below it, none at the end
    std::optional<TrackKey> prev;  // the track above it, none at the start
    bool lost = false;             // neither track was found: `at` is only its old number, and the keys are the old ones

    // The rest is never stored.
    bool atEnd = false;  // it was put at the end, or came to stand there; never when lost
    bool draft = false;  // being written in the editor: it moves like the others and isn't shown or saved
    size_t was = 0;      // `at` from before the list was emptied
    size_t order = 0;    // its position among the notes then
    size_t beyond = 0;   // lost: how far its old number is past the end of a list still being filled
};

struct NoteList {
    std::vector<Note> notes;  // by `at`; those at one place in display order, under a header later, over the track last
    size_t count = 0;         // the track count the places are right for
    // The list was emptied. Until notesSettle finds tracks in it, keys, `was` and `order` are those from before.
    bool refilling = false;
    bool placed = true;  // refilling: `at` is right for the tracks there now
};

// The places of a playlist's notes at a few recent states of it, so that an undo or redo, which empties the list and
// fills it, puts each note exactly where it was, also among repeated tracks. In memory only.
class NoteSnapshots {
public:
    void take(const NoteList &list, const NoteTracks &tracks);
    // False, and nothing changed, if the tracks aren't those of any state it has.
    bool restore(NoteList &list, const NoteTracks &tracks) const;
    // The user has put this note somewhere: no earlier state may move it back.
    void forget(uint64_t id);

private:
    static constexpr size_t kKept = 64;
    struct Place {
        uint64_t id;
        size_t at;
        bool underHeader;
        bool lost;
        bool atEnd;
    };
    struct State {
        uint64_t hash;
        size_t count;
        std::vector<Place> places;
    };
    std::vector<State> m_states;  // the latest last
};

// After a change of the playlist, with its tracks as they are now. The counts from before it must match list.count.
void notesAfterAdd(NoteList &list, size_t base, size_t added, const NoteTracks &tracks);
void notesAfterRemove(NoteList &list, const std::function<bool(size_t)> &removed, const NoteTracks &tracks);
// order[i] is where the track now at i was.
void notesAfterReorder(NoteList &list, const size_t *order, const NoteTracks &tracks);
void notesAfterReplace(NoteList &list, const NoteTracks &tracks);

// The keys of every note that isn't lost, read again from the tracks around it. Nothing in an empty list.
void notesRefreshKeys(NoteList &list, const NoteTracks &tracks);

// Places every note anew: at the end if it was there; else above its next track, below its previous one, or at its
// old number and lost. Compares with the keys and `was`. False if no key of any note is in the list.
bool notesFindAgain(NoteList &list, const NoteTracks &tracks);

// For a list just read from the playlist: sameCount says whether its count was the playlist's. Notes whose tracks
// aren't where they should be are found again.
void notesCheckLoaded(NoteList &list, const NoteTracks &tracks, bool sameCount);
// For a list read at the first change heard of, that change applied: `read` is as it was read, `gone` says of a track of
// before whether the change removed or replaced it, empty if it did neither. The list may have been reordered unheard
// before that, with the same count, so a note whose kept neighbour isn't beside it has them all found again.
void notesCheckFirstChange(NoteList &list, const NoteList &read, const std::function<bool(size_t)> &gone,
                           const NoteTracks &tracks);
// As notesCheckLoaded for a list whose count turned out wrong, a change having gone unheard.
void notesCheckMissed(NoteList &list, const NoteTracks &tracks);

// While refilling: places the notes among the tracks there are so far.
void notesPlace(NoteList &list, const NoteTracks &tracks, const NoteSnapshots &snapshots);
// The changes of one turn of the main queue are over: a filled list is no longer refilling. Takes the snapshot.
void notesSettle(NoteList &list, const NoteTracks &tracks, NoteSnapshots &snapshots);

// The user's own changes; call notesSettle first. False, and nothing changed, if there is no such note, or the text or
// number of notes isn't allowed.
bool noteTextAllowed(std::string_view words);
uint64_t noteAdd(NoteList &list, const std::string &words, const std::string &style, size_t at, const NoteTracks &tracks,
                 bool underHeader = false);
uint64_t noteAddDraft(NoteList &list, size_t at, const NoteTracks &tracks, bool underHeader = false, bool over = false);
// A style other than sticky puts a note that lay over its track directly above it.
bool noteEdit(NoteList &list, uint64_t id, const std::string &words, const std::string &style, const NoteTracks &tracks);
bool noteDelete(NoteList &list, uint64_t id);
bool noteSetLook(NoteList &list, uint64_t id, const NoteLook &look);
// Over its track, or directly above it. Refused for another style than sticky and at the end.
bool noteSetOver(NoteList &list, uint64_t id, bool over, const NoteTracks &tracks);
// Whether the track there has an album or disc header, which a note passes on its own.
using HasHeader = std::function<bool(size_t)>;
// Past one track, or first past a note at its place or the header there; over a track, to the next track.
bool noteCanMove(const NoteList &list, uint64_t id, bool up, const HasHeader &hasHeader);
bool noteMove(NoteList &list, uint64_t id, bool up, const NoteTracks &tracks, const HasHeader &hasHeader);

const Note *noteWithId(const NoteList &list, uint64_t id);
uint64_t newNoteId();

JL_COMPONENT_END
