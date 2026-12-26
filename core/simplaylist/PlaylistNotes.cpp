//
//  PlaylistNotes.cpp
//  foo_simplaylist_mac
//
//  See PlaylistNotes.h.
//

#include "PlaylistNotes.h"

#include <algorithm>
#include <unordered_map>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// A mac-volume:// path from the slash after its UUID. No other location starts with a slash, so none equals it.
std::string_view comparablePath(std::string_view path) {
    constexpr std::string_view kScheme = "mac-volume://";
    if (path.substr(0, kScheme.size()) != kScheme) return path;
    const size_t slash = path.find('/', kScheme.size());
    return slash == std::string_view::npos ? path : path.substr(slash);
}

TrackAt viewOf(const TrackKey &key) { return {key.path, key.subsong}; }
TrackKey keyOf(const TrackAt &track) { return {std::string(track.path), track.subsong}; }

struct TrackHash {
    size_t operator()(const TrackAt &track) const {
        return std::hash<std::string_view>()(comparablePath(track.path)) * 31 + track.subsong;
    }
};
struct TrackEqual {
    bool operator()(const TrackAt &a, const TrackAt &b) const { return sameTrack(a, b); }
};

uint64_t orderHash(const NoteTracks &tracks) {
    uint64_t hash = 0xcbf29ce484222325ULL;
    const size_t count = tracks.count();
    for (size_t i = 0; i < count; i++) {
        const TrackAt track = tracks.at(i);
        hash = (hash ^ std::hash<std::string_view>()(track.path)) * 0x100000001b3ULL;
        hash = (hash ^ track.subsong) * 0x100000001b3ULL;
        hash ^= hash >> 32;
    }
    return hash;
}

size_t distance(size_t a, size_t b) { return a > b ? a - b : b - a; }

// Where a note is among those of its track: 0 above the header, 1 under it, 2 over the track. The end has no sides.
int side(const Note &note, size_t count) { return note.at >= count ? 0 : note.over ? 2 : note.underHeader ? 1 : 0; }

void sortByPlace(NoteList &list) {
    const size_t count = list.count;
    std::stable_sort(list.notes.begin(), list.notes.end(), [count](const Note &a, const Note &b) {
        return a.at != b.at ? a.at < b.at : side(a, count) < side(b, count);
    });
}

void renumber(NoteList &list) {
    for (size_t i = 0; i < list.notes.size(); i++) list.notes[i].order = i;
}

std::vector<Note>::iterator findNote(NoteList &list, uint64_t id) {
    return std::find_if(list.notes.begin(), list.notes.end(), [id](const Note &note) { return note.id == id; });
}

void refreshNote(Note &note, const NoteTracks &tracks) {
    const size_t count = tracks.count();
    if (count == 0) return;
    note.atEnd = note.at == count;
    note.next = note.at < count ? std::optional<TrackKey>(keyOf(tracks.at(note.at))) : std::nullopt;
    note.prev = note.at > 0 ? std::optional<TrackKey>(keyOf(tracks.at(note.at - 1))) : std::nullopt;
}

// The user has decided where the note stands, so it is lost no more.
void pin(Note &note, const NoteTracks &tracks) {
    note.lost = false;
    note.beyond = 0;
    if (tracks.count() == 0) note.atEnd = !note.next;
    refreshNote(note, tracks);
}

// Whether the tracks around the note are those it was saved with.
bool stands(const Note &note, const NoteTracks &tracks) {
    const size_t count = tracks.count();
    if (note.lost) return true;
    if (note.atEnd) return note.at == count;
    if (note.next) return note.at < count && sameTrack(tracks.at(note.at), viewOf(*note.next));
    if (note.prev) return note.at > 0 && note.at <= count && sameTrack(tracks.at(note.at - 1), viewOf(*note.prev));
    return true;
}

// Placed under the last track, with a next track that isn't there: that one may still be on its way, in a list filled in
// several steps. Taken for an end note it would go along with the end, so it stays lost and goes on looking.
bool awaitsNext(const Note &note, bool aboveNext, size_t count) { return !aboveNext && note.next && note.at == count; }

