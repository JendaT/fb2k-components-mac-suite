//
//  SyncMapTests.cpp
//

#include "common/tests/Check.h"
#include "tidal/SyncMap.h"

using namespace jl;
using namespace jl::tidal;

static const std::string G1 = "11111111-1111-1111-1111-111111111111";
static const std::string G2 = "22222222-2222-2222-2222-222222222222";
static const std::string G3 = "33333333-3333-3333-3333-333333333333";

static Json read(std::string_view text) { return parseJson(text).value(); }

static std::optional<SyncMap> throughFile(const SyncMap &map) { return SyncMap::fromStored(read(writeJson(map.stored()))); }

TEST(guidText) {
    CHECK_EQ(playlistGuid("abcdef01-2345-6789-abcd-EF0123456789"), "ABCDEF01-2345-6789-ABCD-EF0123456789");
    for (const char *bad : {"", "not a GUID", "00000000-0000-0000-0000-000000000000", "{11111111-1111-1111-1111-111111111111}",
                            " 1111111-1111-1111-1111-111111111111", "1111111g-1111-1111-1111-111111111111",
                            "11111111111111111111111111111111", "11111111-1111-1111-1111-1111111111111",
                            "111111111-111-1111-1111-111111111111"}) {
        CHECK(!playlistGuid(bad));
    }
}

TEST(names) {
    const SyncEntries entries = {{{"u1", "A"}}, {{"B", "u1"}, {"C", "u2"}, {"D", "u3"}, {"E", "u3"}}, {}};
    CHECK(entries.names() == TextMap({{"u1", "A"}, {"u2", "C"}}));
}

TEST(stored) {
    SyncMap map;
    map.setName("TIDAL » A", G1, "u1");
    map.setName("TIDAL » B", std::nullopt, "u2");
    CHECK(throughFile(map)->entries().uuidToName == map.entries().uuidToName);
    CHECK(throughFile(map)->entries().nameToUuid == map.entries().nameToUuid);
    CHECK(throughFile(map)->entries().uuidToGuid == TextMap({{"u1", G1}}));

    // What older builds read, and nothing they would refuse.
    CHECK_EQ(writeJson(map.stored(), {.keys = JsonWriteOptions::Keys::Bytes}),
             R"({"nameToUUID":{"TIDAL » A":"u1","TIDAL » B":"u2"},"uuidToGUID":{"u1":"11111111-1111-1111-1111-111111111111"},)"
             R"("uuidToName":{"u1":"TIDAL » A","u2":"TIDAL » B"}})");
    map.takeUserId("77");
    map.needsPull = true;
    map.unlink("u1");
    CHECK_EQ(writeJson(map.stored(), {.keys = JsonWriteOptions::Keys::Bytes}),
             R"({"keptGUIDs":{"11111111-1111-1111-1111-111111111111":"yes"},"nameToUUID":{"TIDAL » B":"u2"},"needsPull":"yes",)"
             R"("userID":"77","uuidToGUID":{},"uuidToName":{"u2":"TIDAL » B"}})");
}

TEST(readsOlderAndDamagedFiles) {
    const std::string names = R"("uuidToName": {"u1": "TIDAL » A", "u2": "TIDAL » B"}, "nameToUUID": {"TIDAL » A": "u1", "TIDAL » B": "u2"})";
    const TextMap uuidToName = {{"u1", "TIDAL » A"}, {"u2", "TIDAL » B"}};
    const TextMap nameToUuid = {{"TIDAL » A", "u1"}, {"TIDAL » B", "u2"}};
    auto map = SyncMap::fromStored(read("{" + names + "}"));
    CHECK(map->entries().uuidToName == uuidToName && map->entries().nameToUuid == nameToUuid);
    CHECK_EQ(map->entries().uuidToGuid.size(), 0);

    const std::string g1 = '"' + G1 + '"';
    const std::string badGuids[] = {R"("text")", "[" + g1 + "]", "7", R"({"u1": 7})", R"({"u1": "not a GUID"})", R"({"u1": ""})",
                                    R"({"u1": null})", R"({"u1": "00000000-0000-0000-0000-000000000000"})",
                                    R"({"unknown": )" + g1 + "}", R"({"u1": )" + g1 + R"(, "u2": )" + g1 + "}"};
    for (const std::string &bad : badGuids) {
        map = SyncMap::fromStored(read("{" + names + R"(, "uuidToGUID": )" + bad + "}"));
        CHECK(map->entries().uuidToName == uuidToName && map->entries().nameToUuid == nameToUuid);
        CHECK_EQ(map->entries().uuidToGuid.size(), 0);
    }
    map = SyncMap::fromStored(read("{" + names + R"(, "uuidToGUID": {"u1": "x", "u2": ")" + G2 + "\"}}"));
    CHECK(map->entries().uuidToGuid == TextMap({{"u2", G2}}));   // a bad GUID costs only its own entry

    // A kept GUID that an entry has isn't kept. Anything counts as "needs a pull", even null.
    map = SyncMap::fromStored(read("{" + names + R"(, "uuidToGUID": {"u1": )" + g1 + R"(}, "keptGUIDs": {)" + g1 + R"(: "yes", ")" +
                                   G2 + R"(": "yes", ")" + G3 + R"(": 1, "x": "yes"}, "needsPull": null, "userID": 5})"));
    CHECK(map->keptGuids() == TextSet({G2}));
    CHECK(map->needsPull && !map->userId());

    CHECK(!SyncMap::fromStored(read(R"({"x": "y"})")));
    CHECK(!SyncMap::fromStored(read("[]")));
    CHECK(!SyncMap::fromStored(read(R"({"uuidToName": "text"})")));
    CHECK(SyncMap::fromStored(read(R"({"nameToUUID": {}})")).has_value());
}

