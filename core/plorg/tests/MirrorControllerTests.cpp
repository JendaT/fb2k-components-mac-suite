//
//  MirrorControllerTests.cpp
//  foo_plorg
//
//  The mirror SSD by itself: connecting, scanning, failing and what is published.
//

#include "common/tests/Check.h"
#include "plorg/tests/FakeMirror.h"

#include <chrono>
#include <string>

using namespace jl::plorg;
using namespace std::chrono_literals;
using jl::path::Style;

namespace {

const std::string kDisk = "AAAAAAAA-0000-0000-0000-000000000001";
const MirrorVolume kVolume{kDisk, "SSD", "/Volumes/SSD", "disk4s1"};

struct Setup : fake_mirror::Setup {
    bool present = true;
    int walks = 0;
    std::string folder;
    WalkResult next{.ok = true, .keys = {1, 2}, .fileCount = 2};

    Setup() {
        settings->setString(settings::kMirrorVolumeUUID, kDisk);
        settings->setString(settings::kMirrorShareFolder, "~/Share");
        host->disks = [this] { return present ? std::vector<MirrorVolume>{kVolume} : std::vector<MirrorVolume>(); };
        host->walked = [this](const std::string &f, bool) {
            walks++;
            folder = f;
            return next;
        };
    }
    MirrorState state() const { return snapshots->current()->state; }
};

} // namespace

TEST(firstScanAfterTheStart) {
    Setup s;
    CHECK(!s.snapshots->current());
    CHECK_EQ(s.mirror->statusText(), "Off: no SSD chosen");
    s.mirror->start();
    CHECK(s.host->watching && s.state() == MirrorState::Indexing);
    CHECK_EQ(s.mirror->statusText(), "Scanning...");
    CHECK_EQ(s.settings->getInt(settings::kMirrorEnabled, -1), int64_t(1));    // the setup from before the checkbox
    s.finishScan();
    CHECK(s.state() == MirrorState::Ready && s.snapshots->current()->index->size() == 2);
    CHECK_EQ(s.mirror->statusText(), "Connected at /Volumes/SSD: #2 files, scanned 12:00");
    CHECK_EQ(s.settings->getString(settings::kMirrorVolumeName, ""), "SSD");
    s.mirror->start();
    CHECK_EQ(s.walks, 1);
}

TEST(nothingChosenChangesNoSetting) {
    fake_mirror::Setup s;
    s.mirror->start();
    CHECK(s.snapshots->current()->state == MirrorState::Off);
    CHECK_EQ(s.settings->getInt(settings::kMirrorEnabled, -1), int64_t(-1));
}

TEST(scansEveryQuarterOfAnHourWhileConnected) {
    Setup s;
    s.mirror->start();
    s.finishScan();
    s.executor->advance(14min);
    s.finishScan();
    CHECK_EQ(s.walks, 1);
    s.executor->advance(1min);
    CHECK_EQ(s.mirror->statusText(), "Connected at /Volumes/SSD: #2 files, scanned 12:00. Rescanning...");
    s.finishScan();
    CHECK_EQ(s.walks, 2);
    s.mirror->diskEvent(MirrorController::DiskEvent::Disappeared, {"", "", "", "disk4s1"});   // known by its device alone
    CHECK(s.state() == MirrorState::NotConnected && !s.snapshots->current()->index);
    s.executor->advance(60min);
    CHECK_EQ(s.walks, 2);
}