// A lost note looks for its tracks among the ones an add brought.
void findLost(NoteList &list, size_t base, size_t added, const NoteTracks &tracks) {
    for (Note &note : list.notes) {
        if (!note.lost) continue;
        std::optional<size_t> aboveNext, belowPrev;
        const auto nearer = [&note](std::optional<size_t> &best, size_t place) {
            if (!best || distance(place, note.at) < distance(*best, note.at)) best = place;
        };
        for (size_t i = base; i < base + added; i++) {
            const TrackAt track = tracks.at(i);
            if (note.next && sameTrack(track, viewOf(*note.next))) nearer(aboveNext, i);
            if (note.prev && sameTrack(track, viewOf(*note.prev))) nearer(belowPrev, i + 1);
        }
        if (!aboveNext && !belowPrev) continue;
        note.at = aboveNext ? *aboveNext : *belowPrev;
        if (!aboveNext) note.underHeader = false;  // the header below it is another track's
        note.lost = awaitsNext(note, aboveNext.has_value(), tracks.count());
        note.beyond = 0;
    }
}

}  // namespace

bool sameTrack(const TrackAt &a, const TrackAt &b) {
    return a.subsong == b.subsong && comparablePath(a.path) == comparablePath(b.path);
}

void NoteSnapshots::take(const NoteList &list, const NoteTracks &tracks) {
    if (list.notes.empty() || tracks.count() == 0) return;
    State state{orderHash(tracks), tracks.count(), {}};
    for (const Note &note : list.notes) state.places.push_back({note.id, note.at, note.underHeader, note.lost, note.atEnd});
    m_states.erase(std::remove_if(m_states.begin(), m_states.end(),
                                 [&state](const State &old) { return old.hash == state.hash && old.count == state.count; }),
                  m_states.end());
    if (m_states.size() == kKept) m_states.erase(m_states.begin());
    m_states.push_back(std::move(state));
}

bool NoteSnapshots::restore(NoteList &list, const NoteTracks &tracks) const {
    const size_t count = tracks.count();
    const auto sameCount = [count](const State &state) { return state.count == count; };
    if (std::none_of(m_states.begin(), m_states.end(), sameCount)) return false;
    const uint64_t hash = orderHash(tracks);
    const auto state = std::find_if(m_states.begin(), m_states.end(), [&](const State &old) {
        return sameCount(old) && old.hash == hash;
    });
    if (state == m_states.end()) return false;

    // The notes it knows go into their own slots in its order; the rest, written since, are placed already.
    std::vector<size_t> slots;
    std::vector<Note> known;
    for (const Place &place : state->places) {
        const auto note = findNote(list, place.id);
        if (note == list.notes.end()) continue;
        slots.push_back((size_t)(note - list.notes.begin()));
        known.push_back(*note);
        known.back().at = place.at;
        known.back().underHeader = place.underHeader;
        known.back().lost = place.lost;
        known.back().atEnd = place.atEnd;
        known.back().beyond = 0;
    }
    std::sort(slots.begin(), slots.end());
    for (size_t i = 0; i < slots.size(); i++) list.notes[slots[i]] = std::move(known[i]);
    sortByPlace(list);
    return true;
}

void NoteSnapshots::forget(uint64_t id) {
    for (State &state : m_states) {
        state.places.erase(std::remove_if(state.places.begin(), state.places.end(),
                                          [id](const Place &place) { return place.id == id; }),
                           state.places.end());
    }
}

void notesAfterAdd(NoteList &list, size_t base, size_t added, const NoteTracks &tracks) {
    const bool appended = base == list.count;
    list.count = tracks.count();
    if (list.refilling) {
        list.placed = false;
        return;
    }
    for (Note &note : list.notes) {
        if (note.at < base) continue;
        // A lost note at the end isn't an end note: it goes on to its old number, not along with the end.
        const size_t moved = note.lost && appended ? std::min(added, note.beyond) : added;
        note.at += moved;
        note.beyond -= std::min(note.beyond, moved);
    }
    findLost(list, base, added, tracks);
    sortByPlace(list);
    notesRefreshKeys(list, tracks);
}

