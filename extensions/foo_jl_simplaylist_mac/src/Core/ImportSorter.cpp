//
//  ImportSorter.cpp
//  foo_simplaylist_mac
//

#include "ImportSorter.h"

#include <algorithm>
#include <map>
#include <numeric>
#include <set>
#include <tuple>
#include <utility>

namespace simplaylist {

namespace {

bool isDigit(unsigned char c) { return c >= '0' && c <= '9'; }

unsigned char foldAscii(unsigned char c) { return (c >= 'A' && c <= 'Z') ? static_cast<unsigned char>(c - 'A' + 'a') : c; }

// -1, 0 or 1: a against b in natural order. Equal only when the strings are equal but for ASCII case and leading zeros.
int naturalCompare(const std::string &a, const std::string &b) {
    size_t i = 0, j = 0;
    while (i < a.size() && j < b.size()) {
        const unsigned char ca = static_cast<unsigned char>(a[i]);
        const unsigned char cb = static_cast<unsigned char>(b[j]);
        if (isDigit(ca) && isDigit(cb)) {
            size_t ei = i, ej = j;
            while (ei < a.size() && isDigit(static_cast<unsigned char>(a[ei]))) ++ei;
            while (ej < b.size() && isDigit(static_cast<unsigned char>(b[ej]))) ++ej;
            // Leading zeros carry no value.
            size_t si = i, sj = j;
            while (si + 1 < ei && a[si] == '0') ++si;
            while (sj + 1 < ej && b[sj] == '0') ++sj;
            const size_t li = ei - si, lj = ej - sj;
            if (li != lj) return li < lj ? -1 : 1;
            const int digits = a.compare(si, li, b, sj, lj);
            if (digits != 0) return digits < 0 ? -1 : 1;
            // Same value: the shorter run (fewer leading zeros) first.
            if ((ei - i) != (ej - j)) return (ei - i) < (ej - j) ? -1 : 1;
            i = ei;
            j = ej;
            continue;
        }
        const unsigned char fa = foldAscii(ca), fb = foldAscii(cb);
        if (fa != fb) return fa < fb ? -1 : 1;
        ++i;
        ++j;
    }
    if (i < a.size()) return 1;
    if (j < b.size()) return -1;
    return 0;
}

}  // namespace

bool folderNaturalLess(const std::string &a, const std::string &b) {
    const int c = naturalCompare(a, b);
    if (c != 0) return c < 0;
    return a < b;  // equal but for case or leading zeros: a fixed order all the same
}

std::vector<size_t> planImportOrder(const std::vector<ImportSortKey> &keys) {
    // An album is a compilation when its tracks in one folder disagree about the album artist.
    std::map<std::pair<std::string, std::string>, std::set<std::string>> artistsPerAlbum;
    for (const auto &k : keys) {
        if (k.album.empty()) continue;
        artistsPerAlbum[{k.folder, k.album}].insert(k.albumArtist);
    }

    auto isCompilation = [&](const ImportSortKey &k) {
        if (k.album.empty()) return false;
        auto it = artistsPerAlbum.find({k.folder, k.album});
        return it != artistsPerAlbum.end() && it->second.size() > 1;
    };

    std::vector<size_t> order(keys.size());
    std::iota(order.begin(), order.end(), 0);
    std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) {
        const ImportSortKey &ka = keys[a];
        const ImportSortKey &kb = keys[b];
        // Folders never mix: a folder's tracks stay together, folders in natural order.
        if (ka.folder != kb.folder) return folderNaturalLess(ka.folder, kb.folder);
        // Dropping the artist from the key collapses a compilation's tracks into
        // one group ordered purely by disc/track.
        const std::string artistA = isCompilation(ka) ? std::string() : ka.albumArtist;
        const std::string artistB = isCompilation(kb) ? std::string() : kb.albumArtist;
        return std::tie(artistA, ka.album, ka.disc, ka.track, ka.path) <
               std::tie(artistB, kb.album, kb.disc, kb.track, kb.path);
    });
    return order;
}

}  // namespace simplaylist
