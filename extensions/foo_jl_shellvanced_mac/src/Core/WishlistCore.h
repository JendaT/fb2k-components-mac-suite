//
//  WishlistCore.h
//  foo_jl_shellvanced_mac
//
//  Pure rules for the Bandcamp wishlist in the shell: which artist or label names the wishlist
//  knows, the label shown next to an album's artist, and the artist page subtitle.
//  No SDK, no AppKit: compiled standalone by tests/WishlistCoreTests.cpp.
//

#pragma once

#include <cstddef>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "../../../../shared/ArtistNames.h"

namespace wishlistcore {

// One wishlist album as far as names go.
struct Entry {
    std::string artist;                      // album artist, as the service lists it
    std::string seller;                      // the selling page's name, "" when unknown
    std::vector<std::string> trackArtists;   // artist of each song
    bool matched = false;                    // the album is on this Mac anyway: the library lists it
};

namespace detail {

// The first name (a whole credit, or one artist of a joint credit) whose key is `wantKey`; "" when none.
inline std::string spellingIn(const std::string& wantKey, const std::string& credit) {
    if (credit.empty()) return std::string();
    if (artistnames::artistKey(credit) == wantKey) return artistnames::detail::trim(credit);
    for (const std::string& part : artistnames::splitArtists(credit))
        if (artistnames::artistKey(part) == wantKey) return part;
    return std::string();
}

inline std::string spellingFor(const std::string& wantKey, const Entry& e) {
    std::string s = spellingIn(wantKey, e.seller);
    if (s.empty()) s = spellingIn(wantKey, e.artist);
    for (size_t i = 0; s.empty() && i < e.trackArtists.size(); i++) s = spellingIn(wantKey, e.trackArtists[i]);
    return s;
}

} // namespace detail

// How many wishlist albums list `name` as artist, as an artist of a song, or as seller. Albums already
// on this Mac are not counted: the library's own sections show those.
inline size_t countFor(const std::string& name, const std::vector<Entry>& entries) {
    const std::string want = artistnames::artistKey(name);
    if (want.empty()) return 0;
    size_t n = 0;
    for (const Entry& e : entries)
        if (!e.matched && !detail::spellingFor(want, e).empty()) n++;
    return n;
}

// The wishlist's own spelling of `name`; "" when no wishlist album (not on this Mac) names it.
inline std::string knownNameFor(const std::string& name, const std::vector<Entry>& entries) {
    const std::string want = artistnames::artistKey(name);
    if (want.empty()) return std::string();
    for (const Entry& e : entries) {
        if (e.matched) continue;
        std::string s = detail::spellingFor(want, e);
        if (!s.empty()) return s;
    }
    return std::string();
}

namespace detail {

// `credit` without its bracketed parts ("JaguarTree (Merkaba Music)" -> "JaguarTree").
inline std::string withoutBrackets(const std::string& credit) {
    std::string out;
    int depth = 0;
    for (char c : credit) {
        if (c == '(' || c == '[') depth++;
        else if ((c == ')' || c == ']') && depth > 0) depth--;
        else if (depth == 0) out += c;
    }
    return artistnames::detail::trim(out);
}

} // namespace detail

// Artists and labels known only from the wishlist, for the sidebar's artist list: the album artists credited on at
// least one song of their album (so no "Various Artists" or "Compiled by ...") and the sellers, not on this Mac and not in
// `libraryKeys` (artistnames::artistKey). One name per key, in wishlist order.
inline std::vector<std::string> artistsOnlyInWishlist(const std::vector<Entry>& entries, const std::set<std::string>& libraryKeys) {
    std::vector<std::string> out;
    std::set<std::string> seen = libraryKeys;
    for (const Entry& e : entries) {
        if (e.matched) continue;
        std::set<std::string> songKeys;
        for (const std::string& t : e.trackArtists)
            for (const std::string& part : artistnames::splitArtists(t)) songKeys.insert(artistnames::artistKey(part));
        for (const std::string& part : artistnames::splitArtists(detail::withoutBrackets(e.artist))) {
            const std::string key = artistnames::artistKey(part);
            if (key.empty() || artistnames::isVariousArtists(part) || !songKeys.count(key)) continue;
            if (seen.insert(key).second) out.push_back(part);
        }
        // The seller: the label, or the artist's own page.
        const std::string seller = artistnames::detail::trim(e.seller);
        const std::string key = artistnames::artistKey(seller);
        if (!key.empty() && !artistnames::isVariousArtists(seller) && seen.insert(key).second) out.push_back(seller);
    }
    return out;
}

// Indexes of the wishlist albums credited to `name`, or when there are none those it sells (a label). Not on this Mac.
inline std::vector<size_t> albumsBy(const std::string& name, const std::vector<Entry>& entries) {
    std::vector<size_t> out;
    const std::string want = artistnames::artistKey(name);
    if (want.empty()) return out;
    for (size_t i = 0; i < entries.size(); i++)
        if (!entries[i].matched && !detail::spellingIn(want, entries[i].artist).empty()) out.push_back(i);
    for (size_t i = 0, credited = out.size(); i < entries.size() && credited == 0; i++)
        if (!entries[i].matched && artistnames::artistKey(entries[i].seller) == want) out.push_back(i);
    return out;
}

// The label to show next to an album's artist: the seller, unless it is empty or is the artist
// (or one of the artists of a joint credit). "" when there is none to show.
inline std::string labelToShow(const std::string& albumArtist, const std::string& seller) {
    const std::string label = artistnames::detail::trim(seller);
    const std::string want = artistnames::artistKey(label);
    if (want.empty()) return std::string();
    if (!detail::spellingIn(want, albumArtist).empty()) return std::string();
    return label;
}

// Subtitle of an artist or label page: "3 albums · 40 tracks", with " · 2 in your wishlist" added when
// the wishlist has more of theirs; "3 albums in your wishlist" for a name the library has no music of.
inline std::string artistSubtitle(size_t albums, size_t tracks, size_t wishlist) {
    auto plural = [](size_t n, const char* one, const char* many) {
        return std::to_string(n) + " " + (n == 1 ? one : many);
    };
    if (albums == 0 && tracks == 0)
        return wishlist > 0 ? plural(wishlist, "album", "albums") + " in your wishlist" : std::string("Nothing in your wishlist");
    std::string s = plural(albums, "album", "albums") + " \xC2\xB7 " + plural(tracks, "track", "tracks");
    if (wishlist > 0) s += " \xC2\xB7 " + std::to_string(wishlist) + " in your wishlist";
    return s;
}

} // namespace wishlistcore
