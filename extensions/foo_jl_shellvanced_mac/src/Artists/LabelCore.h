//
//  LabelCore.h
//  foo_jl_shellvanced_mac
//
//  Which label a song belongs to, and which sellers are labels, judged by what the Bandcamp lists (purchases and
//  wishlist) say about their sellers; and the sidebar's Artists and Labels lists. No SDK, no AppKit: compiled standalone by tests/ArtistIndexCoreTests.cpp.
//

#pragma once

#include <algorithm>
#include <cctype>
#include <set>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

#include "../../../../shared/ArtistNames.h"

namespace labelcore {

// Host of the first link at or after `from` ("Visit https://quiet.bandcamp.com/x" -> "quiet.bandcamp.com",
// lowercase); "" when there is none. `next` is where to look for another.
inline std::string hostIn(const std::string& text, size_t from = 0, size_t* next = nullptr) {
    if (next) *next = std::string::npos;
    const size_t scheme = text.find("://", from);
    if (scheme == std::string::npos) return std::string();
    std::string host;
    size_t i = scheme + 3;
    for (; i < text.size(); i++) {
        const unsigned char c = (unsigned char)text[i];
        if (!std::isalnum(c) && c != '.' && c != '-') break;
        host.push_back((char)std::tolower(c));
    }
    while (!host.empty() && host.back() == '.') host.pop_back();   // end of a sentence
    if (next) *next = i;
    return host;
}

// Only sellers the lists name are labels here: a tag alone never creates one.
class Lookup {
public:
    void add(const std::string& seller, const std::string& sellerUrl, const std::vector<std::string>& paths) {
        const std::string key = artistnames::artistKey(seller);
        if (key.empty() || artistnames::isVariousArtists(seller)) return;
        byKey_.emplace(key, seller);
        const std::string host = hostIn(sellerUrl);
        if (!host.empty() && host != "bandcamp.com") byHost_.emplace(host, seller);
        for (const std::string& p : paths) if (!p.empty()) byPath_.emplace(p, seller);
    }

    // The song's own entry in the lists, then the link in its comment, then its label or publisher tag. "" = unknown.
    std::string labelFor(const std::string& path, const std::string& comment, const std::string& label,
                         const std::string& publisher) const {
        auto p = byPath_.find(path);
        if (p != byPath_.end()) return p->second;
        for (size_t at = 0; at != std::string::npos && !byHost_.empty();) {
            auto h = byHost_.find(hostIn(comment, at, &at));
            if (h != byHost_.end()) return h->second;
        }
        for (const std::string* tag : {&label, &publisher}) {
            auto k = byKey_.find(artistnames::artistKey(*tag));
            if (k != byKey_.end()) return k->second;
        }
        return std::string();
    }

private:
    std::unordered_map<std::string, std::string> byPath_, byHost_, byKey_;
};

// ---- Which sellers are labels, and the sidebar's two lists ----

// One album of the purchases or the wishlist, as far as names go.
struct SellerAlbum {
    std::string seller;                      // the selling page's name, "" when unknown
    std::string artist;                      // album artist
    std::vector<std::string> trackArtists;   // artist of each song
    bool sellerIsLabel = false;              // Bandcamp itself marks the page as a label
};

// A word of the name (letters and digits, any case) is records, recordings, recs, rec or label ("Recs." counts).
inline bool hasLabelWord(const std::string& name) {
    std::string w;
    bool found = false;
    auto flush = [&]() {
        if (w == "records" || w == "recordings" || w == "recs" || w == "rec" || w == "label") found = true;
        w.clear();
    };
    for (char ch : name) {
        const unsigned char c = (unsigned char)ch;
        if (c >= 0x80 || std::isalnum(c)) w.push_back(c >= 0x80 ? ch : (char)std::tolower(c));
        else flush();
    }
    flush();
    return found;
}

namespace detail {

// The album's artist or one of its song artists is the seller (same key), or is part of the seller's name
// ("Sectio" selling on "Sectio Official Music"); containment needs 3 letters, so "A" never hides a label.
inline bool creditsSeller(const std::string& sellerKey, const std::string& credit) {
    for (const std::string& part : artistnames::splitArtists(credit)) {
        const std::string k = artistnames::artistKey(part);
        if (k.empty() || artistnames::isVariousArtists(part)) continue;
        if (k == sellerKey || (k.size() >= 3 && sellerKey.find(k) != std::string::npos)) return true;
    }
    return false;
}

// An album with credits, none of them the seller: the seller sells other people's music.
inline bool sellsOthersMusic(const std::string& sellerKey, const SellerAlbum& a) {
    bool anyCredit = !artistnames::artistKey(a.artist).empty();
    if (creditsSeller(sellerKey, a.artist)) return false;
    for (const std::string& t : a.trackArtists) {
        if (!artistnames::artistKey(t).empty()) anyCredit = true;
        if (creditsSeller(sellerKey, t)) return false;
    }
    return anyCredit;
}

}  // namespace detail

struct Labels {
    std::vector<std::string> names;   // the sellers that are labels, one spelling per key, first seen first
    std::set<std::string> keys;       // artistnames::artistKey of each
};

// A seller is a label when Bandcamp marks it, it sells an album not credited to it, or its name says so.
inline Labels labelSellers(const std::vector<SellerAlbum>& albums) {
    struct State { std::string name; bool label = false; };
    std::vector<std::string> order;
    std::unordered_map<std::string, State> by;
    for (const SellerAlbum& a : albums) {
        const std::string seller = artistnames::detail::trim(a.seller);
        const std::string key = artistnames::artistKey(seller);
        if (key.empty() || artistnames::isVariousArtists(seller)) continue;
        auto it = by.find(key);
        if (it == by.end()) {
            it = by.emplace(key, State{seller, hasLabelWord(seller)}).first;
            order.push_back(key);
        }
        if (!it->second.label && (a.sellerIsLabel || detail::sellsOthersMusic(key, a))) it->second.label = true;
    }
    Labels out;
    for (const std::string& k : order)
        if (by[k].label) { out.names.push_back(by[k].name); out.keys.insert(k); }
    return out;
}

struct Sections {
    std::vector<std::string> artists, labels;   // both sorted like `names`: by artistKey
};

// Splits the sidebar's names (sorted by key, library and wishlist together) into its two lists. A label is listed
// under Labels (also when `names` lacks it) and under Artists too only when `credited` (keys of song artists) has it.
inline Sections sidebarSections(const std::vector<std::string>& names, const Labels& labels, const std::set<std::string>& credited) {
    Sections out;
    std::set<std::string> seen;
    std::vector<std::pair<std::string, std::string>> labelRows;   // key, name
    for (const std::string& n : names) {
        const std::string k = artistnames::artistKey(n);
        seen.insert(k);
        const bool label = labels.keys.count(k) > 0;
        if (!label || credited.count(k)) out.artists.push_back(n);
        if (label) labelRows.emplace_back(k, n);
    }
    for (const std::string& n : labels.names) {
        const std::string k = artistnames::artistKey(n);
        if (!seen.count(k)) labelRows.emplace_back(k, n);
    }
    std::stable_sort(labelRows.begin(), labelRows.end(), [](const auto& a, const auto& b) { return a.first < b.first; });
    for (auto& r : labelRows) out.labels.push_back(std::move(r.second));
    return out;
}

}  // namespace labelcore
