//
//  KindMarks.h
//  foo_simplaylist_mac
//
//  The playlists that the suite's kinds key marks (common/PlaylistKinds.h), as SimPlaylist reads and writes it.
//
//  Header-only. Tested by tests/KindMarksTests.cpp.
//

#pragma once

#include "KindStyle.h"
#include "PlaylistRef.h"
#include "common/PlaylistKinds.h"

#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// The playlists the kinds key marks, by family (A.6's reader rules): linked:* and radio:* (S50), whatever the detail;
// other families ignored. kinds::parse has dropped malformed lines, comments and duplicates already.
struct MarkedPlaylists {
    std::unordered_set<PlaylistRef, PlaylistRefHash> linked;
    std::unordered_set<PlaylistRef, PlaylistRefHash> radio;

    bool operator==(const MarkedPlaylists &) const = default;
};
inline MarkedPlaylists markedPlaylists(std::string_view marks) {
    MarkedPlaylists marked;
    for (const kinds::Mark &mark : kinds::parse(marks)) {
        const std::string family = kinds::family(mark.kind);
        if (family != kinds::kLinkedFamily && family != kinds::kRadioFamily) continue;
        const std::optional<PlaylistRef> ref = PlaylistRef::parse(mark.guid);
        if (ref) (family == kinds::kLinkedFamily ? marked.linked : marked.radio).insert(*ref);
    }
    return marked;
}

// The key's text once saved is marked kind, of the radio family (S50): SimPlaylist is that family's one writer. Its other
// radios keep their marks, a playlist's that is gone too, as the host may bring it back (R12); the
// other families' are kept by replaceFamily.
inline std::string withRadioMark(std::string_view marks, const PlaylistRef &saved, std::string_view kind) {
    std::vector<kinds::Mark> radios;
    for (kinds::Mark &mark : kinds::parse(marks)) {
        if (kinds::family(mark.kind) == kinds::kRadioFamily) radios.push_back(std::move(mark));
    }
    radios.push_back({saved.toString(), std::string(kind)});
    return kinds::replaceFamily(marks, kinds::kRadioFamily, radios);
}

// The reader's map (A.6): the key's text as last read and the marked playlists it gives. A text equal to the last is not
// parsed again; another text is, and says whether a set changed, which is when panels have to re-resolve.
class KindsMap {
public:
    enum class Take {
        First,      // the first read: nothing resolved before it, so nothing to tell
        Same,       // the text as last read, not parsed
        Unchanged,  // another text, the same marked playlists
        Changed,    // the marked playlists changed
    };

    Take take(std::string_view marks) {
        if (m_read && marks == m_text) return Take::Same;
        MarkedPlaylists marked = markedPlaylists(marks);
        const bool first = !m_read;
        const bool changed = !(marked == m_marked);
        m_read = true;
        m_text.assign(marks);
        m_marked = std::move(marked);
        if (first) return Take::First;
        return changed ? Take::Changed : Take::Unchanged;
    }

    bool read() const { return m_read; }
    // Linked, Radio, or Main for neither; Linked for both.
    PlaylistKind kindOf(const PlaylistRef &ref) const {
        if (m_marked.linked.count(ref) != 0) return PlaylistKind::Linked;
        return m_marked.radio.count(ref) != 0 ? PlaylistKind::Radio : PlaylistKind::Main;
    }
    size_t linkedCount() const { return m_marked.linked.size(); }

private:
    bool m_read = false;
    std::string m_text;
    MarkedPlaylists m_marked;
};

JL_COMPONENT_END