void notesAfterRemove(NoteList &list, const std::function<bool(size_t)> &removed, const NoteTracks &tracks) {
    const size_t before = list.count;
    list.count = tracks.count();
    if (list.count == 0 && !list.refilling) {
        for (Note &note : list.notes) note.was = note.at + note.beyond;
        renumber(list);
        list.refilling = true;
    }
    if (list.refilling) {
        list.placed = list.count == 0;
        if (list.placed) {
            for (Note &note : list.notes) note.at = 0;
        }
        return;
    }
    size_t track = 0, below = 0;
    for (Note &note : list.notes) {
        for (; track < note.at; track++) below += removed(track) ? 1 : 0;
        // Its track is gone, and the next one's header isn't the note's: it stays above that.
        if (note.at < before && removed(note.at)) note.underHeader = false;
        note.at -= below;
    }
    sortByPlace(list);
    notesRefreshKeys(list, tracks);
}

void notesAfterReorder(NoteList &list, const size_t *order, const NoteTracks &tracks) {
    if (list.refilling) {
        list.placed = list.count == 0;
        return;
    }
    std::vector<size_t> now(list.count + 1, list.count);
    for (size_t i = 0; i < list.count; i++) {
        if (order[i] < list.count) now[order[i]] = i;
    }
    for (Note &note : list.notes) note.at = now[note.at];
    sortByPlace(list);
    notesRefreshKeys(list, tracks);
}

void notesAfterReplace(NoteList &list, const NoteTracks &tracks) {
    if (list.refilling) {
        list.placed = list.count == 0;
        return;
    }
    notesRefreshKeys(list, tracks);
}

void notesRefreshKeys(NoteList &list, const NoteTracks &tracks) {
    for (Note &note : list.notes) {
        if (!note.lost) refreshNote(note, tracks);
    }
}

bool notesFindAgain(NoteList &list, const NoteTracks &tracks) {
    const size_t count = tracks.count();
    list.count = count;
    std::unordered_map<TrackAt, std::vector<size_t>, TrackHash, TrackEqual> wanted;
    for (const Note &note : list.notes) {
        if (note.next) wanted[viewOf(*note.next)];
        if (note.prev) wanted[viewOf(*note.prev)];
    }
    bool any = false;
    for (size_t i = 0; i < count && !wanted.empty(); i++) {
        const auto found = wanted.find(tracks.at(i));
        if (found == wanted.end()) continue;
        found->second.push_back(i);
        any = true;
    }

    for (Note &note : list.notes) {
        note.beyond = 0;
        if (note.atEnd) {
            note.at = count;
            continue;
        }
        std::optional<size_t> place;
        bool above = false;
        if (note.next) {
            // Of several, the one with the previous track before it, then the nearest to the old place.
            std::pair<bool, size_t> best;
            for (const size_t i : wanted.find(viewOf(*note.next))->second) {
                const bool between = note.prev ? i > 0 && sameTrack(tracks.at(i - 1), viewOf(*note.prev)) : i == 0;
                const std::pair<bool, size_t> rank(!between, distance(i, note.was));
                if (place && !(rank < best)) continue;
                place = i;
                best = rank;
            }
            above = place.has_value();
        }
        if (!place && note.prev) {
            for (const size_t i : wanted.find(viewOf(*note.prev))->second) {
                if (!place || distance(i + 1, note.was) < distance(*place, note.was)) place = i + 1;
            }
        }
        note.at = place ? *place : std::min(note.was, count);
        if (place && !above) note.underHeader = false;
        note.beyond = place ? 0 : note.was - note.at;
        note.lost = !place || awaitsNext(note, above, count);
    }
    std::stable_sort(list.notes.begin(), list.notes.end(), [](const Note &a, const Note &b) { return a.order < b.order; });
    sortByPlace(list);
    return any;
}

