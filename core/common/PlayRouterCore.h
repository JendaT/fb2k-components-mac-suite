//
//  PlayRouterCore.h
//  JL components, shared core
//
//  The play router's core (SimPlaylist p7-design 3.5, D212-D215, D218, with corrections K3, K14, K15 and K18): what
//  Browsing does with its two role playlists, Browser and Now Playing, written against a host it is given. A Play from
//  the Browser copies it into Now Playing and plays there, so the Browser never plays and no user playlist is written by
//  a double-click. Pure C++20: no foobar2000 SDK, no Foundation, no Objective-C, so it compiles anywhere and is tested
//  against a fake host's call log (SimPlaylist's Tests/FakeRouterHost.h, JLPlayRouterCoreTests.cpp, JLPlayRouterTests.cpp).
//  shared/JLPlayRouter.h (W12) binds it to the SDK. SimPlaylist is the only consumer in phase 7.
//
//  All of it is inline: a component that isn't on the core yet compiles it through shared/JLPlayRouterCore.h and has no
//  core library to link. The namespace jl is hidden (Base.h), so a bundle exports none of it and the dynamic loader can't
//  mix two components' versions (D218). No mutable inline variable and no static member: all state is a Router's own.
//  A change that alters behaviour bumps kRouterVersion in shared/JLPlayRouterCore.h; one that changes a layout or a
//  signature also bumps the inline namespace (v1 -> v2).
//
//  The switch (D210): configStore int kModeKey. Absent or 0 is classic, 1 is Now Playing; any other value counts as off.
//  Renamed before any release (SimPlaylist's D276), so a tester's profile that holds the old key at 1 no longer counts.
//  With Browsing off every Router verb is refused after one read of the mode: nothing is created, no property is read
//  or written, and no key is written. The owner keys and properties are written only in mode 1.
//
//  Role playlists (D211, K3, K15): created only in mode 1 and only at a need, at the end of the tab list, never
//  activated, never adopted by name. A playlist carries its role in a playlist property (Prop::Role, whose GUID is
//  JLPlayRouter.h's); the owner record (one GUID key per role) says which tagged playlist is the role's. A duplicate
//  made with side info copies the tag, so every tagged playlist that isn't the live owner is a copy, and a copy is
//  never written, its tag included. The one exception is a recycler restore of the owner: a tagged playlist this
//  Router saw created after it saw the owner removed, in the same session and in mode 1, that has the name the owner had
//  at its removal (a restore keeps the name; a user's duplicate, of a copy or of anything, gets another), is re-linked as
//  the owner (noteRemoved, noteCreated; BC-F). A role is what the resolution names (roleOf), never the bare tag.
//
//  Origins (D214, D215, K18): a role playlist's other property (Prop::Origin) says where its list came from, as a flat
//  JSON object of strings (encodeOrigin): source, kind, label, query, entity, via ("browser" on a Now Playing filled
//  from the Browser), a generation (a random non-zero 64-bit id per Show, 0 for none) and the list it was written
//  with (its count and order hash), so a reader can tell when the playlist no longer holds that list (holdsList). A
//  Play from a Browser that no longer holds its origin's list gives Now Playing an origin with no text field.
//
//  Threads: none of its own. A Router is used on the host's main thread; a host's notifications come to it there.
//
//  The host (a class the Router is instantiated with; JLPlayRouter.h's SdkHost or the tests' fake). Playlists are by
//  index, as the host numbers them now. These are what the Router calls, nothing else:
//    using Items                                            a list of tracks (handles), default-constructible
//    size_t playlistCount()
//    Id guidAt(size_t playlist)                             bytes in text order
//    std::string nameAt(size_t playlist)                    its name now (read only for K3's restore candidates)
//    std::optional<std::string> getProperty(size_t, Prop)   nullopt when the playlist has none
//    void setProperty(size_t, Prop, std::string_view)
//    std::optional<size_t> createAtEnd(std::string_view)    a new playlist at the end of the list, never activated
//    Items snapshot(size_t playlist)
//    size_t size(const Items &)
//    Items single(const Items &, size_t item)               a list of that one track
//    bool sameItems(size_t playlist, const Items &)         the same tracks in the same order
//    uint64_t trackKey(const Items &, size_t item)          router::trackKey(path, subsong): stable across sessions
//    void undoBackup(size_t), clear(size_t), add(size_t, const Items &) (at the end), setFocus(size_t, size_t item)
//    uint32_t lockMask(size_t playlist)                     the lock's filter mask, 0 with none
//    std::optional<size_t> activePlaylist()
//    std::vector<QueueEntry> queueContents(Items &handles)  handles gets each entry's track, index-aligned
//    std::optional<uint64_t> itemIdentity(size_t playlist, size_t item)   what QueueEntry::handle compares with
//    void queueFlush(), queueAddHandle(const Items &, size_t item), queueAddPosition(size_t playlist, size_t item)
//    void start(size_t playlist, size_t item)               starts playback there
//    int64_t readInt(const char *key, int64_t fallback)
//    std::optional<Id> readGuid(const char *key); void writeGuid(const char *key, const Id &)
//    std::string readString(const char *key); void writeString(const char *key, std::string_view)
//    uint64_t random64()
//

#pragma once

#include "common/Base.h"

#include <algorithm>
#include <array>

