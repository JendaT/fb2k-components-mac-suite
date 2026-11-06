//
//  ScrollAnchorCodecTests.mm
//  foo_simplaylist_mac
//
//  The stored form of a scroll position, and the keys. 1.6.x's rows exist in people's profiles,
//  so its text and its key rule are pinned here with the values it wrote.
//

#include "TestHarness.h"
#include "../src/Core/ScrollAnchorCodec.h"

#include <clocale>

using namespace simplaylist;

static const char kGuid[] = "4FA6D2C1-0B3E-4C5D-8E7F-112233445566";

static void checkDecodesTo(const std::string &json, size_t index, double offset, const char *what) {
    const std::optional<ScrollAnchor> anchor = decodeScrollAnchor(json);
    CHECK(anchor.has_value(), what);
    if (!anchor) return;
    CHECK_EQ(anchor->index, index, what);
    CHECK_FLOAT_EQ(anchor->offset, offset, what);
}

int main() {
    {
        g_context = "encode";
        CHECK(encodeScrollAnchor({8000, 0}) == "{\"index\":8000,\"offset\":0.0}", "as 1.6.x wrote it");
        CHECK(encodeScrollAnchor({12, -45.5}) == "{\"index\":12,\"offset\":-45.5}", "negative");
        CHECK(encodeScrollAnchor({12, 3.25}) == "{\"index\":12,\"offset\":3.3}", "one decimal");
        CHECK(encodeScrollAnchor({12, -0.04}) == "{\"index\":12,\"offset\":0.0}", "no negative zero");
        CHECK(encodeScrollAnchor({12, 1e300 / 1e-300}) == "{\"index\":12,\"offset\":0.0}", "not finite");

        // Some host could have set one. A comma in here would make every row unreadable.
        std::setlocale(LC_NUMERIC, "de_DE.UTF-8");
        CHECK(encodeScrollAnchor({1, 2.5}) == "{\"index\":1,\"offset\":2.5}", "whatever the locale");
        std::setlocale(LC_NUMERIC, "C");
    }

    {
        g_context = "decode";
        checkDecodesTo("{\"index\":8000,\"offset\":0.0}", 8000, 0, "1.6.x's text");
        checkDecodesTo("{\"index\":40000,\"offset\":-132.5}", 40000, -132.5, "negative offset");
        checkDecodesTo("{\"offset\":1.5,\"index\":3}", 3, 1.5, "any order");
        checkDecodesTo("{\"index\":0,\"offset\":0}", 0, 0, "the first track");
        checkDecodesTo("{\"index\":7}", 7, 0, "no offset still finds the track");
        checkDecodesTo("{\"index\":7,\"offset\":\"x\"}", 7, 0, "an offset that isn't a number");
        checkDecodesTo("{\"index\":7,\"offset\":true}", 7, 0, "an offset that's a boolean");
        checkDecodesTo("{\"index\":7,\"offset\":1e30}", 7, 0, "an offset nobody could have scrolled to");
        checkDecodesTo("{\"index\":7,\"offset\":1.5,\"later\":[1]}", 7, 1.5, "a field from later");

        for (const char *bad : {"", " ", "{", "[]", "3", "null", "\"x\"", "{}", "{\"offset\":1}", "{\"index\":-1,\"offset\":0}",
                                "{\"index\":\"5\"}", "{\"index\":null}", "{\"index\":[1]}", "{\"index\":true}",
                                "{\"index\":1.5}", "{\"index\":1e300}", "{\"index\":1e999}", "{\"index\":3", "\xff\xfe"}) {
            CHECK(!decodeScrollAnchor(bad).has_value(), bad);
        }
        const std::string withNul("{\"index\":1}\0x", 13);
        CHECK(!decodeScrollAnchor(withNul).has_value(), "trailing bytes");
    }

    {
        g_context = "round trip";
        for (const ScrollAnchor anchor : {ScrollAnchor{0, 0}, ScrollAnchor{1, -0.5}, ScrollAnchor{49999, 21.5}, ScrollAnchor{199999, -1234.5}}) {
            const std::optional<ScrollAnchor> back = decodeScrollAnchor(encodeScrollAnchor(anchor));
            CHECK(back.has_value(), "decodes");
            if (back) {
                CHECK_EQ(back->index, anchor.index, "index");
                CHECK_FLOAT_EQ(back->offset, anchor.offset, "offset");
            }
        }
    }

    {
        g_context = "new keys";
        const PlaylistRef ref = *PlaylistRef::parse(kGuid);
        CHECK(scrollAnchorKey(ref) == std::string("scroll_anchor.g.") + kGuid, "the form");
        const std::optional<PlaylistRef> back = refOfScrollAnchorKey(scrollAnchorKey(ref));
        CHECK(back && *back == ref, "back to the ref");
        const std::optional<PlaylistRef> lower = refOfScrollAnchorKey("scroll_anchor.g.4fa6d2c1-0b3e-4c5d-8e7f-112233445566");
        CHECK(lower && *lower == ref, "either case, as the host reads GUIDs");

        for (const std::string &notOne : {std::string("scroll_anchor.") + kGuid,        // a playlist named like a GUID
                                          std::string("scroll_anchor.g"),               // a playlist named g
                                          std::string("scroll_anchor.g."),
                                          std::string("scroll_anchor.g.My_playlist"),
                                          std::string("scroll_anchor.g.") + kGuid + "x",
                                          std::string("group_cache.g.") + kGuid,
                                          std::string("g.") + kGuid,
                                          std::string("")}) {
            CHECK(!refOfScrollAnchorKey(notOne).has_value(), notOne.c_str());
        }
    }

    {
        g_context = "v1 keys";
        CHECK(v1PlaylistKeyPart("Rock-2024_x") == "Rock-2024_x", "kept as it is");
        CHECK(v1PlaylistKeyPart("My Music!") == "My_Music_", "space and punctuation");
        CHECK(v1PlaylistKeyPart("Obl\xC3\xAD" "ben\xC3\xA9") == "Obl__ben__", "byte by byte, so two for one letter");
        CHECK(v1PlaylistKeyPart("Obl\xC3\xAD" "ben\xC3\xA1") == "Obl__ben__", "which is how two names collide");
        CHECK(v1PlaylistKeyPart("a.b") == "a_b", "never a dot");
        CHECK(v1PlaylistKeyPart(nullptr) == "", "no name");
        CHECK(v1PlaylistKeyPart(std::string(80, 'x').c_str()) == std::string(64, 'x'), "cut at 64");
        CHECK(v1ScrollAnchorKey("probe 10k") == "scroll_anchor.probe_10k", "the fixtures' row");
    }

    {
        g_context = "no v1 key is a new key";
        for (const char *name : {"g", "g.", "g.x", ".g.", "g 4FA6D2C1-0B3E-4C5D-8E7F-112233445566",
                                 "g.4FA6D2C1-0B3E-4C5D-8E7F-112233445566", kGuid, "scroll_anchor.g.x"}) {
            const std::string key = v1ScrollAnchorKey(name);
            CHECK(key.rfind("scroll_anchor.g.", 0) != 0, name);
            CHECK(!refOfScrollAnchorKey(key).has_value(), name);
        }
    }

    TEST_MAIN_END();
}
