//
//  LabelCore.h
//  foo_jl_shellvanced_mac
//
//  Which label a song belongs to, judged by what the Bandcamp lists (purchases and wishlist) say about their
//  sellers. No SDK, no AppKit: compiled standalone by tests/ArtistIndexCoreTests.cpp.
//

#pragma once

#include <cctype>
#include <string>
#include <unordered_map>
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

}  // namespace labelcore