JL_COMPONENT_BEGIN(router)
inline namespace v1 {

// ---------------------------------------------------------------------------------------------------------------------
// Keys, names and limits

// configStore keys, unprefixed suite keys as jl.dependency.resume is (D210, D211).
inline constexpr const char *kModeKey = "jl.browsing.enabled";                    // int: absent or 0 classic, 1 Now Playing
inline constexpr const char *kOwnerBrowserKey = "jl.browsing.owner.browser";        // GUID
inline constexpr const char *kOwnerNowPlayingKey = "jl.browsing.owner.nowplaying";  // GUID
inline constexpr const char *kOwnerCopiesKey = "jl.browsing.owner.copies";          // string: encodeCopies

// The Browser lock's name (D213), so a later router can tell which version installed a lock: "JL Browser: plays in Now
// Playing (router 1)". The version is kRouterVersion in shared/JLPlayRouterCore.h.
inline std::string lockName(int version) {
    return "JL Browser: plays in Now Playing (router " + std::to_string(version) + ")";
}

// The playlist_lock filter bits the router reads (SDK playlist.h, playlist_lock::filter_*). JLPlayRouter.h checks them
// against the SDK's.
inline constexpr uint32_t kFilterAdd = 1u << 0;
inline constexpr uint32_t kFilterRemove = 1u << 1;
inline constexpr uint32_t kFilterDefaultAction = 1u << 6;

inline constexpr size_t kMaxOriginBytes = 4096;  // an encoded origin; a larger one isn't written or read
inline constexpr size_t kMaxLabelBytes = 256;    // an origin's label is cut to this, on a UTF-8 boundary
inline constexpr size_t kMaxRoleTagBytes = 16;   // a role property longer than this is no role
inline constexpr size_t kMaxCopies = 16;         // known copies remembered; more aren't stored (BC-F)

inline constexpr std::string_view kViaBrowser = "browser";  // Origin::via of a Now Playing filled from the Browser

enum class Role : uint8_t { None, Browser, NowPlaying };
enum class Context : uint8_t { List, Single };              // master design 5's natural context: the list, or one item
enum class CreateWhy : uint8_t { PanelOpen, Verb, UserAsked };
enum class Prop : uint8_t { Role, Origin };                 // a role playlist's two properties
enum class Result : uint8_t { Done, Refused, NoRole, Locked };

// A playlist's GUID, its bytes in text order (as SimPlaylist's PlaylistRef has them), so stored text doesn't depend on
// how a GUID sits in memory.
using Id = std::array<uint8_t, 16>;

// 8-4-4-4-12, upper case: the form of playlists-v2.0/index.txt.
inline std::string idText(const Id &id) {
    constexpr char kDigits[] = "0123456789ABCDEF";
    std::string text;
    text.reserve(36);
    for (size_t i = 0; i < id.size(); i++) {
        if (i == 4 || i == 6 || i == 8 || i == 10) text += '-';
        text += kDigits[id[i] >> 4];
        text += kDigits[id[i] & 0xF];
    }
    return text;
}

namespace detail {
inline int hexValue(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}
}  // namespace detail

// Exactly 8-4-4-4-12 hex digits, either case, nothing around them.
inline std::optional<Id> parseId(std::string_view text) {
    if (text.size() != 36) return std::nullopt;
    Id id{};
    size_t pos = 0;
    for (size_t i = 0; i < id.size(); i++) {
        if (i == 4 || i == 6 || i == 8 || i == 10) {
            if (text[pos++] != '-') return std::nullopt;
        }
        const int high = detail::hexValue(text[pos++]);
        const int low = detail::hexValue(text[pos++]);
        if (high < 0 || low < 0) return std::nullopt;
        id[i] = (uint8_t)((high << 4) | low);
    }
    return id;
}

// The role property's value, ASCII.
inline std::string_view roleTag(Role role) {
    switch (role) {
        case Role::Browser: return "browser";
        case Role::NowPlaying: return "nowplaying";
        case Role::None: break;
    }
    return {};
}

// A role property's value read back: exactly one of the tags, or None (empty, longer than kMaxRoleTagBytes, unknown).
inline Role parseRoleTag(const uint8_t *data, size_t size) {
    if (data == nullptr || size == 0 || size > kMaxRoleTagBytes) return Role::None;
    const std::string_view tag(reinterpret_cast<const char *>(data), size);
    if (tag == roleTag(Role::Browser)) return Role::Browser;
    if (tag == roleTag(Role::NowPlaying)) return Role::NowPlaying;
    return Role::None;
}

// The name a role playlist is created with. The user may rename it; it is never looked up by name.
inline std::string_view roleName(Role role) {
    switch (role) {
        case Role::Browser: return "Browser";
        case Role::NowPlaying: return "Now Playing";
        case Role::None: break;
    }
    return {};
}

// The owner record's key for a role, nullptr for None.
inline const char *ownerKey(Role role) {
    switch (role) {
        case Role::Browser: return kOwnerBrowserKey;
        case Role::NowPlaying: return kOwnerNowPlayingKey;
        case Role::None: break;
    }
    return nullptr;
}

// ---------------------------------------------------------------------------------------------------------------------
// Track keys and order hashes (K18)

inline constexpr uint64_t kFnvOffset = 0xcbf29ce484222325ull;  // FNV-1a 64
inline constexpr uint64_t kFnvPrime = 0x100000001b3ull;
inline constexpr uint64_t kOrderHashEmpty = kFnvOffset;         // the order hash of an empty list

namespace detail {
inline uint64_t fnvByte(uint64_t hash, uint8_t byte) { return (hash ^ byte) * kFnvPrime; }
}  // namespace detail

// A track's key: FNV-1a 64 over its path, a 0 byte, then its subsong's four bytes, low first. A path never holds a 0
// byte, so "a" subsong 1 and "a\x01" can't meet. Stable across sessions, unlike a handle's address, so an origin's
// order hash still means something after a restart.
inline uint64_t trackKey(std::string_view path, uint32_t subsong) {
    uint64_t hash = kFnvOffset;
    for (char c : path) hash = detail::fnvByte(hash, (uint8_t)c);
    hash = detail::fnvByte(hash, 0);
    for (int shift = 0; shift < 32; shift += 8) hash = detail::fnvByte(hash, (uint8_t)(subsong >> shift));
    return hash;
}

// One more track key into a list's order hash (FNV-1a 64 over each key's eight bytes, low first), from
// kOrderHashEmpty. The same tracks in another order give another hash.
inline uint64_t orderHashAdd(uint64_t hash, uint64_t key) {
    for (int shift = 0; shift < 64; shift += 8) hash = detail::fnvByte(hash, (uint8_t)(key >> shift));
    return hash;
}

// ---------------------------------------------------------------------------------------------------------------------
// UTF-8

namespace detail {
// The length of the well-formed UTF-8 sequence at text[at], or 0: a stray continuation byte, a truncated sequence, an
// overlong form, a surrogate or a code point above U+10FFFF.
inline size_t utf8SequenceLength(std::string_view text, size_t at) {
    const auto byte = [&](size_t i) { return (uint8_t)text[i]; };
    const uint8_t lead = byte(at);
    if (lead < 0x80) return 1;
    size_t length = 0;
    uint32_t point = 0, least = 0;
    if ((lead & 0xE0) == 0xC0) {
        length = 2;
        point = lead & 0x1Fu;
        least = 0x80;
    } else if ((lead & 0xF0) == 0xE0) {
        length = 3;
        point = lead & 0x0Fu;
        least = 0x800;
    } else if ((lead & 0xF8) == 0xF0) {
        length = 4;
        point = lead & 0x07u;
        least = 0x10000;
    } else {
        return 0;
    }
    if (length > text.size() - at) return 0;
    for (size_t i = 1; i < length; i++) {
        if ((byte(at + i) & 0xC0) != 0x80) return 0;
        point = (point << 6) | (byte(at + i) & 0x3F);
    }
    if (point < least || point > 0x10FFFF || (point >= 0xD800 && point <= 0xDFFF)) return 0;
    return length;
}
}  // namespace detail

inline bool validUtf8(std::string_view text) {
    for (size_t at = 0; at < text.size();) {
        const size_t length = detail::utf8SequenceLength(text, at);
        if (length == 0) return false;
        at += length;
    }
    return true;
}

// How many bytes of text to keep for at most limit bytes without splitting a character. text is valid UTF-8.
inline size_t utf8Cut(std::string_view text, size_t limit) {
    if (text.size() <= limit) return text.size();
    size_t keep = limit;
    while (keep > 0 && ((uint8_t)text[keep] & 0xC0) == 0x80) keep--;
    return keep;
}

// ---------------------------------------------------------------------------------------------------------------------
// Origin (D214, D215, K18)

struct Origin {
    std::string source;  // the component that filled the list: its file name (JL_COMPONENT_FILE)
    std::string kind;    // album, artist, playlist, search, ...
    std::string label;   // what the band shows: "Playing from <label>"
    std::string query;
    std::string entity;
    std::string via;     // kViaBrowser on a Now Playing filled from the Browser; empty otherwise
    uint64_t gen = 0;    // the Show's generation: random, non-zero; 0 for none
    bool hasList = false;  // count and order describe the list written with this origin
    uint64_t count = 0;
    uint64_t order = 0;    // the list's order hash (orderHashAdd over trackKey)

    bool operator==(const Origin &) const = default;
};

// Whether a playlist of count tracks with order hash order still holds the list its origin was written with. False for
// an origin that records none: the band then shows the plain role name (K18).
inline bool holdsList(const Origin &origin, uint64_t count, uint64_t order) {
    return origin.hasList && origin.count == count && origin.order == order;
}

namespace detail {
inline void appendJsonString(std::string &out, std::string_view text) {
    constexpr char kHex[] = "0123456789abcdef";
    out += '"';
    for (char c : text) {
        const uint8_t byte = (uint8_t)c;
        switch (byte) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (byte < 0x20) {
                    out += "\\u00";
                    out += kHex[byte >> 4];
                    out += kHex[byte & 0xF];
                } else {
                    out += c;
                }
        }
    }
    out += '"';
}

inline void appendJsonField(std::string &out, std::string_view key, std::string_view value) {
    out += ',';
    appendJsonString(out, key);
    out += ':';
    appendJsonString(out, value);
}

// What an origin's text field may hold: valid UTF-8 with no NUL. appendJsonString would write a NUL as \u0000, which
// decodeOrigin refuses, so an origin with one isn't encoded at all (BC-F): every origin that encodes reads back.
inline bool originText(std::string_view text) {
    return validUtf8(text) && text.find('\0') == std::string_view::npos;
}

// The origin with only via, the generation and the list: no text field that could name another list.
inline Origin withoutText(const Origin &origin) {
    Origin bare;
    bare.via = origin.via;
    bare.gen = origin.gen;
    bare.hasList = origin.hasList;
    bare.count = origin.count;
    bare.order = origin.order;
    return bare;
}
}  // namespace detail

