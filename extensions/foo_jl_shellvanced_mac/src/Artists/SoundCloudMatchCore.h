//
//  SoundCloudMatchCore.h
//  Pure rules for the SoundCloud-first artist photo source (no SDK, no AppKit, no networking).
//  Port of the validated Python prototype: name matching, local title/co-artist evidence, and the
//  Followed / Confirmed / Probable / Ambiguous / Unconfirmed / None decision.
//
#pragma once

#include <algorithm>
#include <cctype>
#include <string>
#include <vector>

#include "../../../../shared/ArtistNames.h"

namespace scmatch {

struct Profile {
    long long id = 0;
    std::string slug, username, bio, city, avatarUrl, bannerUrl;
    long followers = 0;
    bool verified = false;
    std::vector<std::string> tracks;  // raw remote track titles (only compared locally)
};

enum class Status { Followed, Confirmed, Probable, Ambiguous, Unconfirmed, None };

inline const char* statusName(Status s) {
    switch (s) {
        case Status::Followed: return "Followed";
        case Status::Confirmed: return "Confirmed";
        case Status::Probable: return "Probable";
        case Status::Ambiguous: return "Ambiguous";
        case Status::Unconfirmed: return "Unconfirmed";
        case Status::None: return "None";
    }
    return "?";
}

// Statuses whose photo is trusted enough to rank above Spotify/Deezer.
inline bool isStrong(Status s) { return s == Status::Followed || s == Status::Confirmed; }

// ---------- text helpers ----------

// Alphanumeric fold (case, accents, punctuation and spaces dropped).
inline std::string alnum(const std::string& s) { return artistnames::artistKey(s); }

namespace detail {

// U+2010..U+2027 (dashes, quotes, bullets...) act as separators like ASCII punctuation.
inline bool isUnicodePunct(const std::string& s, size_t i) {
    return i + 2 < s.size() && (unsigned char)s[i] == 0xE2 && (unsigned char)s[i + 1] == 0x80 &&
           (unsigned char)s[i + 2] >= 0x90 && (unsigned char)s[i + 2] <= 0xA7;
}

// Folded words: split on ASCII non-alphanumerics and Unicode punctuation; each word through artistKey.
inline std::vector<std::string> words(const std::string& s) {
    std::vector<std::string> out;
    std::string cur;
    auto flush = [&]() {
        if (cur.empty()) return;
        const std::string k = artistnames::artistKey(cur);
        cur.clear();
        if (!k.empty()) out.push_back(k);
    };
    for (size_t i = 0; i < s.size(); i++) {
        const unsigned char c = (unsigned char)s[i];
        if (c < 0x80) {
            if (std::isalnum(c)) cur.push_back((char)c); else flush();
        } else if (isUnicodePunct(s, i)) {
            flush();
            i += 2;
        } else cur.push_back((char)c);
    }
    flush();
    return out;
}

inline std::string join(const std::vector<std::string>& w, size_t from, size_t to) {
    std::string out;
    for (size_t i = from; i < to && i < w.size(); i++) { if (!out.empty()) out += ' '; out += w[i]; }
    return out;
}

inline std::string unescapeHtml(std::string s) {
    static const char* pairs[][2] = {{"&amp;", "&"}, {"&quot;", "\""}, {"&#39;", "'"}, {"&lt;", "<"}, {"&gt;", ">"}};
    for (auto& p : pairs) {
        size_t pos = 0;
        const std::string from = p[0], to = p[1];
        while ((pos = s.find(from, pos)) != std::string::npos) { s.replace(pos, from.size(), to); pos += to.size(); }
    }
    return s;
}

// Removes (...) and [...] groups (not nested), replacing each with a space.
inline std::string stripBrackets(const std::string& s) {
    std::string out;
    for (size_t i = 0; i < s.size(); i++) {
        if (s[i] == '(' || s[i] == '[') {
            const size_t j = s.find_first_of(")]", i + 1);
            if (j != std::string::npos) { out.push_back(' '); i = j; continue; }
        }
        out.push_back(s[i]);
    }
    return out;
}

inline bool allDigits(const std::string& s) {
    if (s.empty()) return false;
    for (char c : s) if (c < '0' || c > '9') return false;
    return true;
}

// Strips a leading track number: 1-3 digits followed by whitespace, '.', '-' or '_'.
inline std::string stripTrackNumber(const std::string& s) {
    size_t i = 0;
    while (i < s.size() && std::isspace((unsigned char)s[i])) i++;
    size_t d = i;
    while (d < s.size() && d - i < 3 && s[d] >= '0' && s[d] <= '9') d++;
    if (d == i || d >= s.size()) return s;
    if (s[d] >= '0' && s[d] <= '9') return s;  // 4+ digits: not a track number
    size_t e = d;
    while (e < s.size() && (std::isspace((unsigned char)s[e]) || s[e] == '.' || s[e] == '-' || s[e] == '_')) e++;
    return e == d ? s : s.substr(e);
}

inline bool contains(const std::vector<std::string>& v, const std::string& x) {
    return std::find(v.begin(), v.end(), x) != v.end();
}

}  // namespace detail

// Alnum-folded equal, or the artist (>= 4 chars) contained in the username or the slug.
inline bool nameMatches(const std::string& artist, const std::string& username, const std::string& slug) {
    const std::string a = alnum(artist);
    if (a.empty()) return false;
    for (const std::string* n : {&username, &slug}) {
        const std::string d = alnum(*n);
        if (a == d || (a.size() >= 4 && d.find(a) != std::string::npos)) return true;
    }
    return false;
}

inline bool exactName(const std::string& artist, const std::string& username) {
    const std::string a = alnum(artist);
    return !a.empty() && a == alnum(username);
}

// Comparable form of a title: brackets, leading track number, "<artists> - " prefix (when it contains one of
// `names` or lists several artists), mix/edit/remaster words and "feat./ft. ..." removed; folded to words.
inline std::string normTitle(const std::string& rawTitle, const std::vector<std::string>& names = {}) {
    std::string t = detail::stripBrackets(detail::unescapeHtml(rawTitle));
    t = detail::stripTrackNumber(t);
    const size_t dash = t.find(" - ");
    if (dash != std::string::npos) {
        const std::string head = t.substr(0, dash), tail = t.substr(dash + 3);
        const std::string headKey = alnum(head);
        bool strip = artistnames::splitArtists(head).size() > 1;
        for (const std::string& n : names) {
            const std::string k = alnum(n);
            if (!k.empty() && headKey.find(k) != std::string::npos) strip = true;
        }
        if (strip) t = tail;
    }
    std::vector<std::string> w = detail::words(t), kept;
    for (size_t i = 0; i < w.size(); i++) {
        if (i + 1 < w.size() && ((w[i] == "original" && w[i + 1] == "mix") || (w[i] == "extended" && w[i + 1] == "mix") ||
                                 (w[i] == "radio" && w[i + 1] == "edit"))) { i++; continue; }
        if (w[i] == "remastered") continue;
        if (w[i].compare(0, 6, "master") == 0 && (w[i].size() == 6 || detail::allDigits(w[i].substr(6)))) continue;
        kept.push_back(w[i]);
    }
    for (size_t i = 0; i + 1 < kept.size(); i++)
        if (kept[i] == "feat" || kept[i] == "ft") { kept.resize(i); break; }
    return detail::join(kept, 0, kept.size());
}

inline bool genericTitle(const std::string& t) {
    if (t.size() < 4) return true;
    static const char* stop[] = {"intro", "outro", "interlude", "remix", "untitled", "original mix", "bonus track"};
    for (const char* w : stop) if (t == w) return true;
    return false;
}

struct Evidence {
    std::vector<std::string> titles;     // user titles that appear among the remote tracks
    std::vector<std::string> coartists;  // co-artist keys found as whole words in remote titles + bio
    bool any() const { return !titles.empty() || !coartists.empty(); }
};

// `userTitles`: the user's raw track/album titles for the artist. `coArtistKeys`: artistKey of the artist's
// co-artists (multi-word names arrive concatenated, so they are matched against runs of consecutive words).
inline Evidence evidence(const std::string& artist, const std::vector<std::string>& userTitles,
                         const std::vector<std::string>& coArtistKeys, const Profile& p) {
    const std::vector<std::string> names = {artist, p.username};
    std::vector<std::string> local, remote;
    for (const std::string& t : userTitles) {
        const std::string n = normTitle(t, names);
        if (!genericTitle(n) && !detail::contains(local, n)) local.push_back(n);
    }
    for (const std::string& t : p.tracks) {
        const std::string n = normTitle(t, names);
        if (!n.empty()) remote.push_back(n);
    }
    Evidence ev;
    for (const std::string& t : local) {
        bool hit = detail::contains(remote, t);
        for (size_t i = 0; !hit && i < remote.size(); i++) {
            const std::string& r = remote[i];
            if (t.size() >= 6 && r.size() >= 6 && (r.find(t) != std::string::npos || t.find(r) != std::string::npos)) hit = true;
        }
        if (hit) ev.titles.push_back(t);
    }
    std::vector<std::string> textWords;
    for (const std::string& t : p.tracks) for (const std::string& w : detail::words(detail::unescapeHtml(t))) textWords.push_back(w);
    for (const std::string& w : detail::words(p.bio)) textWords.push_back(w);
    for (const std::string& w : detail::words(p.city)) textWords.push_back(w);
    const std::string own = alnum(artist);
    static const char* weak[] = {"friends", "various", "variousartists", "va", "unknown", "unknownartist"};
    for (const std::string& key : coArtistKeys) {
        if (key.size() < 4 || (!own.empty() && key.find(own) != std::string::npos) || detail::contains(ev.coartists, key)) continue;
        bool junk = false;
        for (const char* w : weak) if (key == w) junk = true;
        if (junk) continue;
        bool found = false;
        for (size_t i = 0; i < textWords.size() && !found; i++) {
            std::string run;
            for (size_t j = i; j < textWords.size() && j < i + 5 && run.size() <= key.size(); j++) {
                run += textWords[j];
                if (run == key) { found = true; break; }
            }
        }
        if (found) ev.coartists.push_back(key);
    }
    return ev;
}

// ---------- decision ----------

// Followed accounts whose name matches. Several: the single exact-name one, else the most followed.
// Returns the index into `follows` or -1.
inline int pickFollowed(const std::string& artist, const std::vector<Profile>& follows) {
    std::vector<size_t> fol;
    for (size_t i = 0; i < follows.size(); i++)
        if (nameMatches(artist, follows[i].username, follows[i].slug)) fol.push_back(i);
    if (fol.empty()) return -1;
    if (fol.size() == 1) return (int)fol[0];
    std::vector<size_t> exact;
    for (size_t i : fol) if (exactName(artist, follows[i].username)) exact.push_back(i);
    if (exact.size() == 1) return (int)exact[0];
    size_t best = fol[0];
    for (size_t i : fol) if (follows[i].followers > follows[best].followers) best = i;
    return (int)best;
}

inline bool isFollowed(long long id, const std::vector<Profile>& follows) {
    if (id == 0) return false;
    for (const Profile& f : follows) if (f.id == id) return true;
    return false;
}

// Search results that match the name (search order kept), at most 4, plus `followed` ones not yet present,
// sorted by followers (stable: ties keep their order).
inline std::vector<Profile> searchCandidates(const std::string& artist, const std::vector<Profile>& results,
                                             const std::vector<Profile>& followedMatches = {}) {
    std::vector<Profile> cands;
    for (const Profile& u : results) {
        if (cands.size() >= 4) break;
        if (nameMatches(artist, u.username, u.slug)) cands.push_back(u);
    }
    std::vector<Profile> out = followedMatches;
    for (const Profile& c : cands) {
        bool dup = false;
        for (const Profile& f : followedMatches) if (f.id == c.id) dup = true;
        if (!dup) out.push_back(c);
    }
    std::stable_sort(out.begin(), out.end(), [](const Profile& a, const Profile& b) { return a.followers > b.followers; });
    return out;
}

struct Decision {
    Status status = Status::None;
    int pick = -1;  // index into the candidate list
    std::string why;
};

// `cands`: searchCandidates() output (sorted by followers). `evs[i]` = evidence of cands[i] for the first
// min(3, n) candidates (the caller reads tracks only for those).
inline Decision decide(const std::string& artist, const std::vector<Profile>& cands, const std::vector<Evidence>& evs) {
    Decision d;
    if (cands.empty()) { d.why = "no name-matching profile"; return d; }
    std::vector<size_t> exact;
    for (size_t i = 0; i < cands.size(); i++) if (exactName(artist, cands[i].username)) exact.push_back(i);
    // "Kiro Raza El Fuerte" must not outrank an exact "Razael": the exact-name accounts form the pool when the
    // biggest of them has at least 10% of the overall top's followers.
    std::vector<size_t> pool;
    if (!exact.empty() && cands[exact[0]].followers * 10 >= cands[0].followers) pool = exact;
    else for (size_t i = 0; i < cands.size(); i++) pool.push_back(i);
    const size_t top = pool[0];
    const long rival = pool.size() > 1 ? cands[pool[1]].followers : 0;
    const bool dominant = (double)rival <= (double)cands[top].followers * 0.1;

    std::vector<size_t> conf;
    for (size_t i = 0; i < cands.size() && i < 3 && i < evs.size(); i++) if (evs[i].any()) conf.push_back(i);
    if (conf.size() == 1) { d.status = Status::Confirmed; d.pick = (int)conf[0]; d.why = "only profile with evidence"; return d; }
    if (conf.size() > 1) {
        std::stable_sort(conf.begin(), conf.end(), [&](size_t a, size_t b) {
            if (evs[a].titles.size() != evs[b].titles.size()) return evs[a].titles.size() > evs[b].titles.size();
            return cands[a].followers > cands[b].followers;
        });
        if (evs[conf[0]].titles.size() > evs[conf[1]].titles.size()) {
            d.status = Status::Confirmed; d.pick = (int)conf[0]; d.why = "most title hits among several with evidence"; return d;
        }
        d.status = Status::Ambiguous; d.why = std::to_string(conf.size()) + " profiles have evidence"; return d;
    }
    if (cands[top].verified && dominant) {
        d.status = Status::Confirmed; d.pick = (int)top; d.why = "verified and dominant"; return d;
    }
    if (cands[top].followers >= 1000 && dominant) {
        d.status = Status::Probable; d.pick = (int)top; d.why = "no evidence; single big profile"; return d;
    }
    d.status = Status::Unconfirmed; d.why = "no evidence, no dominant profile";
    return d;
}

// ---------- misc ----------

// Avatar URLs end in -large / -tNNxNN / -crop; the 500x500 variant is the biggest regular one.
inline std::string bigAvatar(const std::string& url) {
    const size_t dot = url.find_last_of('.');
    const size_t dash = url.find_last_of('-');
    if (url.empty() || dot == std::string::npos || dash == std::string::npos || dash > dot) return url;
    const std::string tag = url.substr(dash + 1, dot - dash - 1), ext = url.substr(dot + 1);
    if (ext != "jpg" && ext != "png") return url;
    bool size = false;
    if (tag == "large" || tag == "crop") size = true;
    else if (tag.size() >= 4 && tag[0] == 't') {
        const size_t x = tag.find('x');
        size = x != std::string::npos && x > 1 && detail::allDigits(tag.substr(1, x - 1)) && detail::allDigits(tag.substr(x + 1));
    }
    return size ? url.substr(0, dash) + "-t500x500." + ext : url;
}

inline bool isDefaultAvatar(const std::string& url) {
    return url.empty() || url.find("default_avatar") != std::string::npos;
}

// Re-fetch through the stored id (one GET /users/{id}): the photo is missing or older than 30 days, the entry
// predates banners (no banner key), or the last refresh attempt was long enough ago. A photo missing because the
// account only has the default avatar is not retried within a day. Ages in seconds.
inline bool needsIdRefresh(bool hasBannerKey, bool photoExists, double photoAgeSec, double sinceCheckedSec) {
    static const double kMaxAge = 30.0 * 24 * 60 * 60, kRetry = 24.0 * 60 * 60;
    if (!hasBannerKey) return true;
    if (!photoExists) return sinceCheckedSec > kRetry;
    return photoAgeSec > kMaxAge;
}

// First open.spotify.com/artist/<22 chars> in `text`, else "".
inline std::string spotifyArtistId(const std::string& text) {
    static const std::string marker = "open.spotify.com/artist/";
    size_t pos = 0;
    while ((pos = text.find(marker, pos)) != std::string::npos) {
        pos += marker.size();
        size_t n = 0;
        while (pos + n < text.size() && std::isalnum((unsigned char)text[pos + n])) n++;
        if (n >= 22) return text.substr(pos, 22);
    }
    return "";
}

// next_href carries the old client_id; drop it so the current one can be appended.
inline std::string stripClientId(const std::string& url) {
    const size_t q = url.find('?');
    if (q == std::string::npos) return url;
    std::string out = url.substr(0, q), sep = "?";
    size_t i = q + 1;
    while (i <= url.size()) {
        size_t e = url.find('&', i);
        if (e == std::string::npos) e = url.size();
        const std::string param = url.substr(i, e - i);
        if (!param.empty() && param.compare(0, 10, "client_id=") != 0) { out += sep + param; sep = "&"; }
        i = e + 1;
    }
    return out;
}

}  // namespace scmatch
