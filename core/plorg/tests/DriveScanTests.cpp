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
#include <string_view>

using namespace jl::plorg;
using namespace drive_cases;

namespace {

struct Fixture {
    explicit Fixture(jl::path::Style s = jl::path::Style::Posix) : style(s) {}
    jl::path::Style style;
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>();
    Texts drives;
    Strings said;
    std::optional<DriveScan> scan{std::in_place, DriveScan::Services{files, executor, style},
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

// On Windows a track stays on its drive until the user gives the drive a folder.
TEST(windowsKeepsTheDrives) {
    static constexpr auto kWindows = jl::path::Style::Windows;
    static constexpr std::string_view kPlaylist = "A:\\a.flac\nfile://D:\\Music\\x.flac\n\\\\nas\\music\\y.flac\n";
    Fixture f(kWindows);
    f.files->addFile("/old/a.fplite", kPlaylist);
    f.scan->start("/old");
    f.executor->runAll();
    CHECK((f.drives == Texts{{"A:", ""}, {"D:", ""}, {"\\\\nas\\music", ""}}));
    const std::string fallback = defaultMusicFolder(kWindows);
    CHECK_EQ(fallback, "");
    CHECK(f.scan->mapping(fallback).folders.empty());
    struct : jl::Log {
        void line(std::string_view text) override { CHECK_EQ(std::string(text), ""); }
    } log;
    CHECK((oldPlaylistTracks(kPlaylist, f.scan->mapping(fallback), kWindows, log) == Strings{"A:\\a.flac", "D:\\Music\\x.flac", "\\\\nas\\music\\y.flac"}));
    f.scan->setFolder("D:", "E:\\Moved");
    CHECK((oldPlaylistTracks(kPlaylist, f.scan->mapping(fallback), kWindows, log) == Strings{"A:\\a.flac", "E:\\Moved\\Music\\x.flac", "\\\\nas\\music\\y.flac"}));
}

TEST(textsOfEachPlatform) {
    using jl::path::Style;
    CHECK_EQ(defaultMusicFolder(Style::Posix), "/Volumes/music");
    CHECK_EQ(drive_window::driveLabel("D:"), "D: ->");
    CHECK_EQ(drive_window::chooseMessage("D:"), "Select folder to map D: to:");
    CHECK_EQ(std::string(drive_window::folderPrompt(Style::Posix)), "/Volumes/...");
    CHECK_EQ(std::string(drive_window::defaultLabel(Style::Posix)), "Default base path (for unmatched drives):");
    CHECK_EQ(std::string(drive_window::folderPrompt(Style::Windows)), "Unchanged");
    CHECK_EQ(std::string(drive_window::defaultLabel(Style::Windows)), "Default base path (for relative paths):");
}

TEST(goneWhileItReads) {
    Fixture f;
    f.files->addFile("/old/a.fplite", std::string_view("A:\\x\n"));
    f.scan->start("/old");
    f.scan.reset();
    f.executor->runAll();
    CHECK(f.drives.empty());
}