// {"v":1,"source":"…","kind":"…","label":"…","query":"…","entity":"…","via":"…","gen":"<decimal>"} with "count" and
// "order" after gen when the origin has a list. Empty text fields are left out; gen is always written; numbers are
// decimal strings, so every value but v is a string. The label is cut to kMaxLabelBytes on a UTF-8 boundary. nullopt
// when a field isn't valid UTF-8 or holds a NUL (which decodeOrigin refuses as \u0000), or the whole is over
// kMaxOriginBytes; whatever it returns, decodeOrigin reads back.
inline std::optional<std::string> encodeOrigin(const Origin &origin) {
    for (const std::string *field : {&origin.source, &origin.kind, &origin.label, &origin.query, &origin.entity, &origin.via}) {
        if (!detail::originText(*field)) return std::nullopt;
    }
    std::string out = "{\"v\":1";
    const std::string_view label = std::string_view(origin.label).substr(0, utf8Cut(origin.label, kMaxLabelBytes));
    const std::pair<std::string_view, std::string_view> fields[] = {
        {"source", origin.source}, {"kind", origin.kind}, {"label", label},
        {"query", origin.query},   {"entity", origin.entity}, {"via", origin.via},
    };
    for (const auto &[key, value] : fields) {
        if (!value.empty()) detail::appendJsonField(out, key, value);
    }
    detail::appendJsonField(out, "gen", std::to_string(origin.gen));
    if (origin.hasList) {
        detail::appendJsonField(out, "count", std::to_string(origin.count));
        detail::appendJsonField(out, "order", std::to_string(origin.order));
    }
    out += '}';
    if (out.size() > kMaxOriginBytes) return std::nullopt;
    return out;
}

namespace detail {
// A strict reader for the one shape encodeOrigin writes: a flat object, JSON whitespace between tokens.
struct OriginReader {
    std::string_view text;
    size_t at = 0;

