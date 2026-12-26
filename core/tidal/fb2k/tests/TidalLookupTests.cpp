//
//  TidalLookupTests.cpp
//
//  The scenarios of LookupScenarios.h, with the cache as a JSON file
//

#include "LookupRig.h"
#include "NoMenuActions.h"
#include "WindowsImports.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::tidal;
using namespace jl::tidal::lookups;

namespace {

struct FileRig final : CoreRig {
    static constexpr const char *kPath = "C:\\profile\\tidal_lookup_cache.json";
    const std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>();
    bool isWritable = true;

    FileRig() : CoreRig({}) {
        file_ = jsonLookupCacheFile([] { return std::string(kPath); }, files);
        file_.write = [this, write = std::move(file_.write)](const std::string &path, const Json &records) {
            return isWritable ? write(path, records) : Status(Error{ErrorKind::Denied, 0, "denied"});
        };
        files->addFolder("C:\\profile");
    }
    void writeCache(const std::optional<Json> &records) override {
        if (records) files->addFile(kPath, writeJson(*records));
        else (void)files->remove(kPath);
    }
    std::optional<Json> readCache() override { return files->exists(kPath) ? file_.read(kPath) : std::nullopt; }
    void damageCache() override { files->addFile(kPath, "no JSON"); }
    void setWritable(bool is) override { isWritable = is; }
};

}

TEST(scenarios) {
    beginLookups();
    foobar2000_get_interface(&player::program(), nullptr)->services_init(true);
    // Never destroyed: what a scenario left running points to it.
    FileRig &rig = *new FileRig;
    const auto recorded = player::readRecorded(JL_FIXTURES "/lookup_scenarios.txt");
    const std::vector<Scenario> all = lookups::scenarios();
    for (const Scenario &scenario : all) CHECK_EQ(differenceFrom(recorded, rig, scenario), "");
    CHECK_EQ(recorded.size(), all.size());
    CHECK_EQ(damagedTags(rig), kDamagedTags);
}
