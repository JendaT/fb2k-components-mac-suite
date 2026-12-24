//
//  KindMarks.h
//  foo_simplaylist_mac
//
//  The playlists that the suite's kinds key marks (shared/jl_playlist_kinds.h), as SimPlaylist reads and writes it.
//
//  Header-only, no SDK and no Foundation. Tested by Tests/KindMarksTests.cpp.
//

#pragma once

#include "../../../../shared/jl_playlist_kinds.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/PlaylistRef.h"
#include "CoreNames.h"

#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <utility>
#include <vector>

namespace simplaylist {

// The playlists the kinds key marks, by family (A.6's reader rules): linked:* and radio:* (S50), whatever the detail;
// other families ignored. jl_kinds::parse has dropped malformed lines, comments and duplicates already.
struct MarkedPlaylists {
    std::unordered_set<PlaylistRef, PlaylistRefHash> linked;
    std::unordered_set<PlaylistRef, PlaylistRefHash> radio;

    bool operator==(const MarkedPlaylists &) const = default;
};
inline MarkedPlaylists markedPlaylists(std::string_view text) {
    MarkedPlaylists marked;
    for (const jl_kinds::Mark &mark : jl_kinds::parse(text)) {
        const std::string family = jl_kinds::family(mark.kind);
        if (family != jl_kinds::kLinkedFamily && family != jl_kinds::kRadioFamily) continue;
        const std::optional<PlaylistRef> ref = PlaylistRef::parse(mark.guid);
        if (ref) (family == jl_kinds::kLinkedFamily ? marked.linked : marked.radio).insert(*ref);
    }
    return marked;
}

// The key's text once saved is marked kind, of the radio family (S50): SimPlaylist is that family's one writer. Its other
// radios keep their marks, a playlist's that is gone too, as the host may bring it back (R12); the
// other families' are kept by replaceFamily.
inline std::string withRadioMark(std::string_view text, const PlaylistRef &saved, std::string_view kind) {
    std::vector<jl_kinds::Mark> radios;
    for (jl_kinds::Mark &mark : jl_kinds::parse(text)) {
        if (jl_kinds::family(mark.kind) == jl_kinds::kRadioFamily) radios.push_back(std::move(mark));
    }
    radios.push_back({saved.toString(), std::string(kind)});
    return jl_kinds::replaceFamily(text, jl_kinds::kRadioFamily, radios);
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

    Take take(std::string_view text) {
        if (m_read && text == m_text) return Take::Same;
        MarkedPlaylists marked = markedPlaylists(text);
        const bool first = !m_read;
        const bool changed = !(marked == m_marked);
        m_read = true;
        m_text.assign(text);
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

}  // namespace simplaylist