    void skipSpace() {
        while (at < text.size() && (text[at] == ' ' || text[at] == '\t' || text[at] == '\n' || text[at] == '\r')) at++;
    }
    bool eat(char c) {
        skipSpace();
        if (at < text.size() && text[at] == c) {
            at++;
            return true;
        }
        return false;
    }
    bool hex4(uint32_t &value) {
        if (text.size() - at < 4) return false;
        value = 0;
        for (int i = 0; i < 4; i++) {
            const int digit = hexValue(text[at++]);
            if (digit < 0) return false;
            value = (value << 4) | (uint32_t)digit;
        }
        return true;
    }
    static void appendUtf8(std::string &out, uint32_t point) {
        if (point < 0x80) {
            out += (char)point;
        } else if (point < 0x800) {
            out += (char)(0xC0 | (point >> 6));
            out += (char)(0x80 | (point & 0x3F));
        } else if (point < 0x10000) {
            out += (char)(0xE0 | (point >> 12));
            out += (char)(0x80 | ((point >> 6) & 0x3F));
            out += (char)(0x80 | (point & 0x3F));
        } else {
            out += (char)(0xF0 | (point >> 18));
            out += (char)(0x80 | ((point >> 12) & 0x3F));
            out += (char)(0x80 | ((point >> 6) & 0x3F));
            out += (char)(0x80 | (point & 0x3F));
        }
    }
    // A string: no raw control character, only JSON's escapes, \u pairs whole and never \u0000, well-formed UTF-8.
    bool string(std::string &out) {
        if (!eat('"')) return false;
        while (at < text.size()) {
            const uint8_t byte = (uint8_t)text[at];
            if (byte == '"') {
                at++;
                return true;
            }
            if (byte < 0x20) return false;
            if (byte != '\\') {
                const size_t length = utf8SequenceLength(text, at);
                if (length == 0) return false;
                out.append(text.substr(at, length));
                at += length;
                continue;
            }
            if (++at >= text.size()) return false;
            switch (text[at++]) {
                case '"': out += '"'; break;
                case '\\': out += '\\'; break;
                case '/': out += '/'; break;
                case 'b': out += '\b'; break;
                case 'f': out += '\f'; break;
                case 'n': out += '\n'; break;
                case 'r': out += '\r'; break;
                case 't': out += '\t'; break;
                case 'u': {
                    uint32_t point;
                    if (!hex4(point)) return false;
                    if (point >= 0xDC00 && point <= 0xDFFF) return false;
                    if (point >= 0xD800 && point <= 0xDBFF) {
                        uint32_t low;
                        if (text.size() - at < 2 || text[at] != '\\' || text[at + 1] != 'u') return false;
                        at += 2;
                        if (!hex4(low) || low < 0xDC00 || low > 0xDFFF) return false;
                        point = 0x10000 + ((point - 0xD800) << 10) + (low - 0xDC00);
                    }
                    if (point == 0) return false;
                    appendUtf8(out, point);
                    break;
                }
                default: return false;
            }
        }
        return false;
    }
};

// A canonical decimal: 1-20 digits, no leading zero but "0" itself, within 64 bits.
inline bool parseDecimal(std::string_view text, uint64_t &out) {
    if (text.empty() || text.size() > 20 || (text.size() > 1 && text[0] == '0')) return false;
    uint64_t value = 0;
    for (char c : text) {
        if (c < '0' || c > '9') return false;
        const uint64_t digit = (uint64_t)(c - '0');
        if (value > (UINT64_MAX - digit) / 10) return false;
        value = value * 10 + digit;
    }
    out = value;
    return true;
}
}  // namespace detail

// encodeOrigin's output read back. Strict: one flat object; "v" the number 1 and every other value a string; "gen" a
// canonical decimal and required; "count" and "order" both or neither; no key twice; nothing after the object; at most
// kMaxOriginBytes. Keys it doesn't know are ignored, so a later writer may add some (string values only).
inline std::optional<Origin> decodeOrigin(const uint8_t *data, size_t size) {
    if (data == nullptr || size == 0 || size > kMaxOriginBytes) return std::nullopt;
    detail::OriginReader reader{std::string_view(reinterpret_cast<const char *>(data), size)};
    if (!reader.eat('{')) return std::nullopt;
    Origin origin;
    std::string *const texts[] = {&origin.source, &origin.kind, &origin.label, &origin.query, &origin.entity, &origin.via};
    constexpr std::string_view kTextKeys[] = {"source", "kind", "label", "query", "entity", "via"};
    uint64_t *const numbers[] = {&origin.gen, &origin.count, &origin.order};
    constexpr std::string_view kNumberKeys[] = {"gen", "count", "order"};
    bool seenText[6] = {};
    bool seenNumber[3] = {};
    bool seenVersion = false;
    do {
        std::string key;
        if (!reader.string(key) || !reader.eat(':')) return std::nullopt;
        if (key == "v") {
            reader.skipSpace();
            if (seenVersion || reader.at >= size || reader.text[reader.at] != '1') return std::nullopt;
            reader.at++;  // a digit, '.' or 'e' after it fails at the separator below
            seenVersion = true;
            continue;
        }
        std::string value;
        if (!reader.string(value)) return std::nullopt;
        for (size_t i = 0; i < 6; i++) {
            if (key != kTextKeys[i]) continue;
            if (seenText[i]) return std::nullopt;
            seenText[i] = true;
            *texts[i] = std::move(value);
        }
        for (size_t i = 0; i < 3; i++) {
            if (key != kNumberKeys[i]) continue;
            if (seenNumber[i] || !detail::parseDecimal(value, *numbers[i])) return std::nullopt;
            seenNumber[i] = true;
        }
    } while (reader.eat(','));
    if (!reader.eat('}')) return std::nullopt;
    reader.skipSpace();
    if (reader.at != size) return std::nullopt;
    if (!seenVersion || !seenNumber[0] || seenNumber[1] != seenNumber[2]) return std::nullopt;
    origin.hasList = seenNumber[1];
    return origin;
}

// ---------------------------------------------------------------------------------------------------------------------
// The owner record (D211, K3)

