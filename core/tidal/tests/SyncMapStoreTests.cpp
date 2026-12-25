//
//  SyncMapStoreTests.cpp
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "common/Path.h"
#include "tidal/SyncMapStore.h"

using namespace jl;
using namespace jl::tidal;

namespace {

const std::string kFolder = path::kNative == path::Style::Windows ? "C:\\p" : "/p";
const std::string kPath = path::join(kFolder, "map.json"), kAside = path::join(kFolder, "map.json.unreadable-20010909-014640");
const std::string kGuid = "11111111-1111-1111-1111-111111111111";

struct Store {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>();
    SyncMapFile file = jsonSyncMapFile(kPath, files, clock, std::make_shared<FixedCalendar>());

    Store() {
        files->addFolder(kFolder);
        file.localTime = [] { return CivilTime{{2001, 9, 9}, 1, 46, 40}; };
    }
    std::string text() const { return files->textAt(kPath).value_or("none"); }
};

SyncMap someMap() {
    SyncMap map;
    map.setName("TIDAL » A", kGuid, "u1");
    map.takeUserId("77");
    return map;
}

}

TEST(readBack) {
    Store s;
    CHECK(loadSyncMap(s.file).entries().uuidToName.empty());
    CHECK(!loadSyncMap(s.file).needsPull);
    CHECK_EQ(s.text(), "none");
    saveSyncMap(someMap(), s.file);
    CHECK_EQ(writeJson(loadSyncMap(s.file).stored()), writeJson(someMap().stored()));
    CHECK_EQ(s.files->list(kFolder).value().size(), 1u);
}

TEST(aFileThatCannotBeRead) {
    for (const std::string junk : {"", "junk", "{}", "[]", "7", "null", R"({"x": "y"})"}) {
        Store s;
        s.files->addFile(kPath, junk);
        CHECK(loadSyncMap(s.file).needsPull);
        CHECK_EQ(s.files->textAt(kAside).value_or("none"), junk);
        // Also after a restart.
        CHECK(loadSyncMap(s.file).needsPull);
        CHECK(loadSyncMap(s.file).refusal("77", true).has_value());
    }
}

TEST(aFileThatFailsToBeReadIsNoFirstSync) {
    Store s;
    saveSyncMap(someMap(), s.file);
    const std::string before = s.text();
    s.files->failCall(1, {ErrorKind::Denied, 13, "denied"});
    CHECK(loadSyncMap(s.file).needsPull);
    CHECK_EQ(s.files->textAt(kAside).value_or("none"), before);
}

TEST(neverWrittenOver) {
    Store s;
    s.files->addFile(kPath, "junk");
    s.files->addFile(kAside, "older");
    SyncMap map = loadSyncMap(s.file);
    CHECK(map.needsPull);
    map.needsPull = false;
    saveSyncMap(map, s.file);
    CHECK_EQ(s.text(), "junk");
    CHECK_EQ(s.files->textAt(kAside).value_or("none"), "older");
    CHECK(map.refusal("77", true).has_value());
}

TEST(aFailedWriteLeavesTheFile) {
    Store s;
    saveSyncMap(someMap(), s.file);
    const std::string before = s.text();
    s.files->failCall(1);
    saveSyncMap(SyncMap(), s.file);
    CHECK_EQ(s.text(), before);
}
