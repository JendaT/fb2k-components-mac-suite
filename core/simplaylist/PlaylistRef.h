//
//  PlaylistRef.h
//  foo_simplaylist_mac
//
//  A playlist's identity: the GUID the host gives it. Unique, never null, and stable across
//  restart, rename and tab reorder, none of which a playlist's number survives. A deleted
//  playlist doesn't come back: a recycler restore or a duplicate gets a new GUID, so whatever
//  is kept by ref is a cache, not a record.
//
//  No SDK here. Integration/SdkPlaylistHost.h makes these from a GUID. Tested by
//  tests/PlaylistRefTests.cpp.
//

#pragma once

#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <cstring>
#include <optional>
#include <string>

JL_COMPONENT_BEGIN(simplaylist)

// bytes are in text order, the same on any machine, so hashes and stored text don't depend on
// how a GUID sits in memory.
struct PlaylistRef {
    uint8_t bytes[16] = {};

    bool operator==(const PlaylistRef &other) const { return std::memcmp(bytes, other.bytes, sizeof(bytes)) == 0; }
    bool operator!=(const PlaylistRef &other) const { return !(*this == other); }

    // Uppercase 8-4-4-4-12, the form of playlists-v2.0/index.txt and pfc::print_guid.
    std::string toString() const {
        static const char kDigits[] = "0123456789ABCDEF";
        std::string text;
        text.reserve(36);
        for (size_t i = 0; i < sizeof(bytes); i++) {
            if (i == 4 || i == 6 || i == 8 || i == 10) text += '-';
            text += kDigits[bytes[i] >> 4];
            text += kDigits[bytes[i] & 0xF];
        }
        return text;
    }

    // Exactly 8-4-4-4-12 hex digits in either case, as the host's own GUID reader takes them.
    // No braces and no surrounding space, so text that merely contains a GUID is refused.
    static std::optional<PlaylistRef> parse(const std::string &text) {
        if (text.size() != 36) return std::nullopt;
        PlaylistRef ref;
        size_t pos = 0;
        for (size_t i = 0; i < sizeof(bytes); i++) {
            if (i == 4 || i == 6 || i == 8 || i == 10) {
                if (text[pos++] != '-') return std::nullopt;
            }
            const int high = hexValue(text[pos++]);
            const int low = hexValue(text[pos++]);
            if (high < 0 || low < 0) return std::nullopt;
            ref.bytes[i] = (uint8_t)((high << 4) | low);
        }
        return ref;
    }

    // From a GUID, and back. Templates so this header doesn't need the SDK's type; anything with
    // its four fields will do, which is how the tests pin the field order.
    template <typename Guid>
    static PlaylistRef fromGuid(const Guid &guid) {
        PlaylistRef ref;
        ref.bytes[0] = (uint8_t)(guid.Data1 >> 24);
        ref.bytes[1] = (uint8_t)(guid.Data1 >> 16);
        ref.bytes[2] = (uint8_t)(guid.Data1 >> 8);
        ref.bytes[3] = (uint8_t)guid.Data1;
        ref.bytes[4] = (uint8_t)(guid.Data2 >> 8);
        ref.bytes[5] = (uint8_t)guid.Data2;
        ref.bytes[6] = (uint8_t)(guid.Data3 >> 8);
        ref.bytes[7] = (uint8_t)guid.Data3;
        for (size_t i = 0; i < 8; i++) ref.bytes[8 + i] = guid.Data4[i];
        return ref;
    }

    template <typename Guid>
    Guid toGuid() const {
        Guid guid{};
        guid.Data1 = ((uint32_t)bytes[0] << 24) | ((uint32_t)bytes[1] << 16) | ((uint32_t)bytes[2] << 8) | bytes[3];
        guid.Data2 = (uint16_t)((bytes[4] << 8) | bytes[5]);
        guid.Data3 = (uint16_t)((bytes[6] << 8) | bytes[7]);
        for (size_t i = 0; i < 8; i++) guid.Data4[i] = bytes[8 + i];
        return guid;
    }

private:
    static int hexValue(char c) {
        if (c >= '0' && c <= '9') return c - '0';
        if (c >= 'A' && c <= 'F') return c - 'A' + 10;
        if (c >= 'a' && c <= 'f') return c - 'a' + 10;
        return -1;
    }
};

// The two halves folded together. GUIDs are random already, so this needs no mixing of its own.
struct PlaylistRefHash {
    size_t operator()(const PlaylistRef &ref) const {
        uint64_t halves[2];
        std::memcpy(halves, ref.bytes, sizeof(halves));
        return (size_t)(halves[0] ^ halves[1]);
    }
};

JL_COMPONENT_END