void notesCheckLoaded(NoteList &list, const NoteTracks &tracks, bool sameCount) {
    list.count = tracks.count();
    list.refilling = list.count == 0;
    list.placed = true;
    renumber(list);
    if (list.refilling) {
        for (Note &note : list.notes) note.at = 0;
        return;
    }
    for (Note &note : list.notes) {
        note.at = std::min(note.at, list.count);
        if (sameCount) note.was = note.at;
    }
    const bool allStand = std::all_of(list.notes.begin(), list.notes.end(),
                                      [&tracks](const Note &note) { return stands(note, tracks); });
    if (!allStand) {
        std::vector<Note> before = list.notes;
        if (!notesFindAgain(list, tracks) && sameCount) {
            // Every path changed at once, as when a folder or a disk is renamed. The numbers are still right.
            list.notes = std::move(before);
        }
    }
    notesRefreshKeys(list, tracks);
}

void notesCheckFirstChange(NoteList &list, const NoteList &read, const std::function<bool(size_t)> &gone,
                           const NoteTracks &tracks) {
    if (list.refilling) return;
    const auto isGone = [&](size_t i) { return gone && i < read.count && gone(i); };
    bool stale = false;
    NoteList again = list;
    renumber(again);
    for (Note &note : again.notes) {
        const Note &old = *noteWithId(read, note.id);
        if (!old.lost && !old.atEnd) {
            if (old.next && !isGone(old.at)) {
                stale = stale || note.at >= list.count || !sameTrack(tracks.at(note.at), viewOf(*old.next));
            } else if (isGone(old.at) && old.prev && old.at > 0 && !isGone(old.at - 1)) {
                stale = stale || note.at == 0 || !sameTrack(tracks.at(note.at - 1), viewOf(*old.prev));
            }
        }
        note.was = note.at + note.beyond;
        note.next = old.next;
        note.prev = old.prev;
        note.lost = old.lost;
        note.atEnd = old.atEnd;
    }
    // With no key found every path has changed at once, and the change was right for the numbers.
    if (!stale || !notesFindAgain(again, tracks)) return;
    list = std::move(again);
    notesRefreshKeys(list, tracks);
}

void notesCheckMissed(NoteList &list, const NoteTracks &tracks) {
    if (!list.refilling) {
        for (Note &note : list.notes) note.was = note.at + note.beyond;
    }
    notesCheckLoaded(list, tracks, false);
}

void notesPlace(NoteList &list, const NoteTracks &tracks, const NoteSnapshots &snapshots) {
    if (!list.refilling || list.placed) return;
    list.placed = true;
    // First by the keys, for the notes a snapshot doesn't know.
    notesFindAgain(list, tracks);
    snapshots.restore(list, tracks);
}

void notesSettle(NoteList &list, const NoteTracks &tracks, NoteSnapshots &snapshots) {
    if (list.refilling && list.count > 0) {
        notesPlace(list, tracks, snapshots);
        list.refilling = false;
        notesRefreshKeys(list, tracks);
    }
    snapshots.take(list, tracks);
}

bool noteTextAllowed(std::string_view words) {
    size_t characters = 0;
    bool blank = true;
    for (const char c : words) {
        if (((unsigned char)c & 0xC0) != 0x80) characters++;
        if (c != ' ' && c != '\n' && c != '\r' && c != '\t') blank = false;
    }
    return !blank && characters <= kMaxNoteLength;
}

uint64_t newNoteId() {
    static uint64_t last = 0;  // main thread only, as all of this is
    return ++last;
}

namespace {

uint64_t insertNote(NoteList &list, Note note, size_t at, const NoteTracks &tracks) {
    if (list.notes.size() >= kMaxNotes) return 0;
    note.id = newNoteId();
    note.at = std::min(at, list.count);
    note.was = note.at;
    note.atEnd = note.at == list.count;
    refreshNote(note, tracks);
    const uint64_t id = note.id;
    list.notes.push_back(std::move(note));
    sortByPlace(list);
    renumber(list);
    return id;
}

}  // namespace

