//
//  TidalSyncTests.cpp
//
//  The scenarios of SyncScenarios.h, with the sync map as a JSON file
//

#include "SyncRig.h"
#include "common/tests/Check.h"

// What the SDK calls of foobar2000's shared.dll here; the linker takes these in place of the DLL's.
static HANDLE __stdcall infiniteWait() {
    static const HANDLE never = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    return never;
}
static void *beginCall(void *tracker, const char *) { return tracker; }
static void endCall(void *) {}
static int __stdcall compareNames(const char *a, t_size lengthA, const char *b, t_size lengthB) {
    return pfc::stricmp_ascii_ex(a, lengthA, b, lengthB);
}
extern "C" void *const __imp_GetInfiniteWaitEvent = reinterpret_cast<void *>(infiniteWait);
extern "C" void *const __imp_stricmp_utf8_ex = reinterpret_cast<void *>(compareNames);
extern "C" void *const beginCallImport __asm__("__imp_??0uCallStackTracker@@QEAA@PEBD@Z") = reinterpret_cast<void *>(beginCall);
extern "C" void *const endCallImport __asm__("__imp_??1uCallStackTracker@@QEAA@XZ") = reinterpret_cast<void *>(endCall);
extern "C" foobar2000_client *_cdecl foobar2000_get_interface(foobar2000_api *, HINSTANCE);

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::syncing;

namespace {

struct Imports : SyncImports {
    // Not asked for.
    bool process_dropped_files(IDataObject *, pfc::list_base_t<metadb_handle_ptr> &, bool, HWND) override { return false; }
    bool process_dropped_files_check(IDataObject *) override { return false; }
    bool process_dropped_files_check_if_native(IDataObject *) override { return false; }
    IDataObject *create_dataobject(const pfc::list_base_const_t<metadb_handle_ptr> &) override { return nullptr; }
    bool process_dropped_files_check_ex(IDataObject *, DWORD *) override { return false; }
    bool process_dropped_files_delayed(dropped_files_data &, IDataObject *) override { return false; }
    void process_dropped_files_async(IDataObject *, t_uint32, HWND, process_locations_notify_ptr) override {}
};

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
    beginSync(new service_impl_t<Imports>());
    foobar2000_get_interface(&player::program(), nullptr)->services_init(true);
    // Never destroyed: what a scenario left running points to it.
    FileRig &rig = *new FileRig;
    const auto recorded = player::readRecorded(JL_FIXTURES "/sync_scenarios.txt");
    const std::vector<Scenario> all = syncing::scenarios();
    for (const Scenario &scenario : all) CHECK_EQ(differenceFrom(recorded, rig, scenario), "");
    CHECK_EQ(recorded.size(), all.size());
}
