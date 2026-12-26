#include "tidal/GenreMap.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;

TEST(folders) {
    CHECK_EQ(collectionFolder("Ambient"), "[Ambient]");
    CHECK_EQ(collectionFolder("[Ambient]"), "[Ambient]");
    CHECK_EQ(collectionFolder("[[Deep]]"), "[Deep]");
    CHECK_EQ(collectionFolder("a]b["), "[a]b]");
    CHECK_EQ(collectionFolder("[]"), "[Unknown]");
    CHECK_EQ(collectionFolder(""), "[Unknown]");
    // Never out of the library.
    for (const char *name : {"../../Up", "..", "/etc", "a/../b", "C:\\x", "[..]"}) {
        const std::string folder = collectionFolder(name);
        CHECK_EQ(folder.find_first_of("/\\:"), std::string::npos);
        CHECK(folder.size() > 2);
    }
}

TEST(stored) {
    GenreMap map(R"({"ada":"[Techno]","bob":"plain","num":7,"va-album:x":"[Dub]"})");
    CHECK_EQ(map.find("ada"), "[Techno]");
    CHECK_EQ(map.find("bob"), "[plain]");
    CHECK_EQ(map.find("num"), "");
    CHECK_EQ(map.find("nobody"), "");
    map.set("eve", "[House]");
    CHECK_EQ(GenreMap(map.json()).find("eve"), "[House]");
    CHECK_EQ(map.json(), R"({"ada":"[Techno]","bob":"[plain]","eve":"[House]","va-album:x":"[Dub]"})");
    for (const char *none : {"", "[1,", "[]", "7"}) CHECK_EQ(GenreMap(none).json(), "{}");
}