// The system may put the scans together with other work, to save power.
TEST(scanMayBeAMinuteLate) {
    struct Timers final : jl::Executor {
        std::shared_ptr<jl::ManualExecutor> base;
        jl::Millis interval{}, tolerance{};
        bool onMain() const override { return base->onMain(); }
        void postMain(jl::Task t) override { base->postMain(std::move(t)); }
        void post(jl::Priority p, jl::Task t) override { base->post(p, std::move(t)); }
        std::shared_ptr<jl::Lane> makeLane(std::string name, jl::Priority p, int width) override { return base->makeLane(std::move(name), p, width); }
        jl::TimerToken after(jl::Millis delay, jl::Task t, jl::WhileTracking w) override { return base->after(delay, std::move(t), w); }
        jl::TimerToken every(jl::Millis i, jl::Millis late, jl::Task t, jl::WhileTracking w) override {
            interval = i;
            tolerance = late;
            return base->every(i, late, std::move(t), w);
        }
        jl::TimerToken atWall(jl::WallTime when, jl::Task t) override { return base->atWall(when, std::move(t)); }
        void parallelFor(std::size_t n, const std::function<void(std::size_t)> &body) override { base->parallelFor(n, body); }
    };
    Setup s;
    const auto timers = std::make_shared<Timers>();
    timers->base = s.executor;
    MirrorController mirror({s.host, s.snapshots, s.settings, s.log, timers, s.clock, "/Users/u", Style::Posix});
    mirror.start();
    CHECK(timers->interval == 15min && timers->tolerance == 1min);
}

TEST(requestsDuringAScanBecomeOne) {
    Setup s;
    s.mirror->start();
    s.mirror->rescanNow();
    s.mirror->rescanNow();
    s.finishScan();
    CHECK_EQ(s.walks, 1);
    s.finishScan();
    s.finishScan();
    CHECK_EQ(s.walks, 2);
}

TEST(resultOfAnotherMountDoesNotCount) {
    Setup s;
    s.mirror->start();
    s.runLane();
    s.mirror->diskEvent(MirrorController::DiskEvent::Disappeared, kVolume);
    s.mirror->diskEvent(MirrorController::DiskEvent::Appeared, kVolume);
    s.executor->runMain();
    CHECK(s.state() == MirrorState::Indexing);
    s.finishScan();
    CHECK(s.state() == MirrorState::Ready && s.walks == 2);
}

TEST(failedScan) {
    Setup s;
    s.next = {.ok = false, .error = "cannot read"};
    s.mirror->start();
    s.finishScan();
    CHECK(s.state() == MirrorState::ScanFailed);
    CHECK_EQ(s.mirror->statusText(), "Scan failed: cannot read");
    CHECK_EQ(s.log->lines.back(), "Scan failed: cannot read");
    s.mirror->rescanNow();
    CHECK(s.state() == MirrorState::ScanFailed);                   // also while the retry runs
    s.next = {.ok = true};
    s.finishScan();
    CHECK(s.state() == MirrorState::Ready);
    s.next = {.ok = false, .rootMissing = true, .error = "gone"};
    s.mirror->rescanNow();
    s.finishScan();
    CHECK(s.state() == MirrorState::Ready);                        // the last list is still the best there is
    CHECK_EQ(s.mirror->statusText(), "Connected at /Volumes/SSD: #0 files, scanned 12:00. SSD folder not found");
}

TEST(otherFolderOnTheDisk) {
    Setup s;
    s.mirror->start();
    s.finishScan();
    s.settings->setString(settings::kMirrorSubfolder, "music/./hq/");
    s.mirror->settingsChanged();
    CHECK(s.state() == MirrorState::Indexing);
    s.finishScan();
    CHECK_EQ(s.folder, "/Volumes/SSD/music/hq");
    s.settings->setString(settings::kMirrorSubfolder, "../x");
    s.mirror->settingsChanged();
    CHECK(s.state() == MirrorState::Off);
    CHECK_EQ(s.mirror->statusText(), "Folder on the SSD is not a relative path");
}

TEST(linkThatLeadsElsewhereMapsWithTheNextScan) {
    Setup s;
    std::string target = "/Volumes/nas";
    s.host->target = [&](const std::string &) { return target; };
    s.mirror->start();
    s.finishScan();
    CHECK_EQ(s.snapshots->current()->prefixes.at(1).raw, "file:///Volumes/nas/");
    target = "/Volumes/nas-1";
    s.mirror->rescanNow();
    CHECK_EQ(s.snapshots->current()->prefixes.at(1).raw, "file:///Volumes/nas-1/");
}