// Known copies as configStore text: idText each, comma-separated, oldest first, at most the newest kMaxCopies.
inline std::string encodeCopies(const std::vector<Id> &copies) {
    const size_t from = copies.size() > kMaxCopies ? copies.size() - kMaxCopies : 0;
    std::string text;
    for (size_t i = from; i < copies.size(); i++) {
        if (!text.empty()) text += ',';
        text += idText(copies[i]);
    }
    return text;
}

// encodeCopies's text read back: an entry that isn't a GUID is skipped, a repeated one kept once at its newest place,
// and only the newest kMaxCopies kept, oldest first.
inline std::vector<Id> decodeCopies(std::string_view text) {
    std::vector<std::string_view> entries;
    for (size_t start = 0; start <= text.size();) {
        size_t end = text.find(',', start);
        if (end == std::string_view::npos) end = text.size();
        entries.push_back(text.substr(start, end - start));
        start = end + 1;
    }
    std::vector<Id> copies;
    for (auto entry = entries.rbegin(); entry != entries.rend() && copies.size() < kMaxCopies; ++entry) {
        const std::optional<Id> id = parseId(*entry);
        if (id && std::find(copies.begin(), copies.end(), *id) == copies.end()) copies.push_back(*id);
    }
    std::reverse(copies.begin(), copies.end());
    return copies;
}

struct Tagged {
    Id id;
    Role role;
    size_t index;  // the playlist's number when it was scanned
};

struct Resolution {
    std::optional<Id> playlist;    // the role's playlist, if any
    std::optional<size_t> index;   // its number in the scan
    bool ownerChanged = false;     // a re-link: the owner record is to name playlist
    std::vector<Id> newCopies;     // tagged with the role, not the resolved playlist, not yet known copies
};

// A playlist being removed, as the binding's callback reads it for K3's watch (Router::noteRemoved): its GUID and its
// name then.
struct RemovedPlaylist {
    Id id;
    std::string name;
};

// Which tagged playlist is the role's (D212 as K3 replaces its rules 2 and 3). scan is every playlist that carries a
// role tag, in tab order; owner is the role's owner record; restored lists the playlists the Router saw created after
// it saw the owner removed, in this session and in mode 1 (noteCreated), that have the removed owner's name (the Router's
// restoresOf, BC-F).
// 1. The owner is among the playlists tagged with the role: that playlist.
// 2. Otherwise, with an owner recorded: re-link to the one tagged playlist in restored that isn't a known copy (a
//    recycler restore). With none, or two or more, no playlist.
// 3. With no owner ever recorded: no playlist. Nothing is adopted; the next need creates a role playlist.
// Every other playlist tagged with the role is a copy (newCopies, when not known yet) and is never written.
inline Resolution resolveRole(Role role, const std::optional<Id> &owner, const std::vector<Id> &knownCopies,
                              const std::vector<Id> &restored, const std::vector<Tagged> &scan) {
    Resolution resolution;
    if (role == Role::None) return resolution;
    const auto holds = [](const std::vector<Id> &ids, const Id &id) {
        return std::find(ids.begin(), ids.end(), id) != ids.end();
    };
    const Tagged *chosen = nullptr;
    if (owner) {
        for (const Tagged &tagged : scan) {
            if (tagged.role == role && tagged.id == *owner) {
                chosen = &tagged;
                break;
            }
        }
        if (!chosen) {
            const Tagged *candidate = nullptr;
            size_t candidates = 0;
            for (const Tagged &tagged : scan) {
                if (tagged.role != role || !holds(restored, tagged.id) || holds(knownCopies, tagged.id)) continue;
                candidate = &tagged;
                candidates++;
            }
            if (candidates == 1) {
                chosen = candidate;
                resolution.ownerChanged = true;
            }
        }
    }
    if (chosen) {
        resolution.playlist = chosen->id;
        resolution.index = chosen->index;
    }
    for (const Tagged &tagged : scan) {
        if (tagged.role != role || (chosen && tagged.id == chosen->id)) continue;
        if (holds(knownCopies, tagged.id) || holds(resolution.newCopies, tagged.id)) continue;
        resolution.newCopies.push_back(tagged.id);
    }
    return resolution;
}

// Whether a missing role playlist may be created (D211): for a verb or the user's own ask, always; for a panel that
// opens, only while no owner was ever recorded, so a removed role isn't re-created behind the user's back, and
// playlists that load after the panel can't end up with a duplicate.
inline bool mayCreate(CreateWhy why, bool ownerRecorded) {
    switch (why) {
        case CreateWhy::PanelOpen: return !ownerRecorded;
        case CreateWhy::Verb:
        case CreateWhy::UserAsked: return true;
    }
    return false;
}

// ---------------------------------------------------------------------------------------------------------------------
// The fork and the echo (D214, D225)

struct ForkPlan {
    bool copy;     // undo point, clear, add, origin; otherwise start only
    size_t start;  // where Now Playing starts
};

// A Play from the Browser. Start only, with no copy and no undo point, when Now Playing already holds this Show: its
// origin came through the Browser with the same non-zero generation, and it holds the same tracks in the same order
// (npHoldsSameInOrder; a sorted Now Playing doesn't). Otherwise copy.
inline ForkPlan forkPlan(const Origin *nowPlaying, const Origin &browser, bool npHoldsSameInOrder, size_t item) {
    const bool sameShow = nowPlaying != nullptr && browser.gen != 0 && nowPlaying->via == kViaBrowser &&
                          nowPlaying->gen == browser.gen && npHoldsSameInOrder;
    return ForkPlan{!sameShow, item};
}

// The Browser row to mark while Now Playing plays (the echo): Now Playing's playing item, when Now Playing came
// through the Browser from the Show the Browser still has (the same non-zero generation, and the Browser's count when
// its origin records one), the item is within the Browser, and the Browser holds the same track there
// (sameHandleAtItem, which also catches a sorted Now Playing). Otherwise none.
inline std::optional<size_t> echoIndex(const Origin *nowPlaying, const Origin *browser,
                                       std::optional<size_t> npPlayingItem, size_t browserCount,
                                       bool sameHandleAtItem) {
    if (nowPlaying == nullptr || browser == nullptr || !npPlayingItem) return std::nullopt;
    if (nowPlaying->via != kViaBrowser || nowPlaying->gen == 0 || nowPlaying->gen != browser->gen) return std::nullopt;
    if (browser->hasList && browser->count != browserCount) return std::nullopt;
    if (*npPlayingItem >= browserCount || !sameHandleAtItem) return std::nullopt;
    return npPlayingItem;
}

