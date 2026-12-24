//
//  PlaylistRefTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for PlaylistRef: the text form, what parse refuses, the field order a GUID maps
//  to, and the hash. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/PlaylistRef.h"
#include "TestHarness.h"

#include <cstdint>
#include <string>
#include <type_traits>
#include <unordered_map>
#include <unordered_set>

using namespace jl::simplaylist;

using jl::simplaylist::PlaylistRef;
using jl::simplaylist::PlaylistRefHash;

namespace {

// The layout of the SDK's GUID (pfc/guid.h), which this suite can't include.
struct GuidFields {
    uint32_t Data1;
    uint16_t Data2;
    uint16_t Data3;
    uint8_t Data4[8];
};

// The vector in pfc/guid.cpp's own compile-time check, in print_guid's form.
const GuidFields kSdkVector = {0xb296cf59, 0x4d51, 0x466f, {0x8e, 0x0b, 0xe5, 0x7d, 0x3f, 0x91, 0xd9, 0x08}};
const char kSdkVectorText[] = "B296CF59-4D51-466F-8E0B-E57D3F91D908";

PlaylistRef refFromSeed(uint64_t seed) {
    PlaylistRef ref;
    for (uint8_t &byte : ref.bytes) {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        byte = (uint8_t)seed;
    }
    return ref;
}

}  // namespace

int main() {
    static_assert(std::is_trivially_copyable<PlaylistRef>::value, "blocks and threads copy it freely");

    {
        g_context = "default";
        const PlaylistRef empty;
        CHECK(empty.toString() == "00000000-0000-0000-0000-000000000000", "all zero");
        CHECK(empty == PlaylistRef(), "equal to another default");
    }

    {
        g_context = "guid-fields";
        const PlaylistRef ref = PlaylistRef::fromGuid(kSdkVector);
        CHECK(ref.toString() == kSdkVectorText, "text matches print_guid for the SDK's vector");

        const GuidFields back = ref.toGuid<GuidFields>();
        CHECK_EQ(back.Data1, kSdkVector.Data1, "Data1 back");
        CHECK_EQ(back.Data2, kSdkVector.Data2, "Data2 back");
        CHECK_EQ(back.Data3, kSdkVector.Data3, "Data3 back");
        CHECK(std::memcmp(back.Data4, kSdkVector.Data4, sizeof(back.Data4)) == 0, "Data4 back");

        CHECK_EQ(ref.bytes[0], 0xb2, "first byte is Data1's top byte, not what memory holds first");
        CHECK_EQ(ref.bytes[4], 0x4d, "Data2's top byte");
        CHECK_EQ(ref.bytes[6], 0x46, "Data3's top byte");
        CHECK_EQ(ref.bytes[15], 0x08, "Data4's last byte");
    }

    {
        g_context = "round-trip";
        for (uint64_t seed = 1; seed <= 200; seed++) {
            const PlaylistRef ref = refFromSeed(seed);
            const std::optional<PlaylistRef> parsed = PlaylistRef::parse(ref.toString());
            CHECK(parsed.has_value() && *parsed == ref, "parse(toString) is the same ref");
            CHECK_EQ(ref.toString().size(), 36, "always 36 characters");
        }
    }

    {
        g_context = "parse-accepts";
        const std::optional<PlaylistRef> lower = PlaylistRef::parse("b296cf59-4d51-466f-8e0b-e57d3f91d908");
        CHECK(lower.has_value() && lower->toString() == kSdkVectorText, "lowercase, comes back uppercase");
        const std::optional<PlaylistRef> mixed = PlaylistRef::parse("B296CF59-4D51-466f-8E0B-E57D3F91D908");
        CHECK(mixed.has_value() && mixed->toString() == kSdkVectorText, "the SDK's own mixed case");
    }

    {
        g_context = "parse-refuses";
        const char *const garbage[] = {
            "",
            "garbage",
            "B296CF59",
            "B296CF59-4D51-466F-8E0B-E57D3F91D90",     // one short
            "B296CF59-4D51-466F-8E0B-E57D3F91D9080",   // one long
            "{B296CF59-4D51-466F-8E0B-E57D3F91D908}",  // braces
            " B296CF59-4D51-466F-8E0B-E57D3F91D90",    // leading space, right length
            "B296CF59-4D51-466F-8E0B-E57D3F91D90 ",    // trailing space, right length
            "B296CF594D51466F8E0BE57D3F91D908",        // no dashes
            "B296CF59_4D51_466F_8E0B_E57D3F91D908",    // other separators
            "B296CF5-94D51-466F-8E0B-E57D3F91D908",    // dash one early
            "B296CF59-4D51-466F-8E0BE-57D3F91D908",    // dash one late
            "G296CF59-4D51-466F-8E0B-E57D3F91D908",    // not hex
            "B296CF59-4D51-466F-8E0B-E57D3F91D90g",    // not hex at the end
            "-296CF59-4D51-466F-8E0B-E57D3F91D908",    // dash where a digit goes
            "a_playlist_name_that_is_36_chars_lon",    // a sanitised name, 36 long
        };
        for (const char *text : garbage) {
            CHECK(!PlaylistRef::parse(text).has_value(), text);
        }
        // A NUL inside the right length, as a config value could hold.
        std::string withNul(kSdkVectorText);
        withNul[20] = '\0';
        CHECK(!PlaylistRef::parse(withNul).has_value(), "embedded NUL");
    }

    {
        g_context = "equality";
        const PlaylistRef a = PlaylistRef::fromGuid(kSdkVector);
        PlaylistRef b = a;
        CHECK(a == b, "a copy is equal");
        CHECK(!(a != b), "and not different");
        for (size_t i = 0; i < sizeof(b.bytes); i++) {
            b = a;
            b.bytes[i] ^= 1;
            CHECK(a != b, "any one byte makes it another playlist");
        }
    }

    {
        g_context = "hash";
        const PlaylistRefHash hash;
        const PlaylistRef a = PlaylistRef::fromGuid(kSdkVector);
        const PlaylistRef copy = *PlaylistRef::parse(kSdkVectorText);
        CHECK(hash(a) == hash(copy), "same ref, same hash, however it was made");

        CHECK(hash(a) == hash(a), "stable within a run");
        std::unordered_set<size_t> seen;
        for (uint64_t seed = 1; seed <= 1000; seed++) {
            seen.insert(hash(refFromSeed(seed)));
        }
        CHECK_EQ(seen.size(), 1000, "no collisions over a thousand random refs");

        std::unordered_map<PlaylistRef, int, PlaylistRefHash> byRef;
        byRef[a] = 7;
        byRef[refFromSeed(3)] = 9;
        CHECK_EQ(byRef.count(copy), 1, "a parsed copy finds the entry");
        CHECK_EQ(byRef[copy], 7, "the right one");
        CHECK_EQ(byRef.size(), 2, "the lookup added nothing");
    }

    TEST_MAIN_END();
}
