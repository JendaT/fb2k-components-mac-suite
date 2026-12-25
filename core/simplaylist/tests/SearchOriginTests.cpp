//
//  SearchOriginTests.cpp
//  foo_simplaylist_mac
//
//  src/Core/SearchOrigin.h: the origin a search Show writes, a container's and a radio's, with its query left out when it
//  would be too long; and the kinds key's mark of a saved radio. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "../src/Core/SearchOrigin.h"
#include "TestHarness.h"

#include <string>

using namespace SearchSession;

namespace {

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

void testOrigin() {
    g_context = "origin";
    const jl_router::Origin o =
        searchOrigin("foo_jl_simplaylist", "coltrane", "coltrane", "{B6E66EAA-FCB1-4F35-A213-AA11EF80FA2A}");
    CHECK_STR(o.source, "foo_jl_simplaylist", "the component file");
    CHECK_STR(o.kind, "search", "kind");
    CHECK_STR(o.label, "coltrane", "label");
    CHECK_STR(o.query, "coltrane", "query");
    CHECK_STR(o.entity, "{B6E66EAA-FCB1-4F35-A213-AA11EF80FA2A}", "the provider's GUID");
    CHECK(jl_router::encodeOrigin(o).has_value(), "it encodes");

    const jl_router::Origin album =
        searchOrigin("foo_jl_simplaylist", "giant", "giant", "{G}", "album", "x|Giant Steps");
    CHECK_STR(album.entity, "{G}/album/x|Giant Steps", "a container's entity");

    const std::string huge(5000, 'q');
    const jl_router::Origin big = searchOrigin("foo_jl_simplaylist", "q", huge, "{G}");
    CHECK(big.query.empty(), "a query that would pass 4 KiB is left out");
    CHECK_STR(big.label, "q", "the rest kept");
    CHECK(jl_router::encodeOrigin(big).has_value(), "and it encodes");
}

void testRadioOrigin() {
    g_context = "a radio's origin";
    const std::string seed = SourceRelations::relationSeed("file:///" + std::string(5000, '"'));  // every byte escaped
    const jl_router::Origin origin = searchOrigin(
        "foo_jl_simplaylist", std::string(200, 'l'), std::string(3000, 'q'), "{B6E66EAA-FCB1-4F35-A213-AA11EF80FA2A}", SourceRelations::relationKind(SourceRelations::Relation::Radio), seed);
    const auto text = jl_router::encodeOrigin(origin);
    CHECK((bool)text, "the longest seed, a label and a long query still make an origin");
    CHECK(origin.query.empty(), "without the query, which is what gives way");
    CHECK(SourceRelations::isRadioEntity(origin.entity), "and the entity is a radio's");
}

void testSavedRadioKind() {
    g_context = "savedRadioKind";
    const std::string tidal(kKnownSources[0]);
    CHECK(savedRadioKind(tidal + "/radio/tidal://track/1") == "radio:tidal", "TIDAL's radio");
    CHECK(savedRadioKind(tidal + "/album/tidal://track/1").empty(), "its album is none");
    CHECK(savedRadioKind(tidal).empty() && savedRadioKind("").empty(), "nor a search, nor nothing");
    CHECK(savedRadioKind(std::string(kKnownSources[1]) + "/radio/x").empty(), "another source's has no mark");
}

}  // namespace

int main() {
    testOrigin();
    testRadioOrigin();
    testSavedRadioKind();
    TEST_MAIN_END();
}