uint64_t noteAdd(NoteList &list, const std::string &words, const std::string &style, size_t at, const NoteTracks &tracks,
                 bool underHeader) {
    if (!noteTextAllowed(words)) return 0;
    Note note;
    note.words = words;
    note.style = style;
    note.underHeader = underHeader;
    return insertNote(list, std::move(note), at, tracks);
}

uint64_t noteAddDraft(NoteList &list, size_t at, const NoteTracks &tracks, bool underHeader, bool over) {
    Note note;
    note.draft = true;
    note.over = over;
    note.underHeader = underHeader;
    return insertNote(list, std::move(note), at, tracks);
}

bool noteEdit(NoteList &list, uint64_t id, const std::string &words, const std::string &style, const NoteTracks &tracks) {
    const auto note = findNote(list, id);
    if (note == list.notes.end() || !noteTextAllowed(words)) return false;
    note->words = words;
    note->style = style;
    note->draft = false;
    if (note->lost) pin(*note, tracks);
    if (note->over && style != kStickyStyle) {
        note->over = false;
        note->underHeader = true;
        sortByPlace(list);
        renumber(list);
    }
    return true;
}

bool noteSetLook(NoteList &list, uint64_t id, const NoteLook &look) {
    const auto note = findNote(list, id);
    if (note == list.notes.end()) return false;
    note->look = allowedLook(look);
    return true;
}

bool noteSetOver(NoteList &list, uint64_t id, bool over, const NoteTracks &tracks) {
    const auto note = findNote(list, id);
    if (note == list.notes.end() || note->style != kStickyStyle || (over && note->at >= list.count)) return false;
    note->over = over;
    note->underHeader = true;
    pin(*note, tracks);
    sortByPlace(list);
    renumber(list);
    return true;
}

bool noteDelete(NoteList &list, uint64_t id) {
    const auto note = findNote(list, id);
    if (note == list.notes.end()) return false;
    list.notes.erase(note);
    return true;
}

bool noteCanMove(const NoteList &list, uint64_t id, bool up, const HasHeader &hasHeader) {
    const Note *note = noteWithId(list, id);
    if (!note) return false;
    if (side(*note, list.count) == 2) return up ? note->at > 0 : note->at + 1 < list.count;
    if (!up) return note != &list.notes.back() || note->at < list.count;
    return note != &list.notes.front() || note->at > 0 || (side(*note, list.count) == 1 && hasHeader(0));
}

bool noteMove(NoteList &list, uint64_t id, bool up, const NoteTracks &tracks, const HasHeader &hasHeader) {
    if (!noteCanMove(list, id, up, hasHeader)) return false;
    auto note = findNote(list, id);
    if (side(*note, list.count) == 2) {
        note->at += up ? -1 : 1;
        pin(*note, tracks);
        sortByPlace(list);
        renumber(list);
        return true;
    }
    const auto past = up ? note - (note == list.notes.begin() ? 0 : 1) : note + 1;
    const bool passesNote = past != note && past != list.notes.end() && past->at == note->at &&
                            side(*past, list.count) != 2;
    const bool header = note->at < list.count && hasHeader(note->at);
    const int here = side(*note, list.count);
    if (header && here == (up ? 1 : 0) && !(passesNote && side(*past, list.count) == here)) {
        note->underHeader = !up;
    } else if (passesNote) {
        note->underHeader = past->underHeader;
        std::iter_swap(note, past);
        note = past;
    } else {
        // Among the notes at the new place it's the nearest to the track it passed.
        note->at += up ? -1 : 1;
        note->underHeader = up;
    }
    pin(*note, tracks);
    sortByPlace(list);
    renumber(list);
    return true;
}

const Note *noteWithId(const NoteList &list, uint64_t id) {
    for (const Note &note : list.notes) {
        if (note.id == id) return &note;
    }
    return nullptr;
}

JL_COMPONENT_END
