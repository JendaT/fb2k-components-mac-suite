//
//  SourceRelationsTests.cpp
//  foo_simplaylist_mac
//
//  src/Core/SourceRelations.h (unified-search design S50): a track's location as an origin's entity holds it, the entity
//  taken apart, which one is a radio's, and the words. An origin with the longest seed still encodes and reads back.
//  Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/SearchSession.h"
#include "../src/Core/SourceRelations.h"
#include "TestHarness.h"

#include <string>

// Compared as whole strings, so a failure shows both.
#define CHECK_STR(actual, expected, what)                                                                         \
    do {                                                                                                          \
        const std::string chk_a = (actual), chk_e = (expected);                                                   \
        g_checks++;                                                                                               \
        if (chk_a != chk_e) {                                                                                     \
            g_failures++;                                                                                         \
            printf("FAIL %s:%d [%s] %s: got \"%s\", expected \"%s\"\n", __FILE__, __LINE__, g_context.c_str(),   \
                   what, chk_a.c_str(), chk_e.c_str());                                                           \
        }                                                                                                         \
    } while (0)

namespace {

using namespace SourceRelations;

const std::string kGuid = "{2C702F34-34C1-4E83-8391-435BC7E8F823}";

void testSeed() {
    g_context = "relationSeed";
    CHECK_STR(relationSeed("source://track/123"), "source://track/123", "a location as it is");
    CHECK_STR(relationSeed(""), "", "none");
    CHECK_STR(relationSeed("file:///m/T\xC3\xBCr \xE2\x82\xAC \xF0\x9F\x8E\xB5.flac"),
              "file:///m/T\xC3\xBCr \xE2\x82\xAC \xF0\x9F\x8E\xB5.flac", "UTF-8 of every length");
    CHECK_STR(relationSeed("file:///m/a\xFF.flac"), "file:///m/a", "up to a byte that isn't UTF-8");
    CHECK_STR(relationSeed(std::string_view("ab\0cd", 5)), "ab", "or a NUL");
    CHECK_STR(relationSeed("ab\xE2\x82"), "ab", "or a sequence cut short");
    CHECK_STR(relationSeed("ab\xC0\xAF"), "ab", "or an overlong one");
    CHECK_STR(relationSeed("ab\xED\xA0\x80"), "ab", "or a surrogate");
    CHECK_STR(relationSeed("ab\xF4\x90\x80\x80"), "ab", "or one past U+10FFFF");
    CHECK_EQ(relationSeed(std::string(5000, 'x')).size(), kMaxSeedBytes, "no longer than an origin has room for");
    const std::string wide = std::string(kMaxSeedBytes - 1, 'x') + "\xC3\xBC";
    CHECK_EQ(relationSeed(wide).size(), kMaxSeedBytes - 1, "a character isn't cut in two");
}

void testEntity() {
    g_context = "entityParts";
    const std::string radio = kGuid + "/radio/source://track/123";
    const EntityParts parts = entityParts(radio);
    CHECK_STR(std::string(parts.guid), kGuid, "the provider");
    CHECK_STR(std::string(parts.kind), "radio", "the kind");
    CHECK_STR(std::string(parts.id), "source://track/123", "the seed, its slashes in it");
    CHECK(entityParts(kGuid).kind.empty(), "a search's has none");
    CHECK(entityParts(kGuid + "/radio").kind.empty(), "nor one with no id's place");
    CHECK(entityParts("").guid.empty(), "nothing");

    g_context = "isRadioEntity";
    CHECK(isRadioEntity(radio), "a radio");
    CHECK(isRadioEntity(kGuid + "/radio/"), "a seed that couldn't stand there");
    CHECK(!isRadioEntity(kGuid), "a search");
    CHECK(!isRadioEntity(kGuid + "/album/x/radio/y"), "an album whose id has the word");
    CHECK(!isRadioEntity("/radio/x"), "no provider");
    CHECK(!isRadioEntity(""), "an origin with no entity");
}

void testOrigin() {
    g_context = "origin";
    const std::string seed = relationSeed("file:///" + std::string(5000, '"'));  // every byte escaped
    const jl_router::Origin origin = SearchSession::searchOrigin(
        "foo_jl_simplaylist", std::string(200, 'l'), std::string(3000, 'q'), kGuid, relationKind(Relation::Radio), seed);
    const auto text = jl_router::encodeOrigin(origin);
    CHECK((bool)text, "the longest seed, a label and a long query still make an origin");
    CHECK(origin.query.empty(), "without the query, which is what gives way");
    CHECK(isRadioEntity(origin.entity), "and the entity is a radio's");
}

void testWords() {
    g_context = "words";
    CHECK_STR(radioTitle("TIDAL"), "TIDAL Track Radio", "the menu's");
    CHECK_STR(radioTitle(""), "", "a provider with no name has no item");
    CHECK_STR(radioLabel("Blue in Green"), "Radio: Blue in Green", "the Browser's");
    CHECK_STR(radioLabel(""), "Radio", "a track with no title");
    CHECK_STR(failText(Relation::Radio, "TIDAL"), "TIDAL couldn't show this radio", "a radio that failed");
    CHECK_STR(failText(Relation::Album, "TIDAL"), "TIDAL couldn't show this album", "an album");
    CHECK_STR(failText(Relation::Artist, "TIDAL"), "TIDAL couldn't show this artist", "an artist");
}

}  // namespace

int main() {
    testSeed();
    testEntity();
    testOrigin();
    testWords();
    TEST_MAIN_END();
}
