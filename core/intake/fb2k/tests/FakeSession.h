//
//  FakeSession.h
//
//  The session's service in FakeFoobar.h: one album in the income folder "D:\Income\One", which intake reports as
//  g_rest says. The other parts only say that they were called. Include it once in a program, after nothing else of here.
//

#pragma once

#include "intake/fb2k/tests/FakeFoobar.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/RunFilesFake.h"
#include "intake/tests/Suite.h"

using namespace jl;
using namespace jl::intake;

namespace {

const std::string kLog = "C:\\Users\\me\\Logs\\jl_intake.log";

struct Utc final : LocalCalendar {
    CivilTime local(WallTime t) const override { return utcCivil(t); }
    WallTime startOfDay(Date d) const override { return fromUtc({d}); }
    std::string displayDate(WallTime) const override { return {}; }
};

struct Streams final : WatchStreams {
    struct Stream final : WatchStream {
        void flush() override {}
    };
    Strings watched;
    std::function<void(std::vector<WatchEvent>)> send;  // of the last one
    std::unique_ptr<WatchStream> start(const Strings &paths, WatchEventId, double, std::function<void(std::vector<WatchEvent>)> events, std::string &) override {
        watched = paths;
        send = std::move(events);
        return std::make_unique<Stream>();
    }
};

struct Rest {
    std::shared_ptr<ManualExecutor> main{std::shared_ptr<ManualExecutor>(), &executor()};
    std::shared_ptr<ProcessesFake> loads = std::make_shared<ProcessesFake>(main), checks = std::make_shared<ProcessesFake>(main);
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(nullptr, kWindows);
    std::shared_ptr<Streams> streams = std::make_shared<Streams>();
    RootErrorStore errors{[] { return steadyNow(); }};
    std::string steps;
    Task volumes, settings;
    int statusChanges = 0;
    std::unique_ptr<AutoScanDriver> autoScan;
    int scans = 0;
    std::string status = "approved";  // of the one album
    std::string commands;             // more of the CLI's, JSON
    std::string more;                 // of its record, JSON
    RunFilesFake runs{"C:\\Cache\\"};
} g_rest;

std::chrono::steady_clock::time_point now() {
    return std::chrono::steady_clock::time_point(std::chrono::duration_cast<std::chrono::steady_clock::duration>(executor().clock().awake()));
}

SessionHost makeHost() {
    Rest &r = g_rest;
    AutoScanDriver::Host scan;
    scan.executor = r.main;
    scan.clock = intakeClock();
    scan.readMounts = mountTable;
    scan.readLink = [](const std::string &, std::string &) { return LinkCheck::NotLink; };
    scan.isFolder = [](const std::string &) { return true; };
    scan.currentEventId = [] { return WatchEventId(1); };
    scan.laneFree = [] { return true; };
    scan.startScan = [](const AutoScanJob &, AutoScanDone done) {
        g_rest.scans++;
        g_rest.main->postMain([done] { done(AutoScanExit::Finished, {}); });
        return AutoScanStart::Started;
    };
    scan.afterRunScan = [](std::function<void()> fn) { fn(); };
    r.autoScan = std::make_unique<AutoScanDriver>(std::move(scan));

    SessionHost h;
    ServiceSystem &s = h.system;
    s.executor = r.main;
    s.loader.executor = r.main;
    s.loader.processes = r.loads;
    s.loader.host.files = {[](const std::string &path) { return path.starts_with("C:\\Intake\\"); }, [](const std::string &) { return true; }};
    s.loader.now = now;
    s.loader.files = &sidecarFiles();
    s.loader.readLink = [](const std::string &, std::string &) { return LinkCheck::NotLink; };
    s.loader.readMounts = mountTable;
    s.loader.currentEventId = [] { return WatchEventId(1); };
    s.watch.executor = r.main;
    s.watch.streams = r.streams;
    s.watch.now = [] { return DebounceWindow::TimePoint(std::chrono::duration_cast<DebounceWindow::Duration>(executor().clock().awake())); };
    s.checks = r.checks;
    s.bundled = {"C:\\Intake\\bundled.exe", "0.6.0"};
    s.checkBundled = [](const std::string &) { return PathCheck::Ok; };
    s.exists = [](const std::string &) { return true; };
    s.environment = [] { return Strings{"PATH=C:\\Windows"}; };
    s.observe = [](Task volumes, Task settings) {
        g_rest.volumes = std::move(volumes);
        g_rest.settings = std::move(settings);
        return std::shared_ptr<void>(&g_rest, [](void *) { g_rest.volumes = g_rest.settings = nullptr; });
    };
    s.statusChanged = [] { g_rest.statusChanges++; };
    h.logFile = {kLog, r.files, intakeClock(), std::make_shared<Utc>(), kWindows};
    h.autoScan = r.autoScan.get();
    h.errors = &r.errors;
    h.startRunScan = [] { g_rest.steps += "run scan;"; };
    h.stopActions = [] { g_rest.steps += "actions end;"; };
    return h;
}

// Answers the loader's calls until it has none.
void load() {
    const auto reply = [](const std::string &data) { return R"({"ok":true,"data":)" + data + R"(,"errors":[]})"; };
    for (int i = 0; i < 6; i++) {
        executor().runAll();
        ProcessesFake &p = *g_rest.loads;
        if (p.calls.empty() || p.calls.back().ended) return;
        const std::string word = p.word(p.calls.size() - 1);
        p.answer(p.calls.size() - 1, 0,
                 reply(word == "version" ? R"({"cli":"0.6.0","schema":1,"commands":["status","income","version","scan")" + g_rest.commands + "]}"
                       : word == "income" ? R"([{"name":"dump","path":"D:\\Income","exists":true}])"
                                          : R"([{"id":"itk_00000001","status":")" + g_rest.status + R"(","root_path":"D:\\Income\\One")" + g_rest.more + "}]"));
    }
    executor().runAll();
}

void pass(Millis time) {
    executor().advance(time);
    executor().runAll();
}

bool inConsole(const std::string &part) {
    return std::ranges::any_of(FakeConsole::lines, [&](const std::string &line) { return line.find(part) != std::string::npos; });
}

} // namespace
