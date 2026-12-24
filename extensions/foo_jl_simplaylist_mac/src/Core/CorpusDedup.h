//
//  CorpusDedup.h
//  foo_simplaylist_mac
//
//  Local's corpus rule (unified-search design 5.5, U3-1 P1): the Media Library's tracks first, then every playlist's,
//  each track once, at its first place. A track is its handle; a path with a non-ASCII byte is also keyed by its NFC
//  form and subsong (TrackPathKey.h), so a file the library holds in an SMB share's decomposed form and a playlist in the
//  composed one is one track, counted as the library's.
//
//  Streaming: keep() takes the corpus one track at a time in its order, so a caller can stop between any two (Local
//  checks its build's abort every kAddChunk). markLibraryEnd() goes between the library's tracks and the playlists';
//  libraryKept() is then how many of the kept tracks came from the library, the first ones in kept order.
//
//  Users: LocalSourceProvider.mm's finishSnapshot and the probe's search_flow reference (OpenPathProbe.mm). Tested by
//  Tests/CorpusDedupTests.mm; compiled as plain C++ by Scripts/check_sdk_free.sh.
//
//  CoreFoundation and the standard library, no SDK. One thread at a time.
//

#pragma once

#include "TrackPathKey.h"

#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_set>

namespace simplaylist {

class CorpusDedup {
public:
    // Room for this many tracks' handles: the corpus's count, before the first keep().
    void reserve(size_t tracks) { m_ids.reserve(tracks); }

    // True for a track's first place in the corpus: an id (its handle) not seen yet whose path, when it has a non-ASCII
    // byte, isn't another form of one already kept. A null id is never kept.
    bool keep(const void *id, const char *path, uint32_t subsong) {
        if (!id || !m_ids.insert(id).second) return false;
        if (!isAsciiPath(path) && !m_paths.insert(nfcPathKey(path, subsong)).second) {
            m_secondForms++;
            return false;
        }
        m_kept++;
        return true;
    }

    // The library's tracks are all in: the ones kept so far are the library's. Only the first call counts.
    void markLibraryEnd() {
        if (m_libraryEnded) return;
        m_libraryEnded = true;
        m_libraryKept = m_kept;
    }

    // The kept tracks that came from the library: every kept one until markLibraryEnd().
    size_t libraryKept() const { return m_libraryEnded ? m_libraryKept : m_kept; }
    size_t kept() const { return m_kept; }
    // Tracks left out as another Unicode form of a path already kept (each handle counted once).
    size_t secondForms() const { return m_secondForms; }

private:
    std::unordered_set<const void *> m_ids;
    std::unordered_set<std::string> m_paths;  // non-ASCII paths only: NFC and subsong
    size_t m_kept = 0;
    size_t m_libraryKept = 0;
    size_t m_secondForms = 0;
    bool m_libraryEnded = false;
};

}  // namespace simplaylist