// ---------------------------------------------------------------------------------------------------------------------
// The queue

// One queue entry as the host reads it (queue_get_contents): by handle, or by position (playlist, item) with the track
// it was queued with. handle is that track's identity, comparable within this session only.
struct QueueEntry {
    bool byHandle = true;
    size_t playlist = SIZE_MAX;
    size_t item = SIZE_MAX;
    uint64_t handle = 0;

    bool operator==(const QueueEntry &) const = default;
};

// One add in Play Next's rebuild of the queue.
struct QueueStep {
    bool added;        // one of the tracks Play Next adds; otherwise an entry the queue held
    size_t index;      // into the tracks added, or into the queue as it was
    bool byPosition;   // a held entry put back by its position; otherwise by its handle

    bool operator==(const QueueStep &) const = default;
};

// Play Next (master design 5: "insert at queue front (flush + re-add)"): the new tracks first, each by handle, then
// every entry the queue held, in its order. An entry by position goes back by position only while that position still
// holds the track it was queued with (heldNow[i], the identity there now, equals its handle); otherwise by handle, so a
// list edited since can't put another track in its place. heldNow is index-aligned with now; entries by handle ignore
// it, and a missing value counts as moved.
inline std::vector<QueueStep> playNextPlan(const std::vector<QueueEntry> &now,
                                           const std::vector<std::optional<uint64_t>> &heldNow, size_t added) {
    std::vector<QueueStep> steps;
    steps.reserve(added + now.size());
    for (size_t i = 0; i < added; i++) steps.push_back(QueueStep{true, i, false});
    for (size_t i = 0; i < now.size(); i++) {
        const bool stays = !now[i].byHandle && i < heldNow.size() && heldNow[i] && *heldNow[i] == now[i].handle;
        steps.push_back(QueueStep{false, i, stays});
    }
    return steps;
}

// ---------------------------------------------------------------------------------------------------------------------
// The router

template <class Host>
class Router {
public:
    using Items = typename Host::Items;
    using Result = router::Result;

    explicit Router(Host &host) : m_host(host) {}
    Router(const Router &) = delete;
    Router &operator=(const Router &) = delete;

    // Mode 1. One read; any other value is off.
    bool browsingOn() { return m_host.readInt(kModeKey, 0) == 1; }

    // K3's watch, from the binding's playlist callback, on main, in the order the host fired them. noteRemoved with the
    // GUIDs and names of the playlists being removed: a role whose owner is among them starts a watch, which keeps the
    // owner's name then. noteCreated with a new playlist's GUID, before the next find: a role being watched notes it as
    // a restore candidate, which find re-links only while it has that name (restoresOf, BC-F). Both do nothing in mode
    // 0, and any read of a mode other than 1 ends every watch, as forgetRemovals does.
    void noteRemoved(const std::vector<RemovedPlaylist> &removed) {
        if (!on()) return;
        for (Role role : {Role::Browser, Role::NowPlaying}) {
            const std::optional<Id> owner = m_host.readGuid(ownerKey(role));
            if (!owner) continue;
            const auto gone = std::find_if(removed.begin(), removed.end(),
                                           [&](const RemovedPlaylist &playlist) { return playlist.id == *owner; });
            if (gone == removed.end()) continue;
            watch(role) = Watch{true, gone->name, {}};
        }
    }
    void noteCreated(const Id &created) {
        if (!on()) return;
        for (Watch &watching : m_watches) {
            if (!watching.ownerGone) continue;
            if (std::find(watching.restored.begin(), watching.restored.end(), created) == watching.restored.end()) {
                watching.restored.push_back(created);
            }
        }
    }
    void forgetRemovals() { m_watches = {}; }

    // The role's playlist now (resolveRole). Reads every playlist's role property, and while a removal of the owner is
    // watched the names of the tagged playlists created since; in mode 1 it writes the owner record on a re-link and
    // newly met copies while fewer than kMaxCopies are known (nothing when none is added). In mode 0 it reads nothing
    // more and returns none.
    std::optional<size_t> find(Role role) {
        if (role == Role::None || !on()) return std::nullopt;
        const char *key = ownerKey(role);
        const std::optional<Id> owner = m_host.readGuid(key);
        std::vector<Id> copies = decodeCopies(m_host.readString(kOwnerCopiesKey));
        const std::vector<Tagged> scan = scanTagged();
        const Resolution resolution = resolveRole(role, owner, copies, restoresOf(role, scan), scan);
        if (resolution.playlist) {
            if (resolution.ownerChanged) m_host.writeGuid(key, *resolution.playlist);
            watch(role) = Watch{};
        }
        // Newly met copies join the known ones while there's room; past kMaxCopies they aren't stored, and the key is
        // written only when what's stored changes (BC-F). Dropping the oldest to make room would make it new again at
        // the next find, so with more live copies than that every find, and every roleOf, would write. A copy that isn't
        // stored is no risk: K3 re-links only a restore it watched, never an unknown playlist.
        bool added = false;
        for (const Id &copy : resolution.newCopies) {
            if (copies.size() >= kMaxCopies) break;
            copies.push_back(copy);
            added = true;
        }
        if (added) m_host.writeString(kOwnerCopiesKey, encodeCopies(copies));
        return resolution.index;
    }

    // find, else (mode 1, mayCreate) a new playlist at the end, named roleName, tagged in the same call, and the owner
    // record set to it. Never adopts a playlist by its name.
    std::optional<size_t> ensure(Role role, CreateWhy why) {
        if (role == Role::None || !on()) return std::nullopt;
        if (const std::optional<size_t> found = find(role)) return found;
        const char *key = ownerKey(role);
        if (!mayCreate(why, m_host.readGuid(key).has_value())) return std::nullopt;
        const std::optional<size_t> created = m_host.createAtEnd(roleName(role));
        if (!created) return std::nullopt;
        m_host.setProperty(*created, Prop::Role, roleTag(role));
        m_host.writeGuid(key, m_host.guidAt(*created));
        watch(role) = Watch{};
        return created;
    }