TEST(stopIsFinal) {
    Setup s;
    int told = 0;
    bool cancelled = false;
    const auto token = s.mirror->published.add([&] { told++; });
    s.host->walked = [&](const std::string &, bool c) {
        cancelled = c;
        return WalkResult{.ok = true};
    };
    s.mirror->start();
    CHECK_EQ(told, 1);
    s.mirror->stop();
    s.finishScan();
    s.mirror->settingsChanged();
    s.mirror->rescanNow();
    s.mirror->diskEvent(MirrorController::DiskEvent::Disappeared, kVolume);
    s.executor->advance(60min);
    CHECK(cancelled && !s.host->watching);
    CHECK_EQ(told, 1);
}

TEST(controllerMayGoDuringAScan) {
    Setup s;
    s.mirror->start();
    s.mirror.reset();
    s.finishScan();
    CHECK(s.state() == MirrorState::Indexing);
}

TEST(shareFolderSetting) {
    CHECK(isValidShareFolder("", "/Users/u", Style::Posix) && isValidShareFolder(" \n", "/Users/u", Style::Posix));
    CHECK(isValidShareFolder(" ~/Share ", "/Users/u", Style::Posix) && isValidShareFolder("/a", "", Style::Posix));
    CHECK(!isValidShareFolder("relative", "/Users/u", Style::Posix) && !isValidShareFolder("/", "/Users/u", Style::Posix));
}

// The walk refuses any other disk, so it has to be told the right one.
TEST(walkIsToldTheDiskToAccept) {
    Setup s;
    s.mirror->start();
    s.finishScan();
    CHECK_EQ(s.host->walkedMount, "/Volumes/SSD");
    CHECK_EQ(s.host->walkedDisk, kDisk);
    const std::string other = "BBBBBBBB-0000-0000-0000-000000000002";
    s.host->disks = [&] { return std::vector<MirrorVolume>{kVolume, {other, "Other", "/Volumes/Other", "disk5s1"}}; };
    s.settings->setString(settings::kMirrorVolumeUUID, "bbbbbbbb-0000-0000-0000-000000000002");
    s.settings->setString(settings::kMirrorSubfolder, "music");
    s.mirror->settingsChanged();
    s.finishScan();
    CHECK_EQ(s.host->walkedMount, "/Volumes/Other");
    CHECK_EQ(s.host->walkedDisk, other);
    CHECK_EQ(s.folder, "/Volumes/Other/music");
}

TEST(windowsPaths) {
    fake_mirror::Setup s("C:\\Users\\u", Style::Windows);
    std::string folder;
    s.host->disks = [] { return std::vector<MirrorVolume>{{kDisk, "SSD", "E:\\", "1"}}; };
    s.host->target = [](const std::string &) { return std::string("\\\\nas\\music"); };
    s.host->walked = [&](const std::string &f, bool) {
        folder = f;
        return WalkResult{.ok = true, .keys = {keyForRelativePath("a\\b.flac", 8)}, .fileCount = 1};
    };
    s.settings->setString(settings::kMirrorVolumeUUID, kDisk);
    s.settings->setString(settings::kMirrorShareFolder, "~/Share");
    s.settings->setString(settings::kMirrorSubfolder, "music/hq");
    s.mirror->start();
    s.finishScan();
    CHECK_EQ(folder, "E:\\music\\hq");
    CHECK_EQ(s.host->walkedMount, "E:\\");
    const auto snapshot = s.snapshots->current();
    for (const std::string track : {"file://C:\\Users\\u\\Share\\a\\b.flac", "file://\\\\NAS\\music\\A\\b.flac"})
        CHECK(mirrorValueForPath(snapshot.get(), track.data(), track.size()) == MirrorValue::OnSSD);
    s.settings->setString(settings::kMirrorSubfolder, "..\\other");
    s.mirror->settingsChanged();
    CHECK_EQ(s.mirror->statusText(), "Folder on the SSD is not a relative path");
    CHECK(isValidShareFolder("\\\\nas\\music", "", Style::Windows) && !isValidShareFolder("\\music", "", Style::Windows));
}
