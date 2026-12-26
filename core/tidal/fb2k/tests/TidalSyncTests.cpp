//
//  TidalSyncTests.cpp
//
//  The scenarios of SyncScenarios.h, with the sync map as a JSON file
//

#include "SyncRig.h"
#include "WindowsImports.h"
#include "common/tests/Check.h"
#include "tidal/fb2k/TidalPlaylistLock.h"

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::syncing;

namespace {

struct FileRig final : CoreRig {
    static constexpr const char *kFolder = "C:\\profile", *kPath = "C:\\profile\\tidal_sync_map.json";
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>();
    bool isWritable = true;

    FileRig() : CoreRig(jsonSyncMapFile(kPath, nullptr, nullptr, nullptr)) {
        const auto file = [this] {
            return jsonSyncMapFile(kPath, files, std::shared_ptr<Clock>(executor(), &executor()->clock()), std::make_shared<FixedCalendar>());
        };
        const Error denied{ErrorKind::Denied, 0, "denied"};
        file_.read = [file](const std::string &path) { return file().read(path); };
        file_.localTime = [file] { return file().localTime(); };
        file_.rename = [this, file, denied](const std::string &from, const std::string &to) { return isWritable ? file().rename(from, to) : Status(denied); };
        file_.write = noting([this, file, denied](const std::string &path, const Json &map) { return isWritable ? file().write(path, map) : Status(denied); });
        removeMap();
    }
    void removeMap() override {
        files = std::make_shared<MemoryFiles>();
        files->addFolder(kFolder);
    }
    void damageMap() override { files->addFile(kPath, "no map"); }
    void setWritable(bool is) override { isWritable = is; }
};

}

TEST(scenarios) {
    beginSync(new service_impl_t<WindowsPlaylistImports>());
    foobar2000_get_interface(&player::program(), nullptr)->services_init(true);
    // Never destroyed: what a scenario left running points to it.
    FileRig &rig = *new FileRig;
    const auto recorded = player::readRecorded(JL_FIXTURES "/sync_scenarios.txt");
    const std::vector<Scenario> all = syncing::scenarios();
    for (const Scenario &scenario : all) CHECK_EQ(differenceFrom(recorded, rig, scenario), "");
    CHECK_EQ(recorded.size(), all.size());
}

TEST(theQuitForgetsTheLocks) {
    local().lists = {{1, "Synced"}};
    const auto holders = [] {
        const auto &lock = local().lists[0].lock;
        lock->service_add_ref();
        return lock->service_release();
    };
    CHECK(installSyncLock(0) && hasSyncLock(0));
    CHECK_EQ(holders(), 2);
    forgetSyncLocks();
    CHECK_EQ(holders(), 1);                                        // the playlist's own
    CHECK(!hasSyncLock(0));
    local().lists[0].lock->on_playlist_index_change(3);            // foobar2000 may still tell it
    local().lists[0].lock->on_playlist_remove();
    CHECK(!hasSyncLock(3));
    local().lists.clear();
}