    // The role playlist is when it is the role's resolved playlist (K15): a tagged copy is an ordinary playlist. None
    // in mode 0.
    Role roleOf(size_t playlist) {
        if (!on()) return Role::None;
        for (Role role : {Role::Browser, Role::NowPlaying}) {
            const std::optional<size_t> found = find(role);
            if (found && *found == playlist) return role;
        }
        return Role::None;
    }

    // The playlist's origin, if it has one that reads back. None in mode 0, with nothing read.
    std::optional<Origin> origin(size_t playlist) {
        if (!on() || playlist >= m_host.playlistCount()) return std::nullopt;
        const std::optional<std::string> bytes = m_host.getProperty(playlist, Prop::Origin);
        if (!bytes) return std::nullopt;
        return decodeOrigin(reinterpret_cast<const uint8_t *>(bytes->data()), bytes->size());
    }

    // A source's list into Now Playing, played from start (3.5's order): mode 1; Now Playing found or created, never a
    // user or the active playlist (NoRole); not locked against adds or removes (Locked); then undo point, clear, add,
    // origin, focus, start. Always a copy: only a Play from the Browser can start without one. Single puts only the
    // item at start in. The origin is written as given with via cleared, its list recorded.
    Result play(const Items &items, size_t start, const Origin &source, Context context) {
        if (!on()) return Result::Refused;
        if (start >= m_host.size(items)) return Result::Refused;
        const std::optional<size_t> nowPlaying = ensure(Role::NowPlaying, CreateWhy::Verb);
        if (!nowPlaying) return Result::NoRole;
        if (m_host.lockMask(*nowPlaying) & (kFilterAdd | kFilterRemove)) return Result::Locked;
        Origin written = source;
        written.via.clear();
        if (context == Context::Single) {
            fork(*nowPlaying, m_host.single(items, start), 0, written, nullptr);
        } else {
            fork(*nowPlaying, items, start, written, nullptr);
        }
        return Result::Done;
    }

    // A Play from the Browser (D214): the Browser's tracks and origin as read when the Play came, into Now Playing,
    // played from item. As play, but the origin gets via "browser", and forkPlan may start without a copy. When the
    // snapshot isn't the list the Browser's origin was written with (holdsList: after the Browser's undo or an edit),
    // the copy's origin keeps via and the generation but no text field, so Now Playing never carries a label naming
    // another list (K18, D238). The lock's execute_default_action calls it one hop later; SimPlaylist's own Play calls
    // it directly.
    Result forkFromBrowser(const Items &snapshot, size_t item, const Origin &browserOrigin) {
        if (!on()) return Result::Refused;
        if (item >= m_host.size(snapshot)) return Result::Refused;
        const std::optional<size_t> nowPlaying = ensure(Role::NowPlaying, CreateWhy::Verb);
        if (!nowPlaying) return Result::NoRole;
        if (m_host.lockMask(*nowPlaying) & (kFilterAdd | kFilterRemove)) return Result::Locked;
        Origin written = browserOrigin;
        written.via = std::string(kViaBrowser);
        fork(*nowPlaying, snapshot, item, written, &browserOrigin);
        return Result::Done;
    }

    // Show (K18): a list into the Browser with one undo point first, so the Browser's undo goes back to the previous
    // Show's list: undo point, clear, add, origin with a fresh generation and the list recorded. Mode 1; the Browser
    // found or created; refused for an empty list; Locked when a lock blocks adds or removes.
    Result show(const Items &items, Origin origin) {
        if (!on()) return Result::Refused;
        if (m_host.size(items) == 0) return Result::Refused;
        origin.gen = 0;
        return fillBrowser(ensure(Role::Browser, CreateWhy::Verb), items, std::move(origin));
    }

    // A list an earlier Show left, back in the Browser with the origin it had: written as show writes it, undo point
    // included, but with the origin's own generation, so a Now Playing filled from that Show has its echo again and a Play
    // needs no copy (echoIndex and forkPlan compare the tracks too). A fresh one when the origin has none. The list is
    // recorded anew, as it may have been sorted since. The Browser is never created: NoRole without one.
    Result restore(const Items &items, Origin origin) {
        if (!on()) return Result::Refused;
        if (m_host.size(items) == 0) return Result::Refused;
        return fillBrowser(find(Role::Browser), items, std::move(origin));
    }

    // Each track to the end of the queue by handle (master design 4.2: the role playlists change under positions).
    Result addToQueue(const Items &items) {
        if (!on()) return Result::Refused;
        const size_t count = m_host.size(items);
        if (count == 0) return Result::Refused;
        for (size_t i = 0; i < count; i++) m_host.queueAddHandle(items, i);
        return Result::Done;
    }

    // The tracks to the front of the queue: read it, flush it, add the new tracks by handle, then put the old entries
    // back (playNextPlan).
    Result playNext(const Items &items) {
        if (!on()) return Result::Refused;
        const size_t count = m_host.size(items);
        if (count == 0) return Result::Refused;
        Items queued;
        const std::vector<QueueEntry> now = m_host.queueContents(queued);
        std::vector<std::optional<uint64_t>> heldNow(now.size());
        for (size_t i = 0; i < now.size(); i++) {
            if (!now[i].byHandle) heldNow[i] = m_host.itemIdentity(now[i].playlist, now[i].item);
        }
        const std::vector<QueueStep> steps = playNextPlan(now, heldNow, count);
        m_host.queueFlush();
        for (const QueueStep &step : steps) {
            if (step.added) {
                m_host.queueAddHandle(items, step.index);
            } else if (step.byPosition) {
                m_host.queueAddPosition(now[step.index].playlist, now[step.index].item);
            } else {
                m_host.queueAddHandle(queued, step.index);
            }
        }
        return Result::Done;
    }

