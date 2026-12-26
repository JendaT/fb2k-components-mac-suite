//
//  IntakeAutoScanDriverTests.cpp
//  foo_jl_intake
//
//  The auto-scan at work: the two stories of Scenarios.h, the wall clock and
//  sleep, the end of a gc mute without another event, and drive and share
//  paths.
//

#include "common/tests/Fakes.h"
#include "intake/IntakeAutoScanDriver.h"
#include "intake/tests/Scenarios.h"

#include <functional>
#include <utility>

using namespace scenario;
using std::chrono::seconds;

namespace {

struct Rig final : ScanRig {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::vector<MountEntry> mounts = scanMounts();
    std::vector<std::string> folders = {"/usr"};
    std::vector<std::string> looked;  // at links and folders
    std::function<void()> whileLooking;  // on the main thread, before the answer gets there
    WatchEventId eventId = 50;
    std::unique_ptr<AutoScanDriver> driver;

    explicit Rig(jl::path::Style style = kPosix) {
        const jl::MonoTime start = executor->clock().continuous();
        g_second = [this, start] {
            return std::chrono::floor<seconds>(executor->clock().continuous() - start).count();
        };
        AutoScanDriver::Host host;
        host.executor = executor;
        host.clock = std::shared_ptr<jl::Clock>(executor, &executor->clock());
        host.style = style;
        host.readMounts = [this] { return mounts; };
        host.readLink = [this](const std::string &path, std::string &) {
            looked.push_back(path);
            return LinkCheck::NotLink;
        };
        host.isFolder = [this](const std::string &path) {
            looked.push_back(path);
            if (whileLooking) executor->postMain(std::exchange(whileLooking, nullptr));
            return std::find(folders.begin(), folders.end(), path) != folders.end();
        };
        host.currentEventId = [this] { return eventId; };
        host.laneFree = [this] { return laneFree; };
        host.startScan = [this](const AutoScanJob &job, AutoScanDone then) {
            if (!offered(job)) return answer == Answer::Refuse ? AutoScanStart::Refused : AutoScanStart::LaneTaken;
            done = std::move(then);
            return AutoScanStart::Started;
        };
        host.afterRunScan = [](const std::function<void()> &fn) {
            note("after the run scan");
            fn();
        };
        driver = std::make_unique<AutoScanDriver>(std::move(host));
    }
    void run(jl::Millis time) {
        for (executor->runAll(); time.count() > 0; time -= jl::Millis(100)) {
            executor->advance(jl::Millis(100));
            executor->runAll();
        }
    }
    void wait(int s) override { run(seconds(s)); }
    void sink(const std::vector<AutoScanEvent> &events) override { driver->sink(events); }
    void afterLoad(const LoaderStatus &status) override { driver->afterLoad(status); }
    void setEnabled(bool on) override { driver->setEnabled(on); }
    bool wanted(uint64_t t) override { return driver->wanted(t); }
    uint64_t mute(const std::vector<std::string> &roots) override { return driver->muteGc(roots); }
    void unmute(uint64_t id) override { driver->unmuteGc(id); }
    void shutdown() override { driver->shutdown(); }
};

void same(const Lines &got, const Lines &expected) {
    for (size_t i = 0; i < std::max(got.size(), expected.size()); i++) {
        CHECK_EQ(i < got.size() ? got[i] : "(end)", i < expected.size() ? expected[i] : "(end)", "the story");
    }
}

} // anonymous namespace

TEST(startupAndArchives) {
    g_context = "startup";
    Rig rig;
    same(scanStartup(rig), {
        "1 after the run scan",
        "1 [intake] auto-scan: startup: income local is local: scanning it once",
        "1 [intake] auto-scan: startup: income share is on a network volume: scanned on new files only",
        "1 [intake] auto-scan: startup: income gone is missing: not scanned",
        "1 scan local startup",
        "2 wanted",
        "7 scan local rescan /usr/a.zip /usr/b.zip",
        "8 [intake] auto-scan: local: 2 archives left after a scan that made no progress; scan it by hand",
        "9 [intake] auto-scan: new files in income share; scanning it once they stopped for 60 s",
        "94 scan share",
        "97 [intake] auto-scan: income share is not scanned automatically again this session (its scan was stopped at the 15-minute cap)",
    });
}

TEST(newFiles) {
    g_context = "new files";
    Rig rig;
    same(scanNewFiles(rig), {
        "0 [intake] auto-scan: the CLI 0.5.0 does not offer scan; income folders are not scanned automatically",
        "2 [intake] auto-scan: gc on 2 folder(s) in income folders: their events are no arrivals from event id # until gc exits",
        "2 one mute",
        "3 [intake] auto-scan: new files in income gone; scanning it once they stopped for 60 s",
        "4 [intake] auto-scan: new files in income local; scanning it once they stopped for 60 s",
        "63 [intake] auto-scan: income gone is missing or not mounted; not scanned",
        "64 scan local: lane taken",
        "69 scan local: refused",
        "71 [intake] auto-scan: new files in income local; scanning it once they stopped for 60 s",
        "131 scan local",
        "133 not wanted",
        "134 [intake] auto-scan: new files in income local; scanning it once they stopped for 60 s",
        "135 no mute",
    });
}

