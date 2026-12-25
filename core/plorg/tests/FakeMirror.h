//
//  FakeMirror.h
//
//  A computer with disks and a share for the tests of MirrorController.
//

#pragma once

#include "common/tests/Fakes.h"
#include "plorg/MirrorController.h"
#include "plorg/PlorgSettings.h"

#include <functional>
#include <string>
#include <utility>
#include <vector>

namespace fake_mirror {

struct Log final : jl::Log {
    std::vector<std::string> lines;
    std::function<void(const std::string &)> told = [this](const std::string &line) { lines.push_back(line); };
    void line(std::string_view text) override { told(std::string(text)); }
};

// What isn't set does nothing.
struct Host final : jl::plorg::MirrorHost {
    std::function<std::vector<jl::plorg::MirrorVolume>()> disks = [] { return std::vector<jl::plorg::MirrorVolume>(); };
    std::function<std::string(const std::string &)> target = [](const std::string &) { return std::string(); };
    std::function<jl::plorg::WalkResult(const std::string &folder, bool cancelled)> walked = [](const std::string &, bool) {
        return jl::plorg::WalkResult{.ok = true};
    };
    std::function<void(const jl::plorg::WalkResult &, bool discarded)> told = [](const jl::plorg::WalkResult &, bool) {};
    std::function<std::string(jl::WallTime)> time = [](jl::WallTime) { return std::string("12:00"); };
    bool watching = false;
    std::string walkedMount, walkedDisk;  // what the last walk had to find

    void startWatching() override { watching = true; }
    void stopWatching() override { watching = false; }
    std::vector<jl::plorg::MirrorVolume> volumes() override { return disks(); }
    std::string linkTarget(const std::string &folder) override { return target(folder); }
    jl::plorg::WalkResult walk(const std::string &folder, const std::string &mountPath, const std::string &uuid,
                               const jl::CancelToken &cancel) override {
        walkedMount = mountPath;
        walkedDisk = uuid;
        return walked(folder, cancel.cancelled());
    }
    std::string number(size_t n) override { return '#' + std::to_string(n); }
    std::string shortTime(jl::WallTime t) override { return time(t); }
    void scanned(double, const jl::plorg::WalkResult &result, bool discarded) override { told(result, discarded); }
};

struct Setup {
    explicit Setup(std::string home = "/Users/u", jl::path::Style style = jl::path::Style::Posix)
        : mirror(std::make_unique<jl::plorg::MirrorController>(jl::plorg::MirrorController::Services{
              host, snapshots, settings, log, executor, clock, std::move(home), style})) {}

    std::shared_ptr<Host> host = std::make_shared<Host>();
    std::shared_ptr<jl::plorg::MirrorSnapshotHolder> snapshots = std::make_shared<jl::plorg::MirrorSnapshotHolder>();
    std::shared_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();
    std::shared_ptr<Log> log = std::make_shared<Log>();
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::unique_ptr<jl::plorg::MirrorController> mirror;

    void runLane() { executor->runLane("com.foobar2000.plorg.mirror-scan"); }
    void finishScan() {
        runLane();
        executor->runMain();
    }
};

} // namespace fake_mirror