    // The classic append as an explicit verb: to the end of the active playlist, after an undo point. Refused with no
    // active playlist or when it is the Browser; Locked when its lock blocks adds.
    Result addToCurrent(const Items &items) {
        if (!on()) return Result::Refused;
        if (m_host.size(items) == 0) return Result::Refused;
        const std::optional<size_t> active = m_host.activePlaylist();
        if (!active) return Result::Refused;
        if (roleOf(*active) == Role::Browser) return Result::Refused;
        if (m_host.lockMask(*active) & kFilterAdd) return Result::Locked;
        m_host.undoBackup(*active);
        m_host.add(*active, items);
        return Result::Done;
    }

    // The playlist's tracks into a new playlist at the end, named name (never empty): no tag, no origin, not
    // activated. Its number, or none.
    std::optional<size_t> save(size_t playlist, std::string_view name) {
        if (!on() || name.empty() || playlist >= m_host.playlistCount()) return std::nullopt;
        const Items items = m_host.snapshot(playlist);
        const std::optional<size_t> created = m_host.createAtEnd(name);
        if (!created) return std::nullopt;
        m_host.add(*created, items);
        return created;
    }

private:
    // K3: the owner seen removed, with its name then, and the playlists seen created since.
    struct Watch {
        bool ownerGone = false;
        std::string ownerName;
        std::vector<Id> restored;
    };

    Host &m_host;
    std::array<Watch, 3> m_watches{};  // by Role; None's stays empty

    Watch &watch(Role role) { return m_watches[(size_t)role]; }

    bool on() {
        if (browsingOn()) return true;
        forgetRemovals();
        return false;
    }

    std::vector<Tagged> scanTagged() {
        std::vector<Tagged> scan;
        const size_t count = m_host.playlistCount();
        for (size_t playlist = 0; playlist < count; playlist++) {
            const std::optional<std::string> tag = m_host.getProperty(playlist, Prop::Role);
            if (!tag) continue;
            const Role role = parseRoleTag(reinterpret_cast<const uint8_t *>(tag->data()), tag->size());
            if (role != Role::None) scan.push_back(Tagged{m_host.guidAt(playlist), role, playlist});
        }
        return scan;
    }

    // K3 (BC-F): the playlists created since the owner's removal, tagged with the role, that have the name the owner had
    // then. A recycler restore keeps it; a user's duplicate of a tagged copy gets another, so it's never re-linked and
    // then overwritten by the next Show. Names are read only for those, so only while a watch runs.
    std::vector<Id> restoresOf(Role role, const std::vector<Tagged> &scan) {
        std::vector<Id> restores;
        const Watch &watching = watch(role);
        if (!watching.ownerGone || watching.restored.empty()) return restores;
        for (const Tagged &tagged : scan) {
            if (tagged.role != role) continue;
            if (std::find(watching.restored.begin(), watching.restored.end(), tagged.id) == watching.restored.end()) continue;
            if (m_host.nameAt(tagged.index) == watching.ownerName) restores.push_back(tagged.id);
        }
        return restores;
    }

    uint64_t freshGeneration() {
        for (int attempt = 0; attempt < 8; attempt++) {
            if (const uint64_t gen = m_host.random64()) return gen;
        }
        return 1;  // a source that gives only 0 can't make generations distinct
    }

    // What show and restore write, in this order: undo point, clear, add, origin with the list recorded; a generation of 0
    // becomes a fresh one. Nothing without a Browser or with one locked against adds or removes.
    Result fillBrowser(std::optional<size_t> browser, const Items &items, Origin origin) {
        if (!browser) return Result::NoRole;
        if (m_host.lockMask(*browser) & (kFilterAdd | kFilterRemove)) return Result::Locked;
        origin.via.clear();
        if (origin.gen == 0) origin.gen = freshGeneration();
        recordList(origin, items);
        m_host.undoBackup(*browser);
        m_host.clear(*browser);
        m_host.add(*browser, items);
        writeOrigin(*browser, origin);
        return Result::Done;
    }

    void recordList(Origin &origin, const Items &items) {
        uint64_t order = kOrderHashEmpty;
        const size_t count = m_host.size(items);
        for (size_t i = 0; i < count; i++) order = orderHashAdd(order, m_host.trackKey(items, i));
        origin.hasList = true;
        origin.count = count;
        origin.order = order;
    }

    // An origin that doesn't encode (a field that isn't UTF-8, or too long) is written without its text fields, so the
    // playlist never keeps the previous list's generation and count.
    void writeOrigin(size_t playlist, const Origin &origin) {
        std::optional<std::string> bytes = encodeOrigin(origin);
        if (!bytes) bytes = encodeOrigin(detail::withoutText(origin));
        if (bytes) m_host.setProperty(playlist, Prop::Origin, *bytes);
    }

    // browser is the Browser's origin on a Play from the Browser, null for play. Only then may the fork start without a
    // copy, and a copy keeps the Browser's text fields only while items is the list that origin was written with (K18,
    // D238): after the Browser's undo or an edit its label names another list, so Now Playing gets via, the generation
    // and its own list without them.
    void fork(size_t nowPlaying, const Items &items, size_t item, Origin written, const Origin *browser) {
        bool copy = true;
        if (browser != nullptr) {
            const std::optional<Origin> held = origin(nowPlaying);
            // sameItems reads the whole list, so only when the origin could match.
            const bool sameInOrder = held && held->via == kViaBrowser && written.gen != 0 &&
                                     held->gen == written.gen && m_host.sameItems(nowPlaying, items);
            copy = forkPlan(held ? &*held : nullptr, written, sameInOrder, item).copy;
        }
        if (copy) {
            recordList(written, items);
            if (browser != nullptr && !holdsList(*browser, written.count, written.order)) {
                written = detail::withoutText(written);
            }
            m_host.undoBackup(nowPlaying);
            m_host.clear(nowPlaying);
            m_host.add(nowPlaying, items);
            writeOrigin(nowPlaying, written);
        }
        m_host.setFocus(nowPlaying, item);
        m_host.start(nowPlaying, item);
    }
};

}  // namespace v1
JL_COMPONENT_END
