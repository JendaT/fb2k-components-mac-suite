//
//  DriveScanTests.cpp
//  foo_plorg
//
//  DriveScan against tests/fixtures/drives.txt, a hash of what was found in the folders of DriveCases.h, and what
//  depends on when it is stopped.
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "plorg/DriveScan.h"
#include "plorg/tests/DriveCases.h"
#include "plorg/tests/Fixture.h"

#include <memory>
#include <optional>
#include <string>

using namespace jl::plorg;
using namespace drive_cases;

namespace {

struct Fixture {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>();
    Texts drives;
    Strings said;
    std::optional<DriveScan> scan{std::in_place, DriveScan::Services{files, executor},
                                  DriveScan::View{.found = [this](const std::string &drive, const std::string &folder) { CHECK(drives.emplace(drive, folder).second); },
                                                  .changed =
                                                      [this] {
                                                          const std::string &text = scan->state().text;
                                                          if (said.empty() ? text != "Preparing..." : said.back() != text) said.push_back(text);
                                                      }}};
};

} // namespace

TEST(recordedFolders) {
    checkFixture("drives.txt", kSeeds, [](uint32_t seed) {
        return run(seed, [](const Texts &files, const std::function<Texts(const Texts &)> &changes, const std::string &fallback) {
            Fixture f;
            f.files->addFolder("/old");
            for (const auto &[name, content] : files) f.files->addFile("/old/" + name, content);
            f.scan->start("/old");
            f.executor->runAll();
            CHECK(!f.scan->state().running);
            for (const auto &[drive, folder] : changes(f.drives)) f.scan->setFolder(drive, folder);
            const FolderMapping mapping = f.scan->mapping(fallback);
            return Result{f.said, f.drives, mapping.folders, mapping.fallback};
        });
    });
}

TEST(stoppedBeforeItReads) {
    Fixture f;
    f.files->addFile("/old/a.fplite", std::string_view("A:\\x\n"));
    f.scan->start("/old");
    f.scan->stop();
    CHECK(f.scan->state().running);
    CHECK(f.scan->state().stopping);
    f.executor->runAll();
    CHECK(!f.scan->state().running);
    CHECK(!f.scan->state().stopping);
    CHECK_EQ(f.scan->state().text, "Scan stopped. Scanned 0 / 1 files, found 0 drives");

    f.scan->start("/old");  // again
    f.executor->runAll();
    CHECK_EQ(f.scan->state().text, "Scan complete. Found 1 drives in 1 playlists");
    CHECK_EQ(f.scan->state().scanned, 1u);
    CHECK_EQ(f.scan->state().total, 1u);
    f.scan->setFolder("A:", "/Mine");
    f.scan->start("/old");  // the user's folder stays
    f.executor->runAll();
    CHECK_EQ(f.scan->mapping("").folders.at("A:"), "/Mine");
}

TEST(noSuchFolder) {
    Fixture f;
    f.scan->start("/nowhere");
    f.executor->runAll();
    CHECK_EQ(f.scan->state().text, "Scan complete. Found 0 drives in 0 playlists");
}

TEST(goneWhileItReads) {
    Fixture f;
    f.files->addFile("/old/a.fplite", std::string_view("A:\\x\n"));
    f.scan->start("/old");
    f.scan.reset();
    f.executor->runAll();
    CHECK(f.drives.empty());
}