TEST(changes) {
    SyncMap map;
    map.setName("TIDAL » A", G1, "u1");
    const SyncMap before = map;
    map.setName("TIDAL » B", G1, "u1");
    CHECK(map.entries().uuidToName == TextMap({{"u1", "TIDAL » B"}}));
    CHECK(map.entries().nameToUuid == TextMap({{"TIDAL » B", "u1"}}));   // the old name is dropped
    CHECK(before.entries().uuidToName == TextMap({{"u1", "TIDAL » A"}}));

    // Push created the playlist anew on TIDAL: the entry of the one that is
    // gone must not stay behind, or the next Pull would delete the playlist.
    map.setName("TIDAL » B", G1, "u2");
    CHECK(map.entries().uuidToName == TextMap({{"u2", "TIDAL » B"}}));
    CHECK(map.entries().uuidToGuid == TextMap({{"u2", G1}}));
    CHECK(map.entries().nameToUuid == TextMap({{"TIDAL » B", "u2"}}));

    map.setName("TIDAL » C", std::nullopt, "u3");
    CHECK(map.adoptGuids({{"u2", G2}, {"u3", G3}, {"unknown", G2}}, {}));
    CHECK(!map.adoptGuids({{"u2", G2}, {"unknown", G2}}, {}));
    CHECK(map.entries().uuidToGuid == TextMap({{"u2", G1}, {"u3", G3}}));   // adopting fills in, never replaces
    map.setName("TIDAL » C", std::nullopt, "u3");
    CHECK(!map.entries().uuidToGuid.contains("u3"));   // a new playlist without a GUID drops the old one's

    map.remove("u2");
    CHECK(map.entries().uuidToName == TextMap({{"u3", "TIDAL » C"}}) && map.entries().uuidToGuid.empty() &&
          map.entries().nameToUuid == TextMap({{"TIDAL » C", "u3"}}));
}

// The name leads to the playlist that got it last. Renaming the other one leaves that alone.
TEST(renameOfASharedName) {
    SyncMap map;
    map.setName("TIDAL » A", G1, "u1");
    map.setName("TIDAL » A", G2, "u2");
    map.setName("TIDAL » B", G1, "u1");
    CHECK(map.entries().nameToUuid == TextMap({{"TIDAL » A", "u2"}, {"TIDAL » B", "u1"}}));
    CHECK(map.entries().uuidToName == TextMap({{"u1", "TIDAL » B"}, {"u2", "TIDAL » A"}}));
}

TEST(keptPlaylist) {
    SyncMap map;
    map.setName("TIDAL » Chill", G1, "u1");
    map.unlink("u1");
    CHECK(map.entries().uuidToName.empty() && map.keptGuids() == TextSet({G1}));
    map = *throughFile(map);
    CHECK(map.keptGuids() == TextSet({G1}));
    map.setName("TIDAL » Mine", G1, "u2");
    CHECK_EQ(map.keptGuids().size(), 0);   // synced again
}

TEST(account) {
    SyncMap map;
    CHECK(!map.refusal("A", true));   // no account recorded: any may sync
    CHECK_EQ(map.refusal("", false), "Not signed in to TIDAL");
    map.takeUserId("");
    CHECK(!map.userId());
    map.takeUserId("A");
    map.takeUserId("B");
    CHECK_EQ(map.userId(), "A");
    map = *throughFile(map);
    CHECK_EQ(map.userId(), "A");
    CHECK(!map.refusal("A", false) && !map.refusal("A", true));
    for (const bool isPush : {false, true}) {
        CHECK_EQ(map.refusal("2222", isPush),
                 "The synced playlists belong to another TIDAL account. Sign in to that one to sync; nothing was changed.");
    }
}

TEST(unreadableFile) {
    SyncMap map = SyncMap::ofUnreadableFile(false);
    CHECK(map.needsPull && !map.keepsFile() && map.entries().uuidToName.empty());
    CHECK(!map.refusal("A", false));
    CHECK_EQ(map.refusal("A", true),
             "The list of synced playlists could not be read. Run Pull from TIDAL first, so that a push doesn't create every "
             "playlist again; nothing was changed.");
    CHECK(throughFile(map)->needsPull);   // also after a restart
    map.needsPull = false;
    CHECK(!map.refusal("A", true));

    map = SyncMap::ofUnreadableFile(true);
    map.needsPull = false;
    CHECK(map.keepsFile() && !map.refusal("A", false));
    CHECK_EQ(map.refusal("A", true),
             "The list of synced playlists can't be read or replaced, so a push could create every playlist again. See the "
             "console; nothing was changed.");

    const std::string aside = unreadableFileName("map.plist", {{2026, 1, 9}, 8, 5, 3});
    CHECK_EQ(aside, "map.plist.unreadable-20260109-080503");
    CHECK_EQ(unreadableFileMessage("map.plist", "", aside, std::nullopt),
             "map.plist can't be read (not a sync map); kept as map.plist.unreadable-20260109-080503");
    CHECK_EQ(unreadableFileMessage("map.plist", "no access", aside, "it is taken"),
             "map.plist can't be read (no access) or moved aside (it is taken); it is left as it is and nothing is saved");
}