TEST(sleepCounts) {
    g_context = "sleep";
    Rig rig;
    rig.setEnabled(true);
    rig.afterLoad(scanStatus(LoaderState::Ready, true));
    rig.wait(1);
    rig.done(AutoScanExit::Finished, {});
    scenario::begin();
    rig.sink(newFile("/usr/Album/01.flac"));
    rig.wait(1);
    rig.executor->sleep(seconds(100));
    rig.wait(0);
    CHECK(finish().back() == "102 scan local", "due while asleep: on waking");
}

TEST(offWhileItLooks) {
    g_context = "off";
    Rig rig;
    rig.setEnabled(true);
    rig.afterLoad(scanStatus(LoaderState::Ready, true));
    rig.wait(1);
    rig.done(AutoScanExit::Finished, {});
    rig.token = 0;
    scenario::begin();
    bool turnedOff = false;
    rig.whileLooking = [&] {
        turnedOff = true;
        rig.setEnabled(false);
    };
    rig.sink(newFile("/usr/Album/01.flac"));
    rig.wait(61);
    CHECK(turnedOff && rig.token == 0, "no scan starts");
    rig.setEnabled(true);
    rig.sink(newFile("/usr/Album/02.flac"));
    rig.wait(61);
    CHECK(rig.token != 0, "until it is on again");
    finish();
}

TEST(muteLingers) {
    g_context = "mute";
    Rig rig;
    rig.setEnabled(true);
    rig.afterLoad(scanStatus(LoaderState::Ready, true));
    rig.wait(1);
    rig.done(AutoScanExit::Finished, {});
    const auto starts = [&rig](WatchEventId id) {
        std::vector<AutoScanEvent> events = newFile("/usr/Placed/01.flac");
        events[0].id = id;
        rig.token = 0;
        rig.sink(events);
        rig.wait(61);
        if (rig.token == 0) return false;
        rig.done(AutoScanExit::Finished, {});
        return true;
    };
    scenario::begin();
    const uint64_t mute = rig.mute({"/usr/Placed"});
    rig.eventId = 60;
    CHECK(!starts(55), "a rename by gc");
    rig.unmute(mute);
    rig.unmute(mute);
    CHECK(!starts(59), "delivered late");
    rig.wait(9 * 60);
    CHECK(starts(59), "after ten minutes nothing is held back");
    const uint64_t second = rig.mute({"/usr/Placed"});
    rig.eventId = 65;
    rig.unmute(second);
    CHECK(!starts(62), "held back again");
    CHECK(starts(66) && starts(62), "nor after a later event");
    finish();
}

TEST(windowsPaths) {
    g_context = "windows";
    Rig rig(kWindows);
    rig.mounts = {{"C:\\", "C:\\", "NTFS", true}, {"Z:\\", "\\\\nas\\music", "smbfs", false}};
    rig.folders = {"C:\\Income"};
    LoaderStatus status = scanStatus(LoaderState::Ready, true);
    status.autoScanIncomes.clear();
    for (const auto &[name, path] : {std::pair{"local", "C:\\Income"}, {"drive", "Z:\\Income"}, {"share", "\\\\nas\\music\\Income"}, {"gone", "D:\\Income"}}) {
        AutoScanIncome income{name, path, path, {}};
        normalizePath(path, income.fsKey, kWindows);
        status.autoScanIncomes.push_back(income);
    }
    scenario::begin();
    rig.setEnabled(true);
    rig.afterLoad(status);
    rig.wait(1);
    rig.done(AutoScanExit::Finished, {"C:\\Income\\b.zip", "c:/Income/a.zip"});
    rig.wait(6);
    rig.done(AutoScanExit::Finished, {"C:/Income/a.zip", "C:\\Income\\b.zip"});
    CHECK(rig.mute({"c:\\income\\Placed"}) != 0, "a gc in the income folder");
    std::vector<AutoScanEvent> gc = newFile("C:\\Income\\Placed\\01.flac");
    gc[0].id = 60;
    rig.sink(gc);
    rig.wait(61);
    rig.sink(newFile("\\\\nas\\music\\Income\\New\\01.flac"));
    rig.wait(61);
    same(finish(), {
        "0 after the run scan",
        "0 [intake] auto-scan: startup: income local is local: scanning it once",
        "0 [intake] auto-scan: startup: income drive is on a network volume: scanned on new files only",
        "0 [intake] auto-scan: startup: income share is on a network volume: scanned on new files only",
        "0 [intake] auto-scan: startup: income gone is missing: not scanned",
        "0 scan local startup",
        "6 scan local rescan C:/Income/a.zip C:/Income/b.zip",
        "7 [intake] auto-scan: local: 2 archives left after a scan that made no progress; scan it by hand",
        "7 [intake] auto-scan: gc on 1 folder(s) in income folders: their events are no arrivals from event id # until gc exits",
        "68 [intake] auto-scan: new files in income share; scanning it once they stopped for 60 s",
        "128 scan share",
    });
    const bool stayedOff = std::all_of(rig.looked.begin(), rig.looked.end(), [](const std::string &p) { return p.starts_with("C:\\"); });
    CHECK(stayedOff && !rig.looked.empty(), "nothing on a share or an unknown drive is examined");
}
