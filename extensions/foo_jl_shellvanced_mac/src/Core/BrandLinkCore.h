//
//  BrandLinkCore.h
//  foo_jl_shellvanced_mac
//
//  Pure rules for the SoundCloud / Bandcamp link buttons on artist and album pages: which profile
//  slugs and URLs are safe to open, and which Bandcamp seller belongs to an artist page.
//

#pragma once

#include <string>
#include <string_view>
#include <vector>

namespace brandlink {

// SoundCloud profile slugs: ASCII letters, digits, '-' and '_' only.
inline bool isValidSlug(std::string_view slug) {
    if (slug.empty() || slug.size() > 100) return false;
    for (char c : slug) {
        const bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_';
        if (!ok) return false;
    }
    return true;
}

// "" when the slug is not acceptable.
inline std::string soundCloudProfileUrl(std::string_view slug) {
    if (!isValidSlug(slug)) return std::string();
    return "https://soundcloud.com/" + std::string(slug);
}

// Only https links with a host, no spaces or control characters, are ever opened.
inline bool isOpenableHttps(std::string_view url) {
    static const std::string_view kScheme = "https://";
    if (url.size() <= kScheme.size() || url.size() > 2048) return false;
    if (url.substr(0, kScheme.size()) != kScheme) return false;
    const char host = url[kScheme.size()];
    if (!((host >= 'a' && host <= 'z') || (host >= 'A' && host <= 'Z') || (host >= '0' && host <= '9'))) return false;
    for (char c : url) {
        const unsigned char u = (unsigned char)c;
        if (u <= 0x20 || u == 0x7f || c == '\\') return false;
    }
    return true;
}

struct SellerEntry {
    std::string sellerKey;   // artistnames::artistKey of the album's seller
    std::string sellerUrl;
};

// The seller page of the first album sold by `wantKey` that has an openable link; "" when none.
inline std::string sellerUrlFor(const std::string& wantKey, const std::vector<SellerEntry>& entries) {
    if (wantKey.empty()) return std::string();
    for (const SellerEntry& e : entries)
        if (e.sellerKey == wantKey && isOpenableHttps(e.sellerUrl)) return e.sellerUrl;
    return std::string();
}

} // namespace brandlink
