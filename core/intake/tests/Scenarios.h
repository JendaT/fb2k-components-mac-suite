//
//  Scenarios.h
//  foo_jl_intake
//
//  A session's worth of auto-scan, status bar and field refreshes, written
//  down as lines: what was logged, started, shown and refreshed, and in which
//  second. Each works through a rig, so that the same story can be told to
//  whatever does the work.
//

#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <utility>
#include <vector>

#include "intake/IntakeActivity.h"
#include "intake/IntakeAutoScan.h"
#include "intake/IntakeFields.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakeLog.h"
#include "intake/IntakePath.h"
#include "intake/IntakeView.h"
#include "intake/tests/Suite.h"

namespace scenario {

using namespace jl::intake;
using Lines = std::vector<std::string>;

inline Lines g_lines;
inline std::function<std::int64_t()> g_second;  // since the story began

// Any thread.
inline void note(const std::string &text) {
    static std::mutex mutex;
    std::lock_guard<std::mutex> lock(mutex);
    g_lines.push_back(std::to_string(g_second()) + " " + text);
}

// Event ids and measured times differ from run to run.
inline std::string withoutNumbersAfter(std::string text, const std::string &word) {
    for (size_t at = text.find(word); at != std::string::npos; at = text.find(word, at + word.size())) {
        const size_t from = at + word.size();
        size_t end = from;
        while (end < text.size() && ((text[end] >= '0' && text[end] <= '9') || text[end] == '.')) end++;
        text.replace(from, end - from, "#");
    }
    return text;
}

inline void begin() {
    g_lines.clear();
    setLogLevel(LogLevel::Debug);
    setLogBackend([](LogLevel, const char *line) {
        std::string text = withoutNumbersAfter(line, "event id ");
        for (const char *word : {" rows in ", "main thread ", "/Volumes, "}) text = withoutNumbersAfter(text, word);
        note(text);
    });
}

inline Lines finish() {
    setLogBackend(nullptr);
    return std::move(g_lines);
}

// --- auto-scan ---

struct ScanRig {
    virtual ~ScanRig() = default;
    virtual void wait(int seconds) = 0;
    virtual void sink(const std::vector<AutoScanEvent> &events) = 0;
    virtual void afterLoad(const LoaderStatus &status) = 0;
    virtual void setEnabled(bool on) = 0;
    virtual bool wanted(uint64_t token) = 0;
    virtual uint64_t mute(const std::vector<std::string> &roots) = 0;
    virtual void unmute(uint64_t id) = 0;
    virtual void shutdown() = 0;

    // What the lane does with a scan.
    bool laneFree = true;
    enum class Answer { Start, LaneTaken, Refuse } answer = Answer::Start;
    uint64_t token = 0;
    std::function<void(AutoScanExit, const std::vector<std::string> &)> done;
    // True: it starts.
    bool offered(const AutoScanJob &job) {
        std::string line = "scan " + job.income.name + (job.startup ? " startup" : "") + (job.rescan ? " rescan" : "");
        for (const std::string &left : job.deferredBefore) line += " " + left;
        note(line + (answer == Answer::Start ? "" : answer == Answer::Refuse ? ": refused" : ": lane taken"));
        token = job.token;
        if (answer == Answer::LaneTaken) laneFree = false;  // by whoever took it in the meantime
        return answer == Answer::Start;
    }
};

// "/usr" is a folder on any Mac, "/usr/none" nowhere, "/Volumes/share" a share.
inline std::vector<MountEntry> scanMounts() {
    return {{"/", "/dev/disk3s1s1", "apfs", true}, {"/Volumes/share", "//user@nas/share", "smbfs", false}};
}

inline LoaderStatus scanStatus(LoaderState state, bool offersScan) {
    LoaderStatus s;
    s.state = state;
    s.cliInfo.cli = "0.5.0";
    s.cliInfo.hasCommands = true;
    s.cliInfo.commands = {"status"};
    if (offersScan) s.cliInfo.commands.push_back("scan");
    for (const auto &[name, path] : {std::pair{"local", "/usr"}, {"share", "/Volumes/share/in"}, {"gone", "/usr/none"}}) {
        AutoScanIncome income;
        income.name = name;
        income.path = income.fsPath = income.fsKey = path;
        s.autoScanIncomes.push_back(income);
    }
    return s;
}

inline std::vector<AutoScanEvent> newFile(const char *path) {
    AutoScanEvent e;
    e.path = path;
    e.flags = fsevent::kItemIsFile | fsevent::kItemCreated | fsevent::kItemModified;
    e.id = 1;
    return {e};
}

inline Lines scanStartup(ScanRig &rig) {
    begin();
    rig.setEnabled(true);
    rig.afterLoad(scanStatus(LoaderState::Loading, true));
    rig.wait(1);
    rig.afterLoad(scanStatus(LoaderState::Ready, true));
    rig.wait(1);
    note(rig.wanted(rig.token) ? "wanted" : "not wanted");
    rig.done(AutoScanExit::Finished, {"/usr/b.zip", "/usr/a.zip"});
    rig.wait(6);
    rig.done(AutoScanExit::Finished, {"/usr/a.zip", "/usr/b.zip"});
    rig.wait(1);
    // New files, more of them later, and then a busy lane.
    rig.sink(newFile("/Volumes/share/in/Album/01.flac"));
    rig.wait(20);
    rig.sink(newFile("/Volumes/share/in/Album/02.flac"));
    rig.laneFree = false;
    rig.wait(62);
    rig.laneFree = true;
    rig.wait(5);
    rig.sink(newFile("/Volumes/share/in/Album/03.flac"));
    rig.wait(1);
    rig.done(AutoScanExit::CapKilled, {});
    rig.sink(newFile("/Volumes/share/in/Album/04.flac"));
    rig.wait(1);
    rig.afterLoad(scanStatus(LoaderState::Ready, true));
    rig.wait(1);
    return finish();
}

inline Lines scanNewFiles(ScanRig &rig) {
    begin();
    rig.setEnabled(true);
    rig.afterLoad(scanStatus(LoaderState::Ready, false));
    rig.afterLoad(scanStatus(LoaderState::Ready, false));
    rig.sink(newFile("/usr/Album/01.flac"));
    rig.wait(1);
    rig.afterLoad(scanStatus(LoaderState::Inert, true));
    rig.sink(newFile("/usr/Album/01.flac"));
    rig.wait(1);
    rig.afterLoad(scanStatus(LoaderState::Ready, true));
    // A gc's renames are no arrivals.
    const uint64_t none = rig.mute({"/elsewhere/Album"});
    const uint64_t mute = rig.mute({"/usr/Placed", "/usr/Other"});
    note(none == 0 && mute != 0 ? "one mute" : "?");
    std::vector<AutoScanEvent> gc = newFile("/usr/Placed/01.flac");
    gc[0].id = kWatchSinceNow - 1;
    rig.sink(gc);
    rig.wait(1);
    rig.unmute(mute);
    rig.sink(newFile("/usr/none/x.flac"));
    rig.wait(1);
    rig.sink(newFile("/usr/Album/01.flac"));
    rig.answer = ScanRig::Answer::LaneTaken;
    rig.wait(62);
    rig.answer = ScanRig::Answer::Refuse;
    rig.laneFree = true;
    rig.wait(5);
    rig.answer = ScanRig::Answer::Start;
    rig.sink(newFile("/usr/Album/02.flac"));
    rig.wait(61);
    // Off during a scan, and on again with new files since.
    rig.sink(newFile("/usr/Album/03.flac"));
    rig.wait(1);
    rig.setEnabled(false);
    note(rig.wanted(rig.token) ? "wanted" : "not wanted");
    rig.done(AutoScanExit::Finished, {"/usr/a.zip"});
    rig.sink(newFile("/usr/Album/04.flac"));
    rig.wait(1);
    rig.setEnabled(true);
    rig.sink(newFile("/usr/Album/05.flac"));
    rig.wait(1);
    rig.shutdown();
    rig.shutdown();
    note(rig.mute({"/usr/Placed"}) == 0 ? "no mute" : "?");
    rig.sink(newFile("/usr/Album/06.flac"));
    rig.afterLoad(scanStatus(LoaderState::Ready, true));
    rig.wait(65);
    return finish();
}

// --- views ---

struct Root {
    std::string id, path;
    IntakeStatus status;
};

inline std::shared_ptr<const IntakeView> viewOf(const std::vector<Root> &roots) {
    std::vector<IntakeRecord> records;
    for (const Root &root : roots) {
        IntakeRecord r;
        r.id = root.id;
        r.rootPath = root.path;
        normalizePath(root.path, r.rootKey, kPosix);
        r.status = root.status;
        r.statusText = intakeStatusName(root.status);
        records.push_back(std::move(r));
    }
    return IntakeView::make(IntakeSnapshot::build(std::move(records), MemberTable()), nullptr);
}

// --- the status bar ---

struct HubRig {
    virtual ~HubRig() = default;
    virtual void wait(int seconds) = 0;
    virtual const ActivityModel &model() = 0;
    virtual int64_t nowMs() = 0;
    virtual void onChange(std::function<void()> handler) = 0;
    virtual void begin(const std::string &key, ActivityKind kind, size_t count, const std::string &label) = 0;
    virtual void beginRun(const std::string &stem, CliCommand command, const std::vector<std::string> &ids) = 0;
    virtual void deadline(const std::string &key, int64_t afterMs, const ActivityResult &result) = 0;
    virtual void rename(const std::string &key, ActivityKind kind, size_t count, const std::string &label) = 0;
    virtual void progress(const std::string &key, uint32_t done, uint32_t total, const std::string &label) = 0;
    virtual void end(const std::string &key, const ActivityResult &result) = 0;
    virtual void clear() = 0;
    virtual void published(std::shared_ptr<const IntakeView> view) = 0;  // the current one from now on
    virtual std::string labelFor(const std::string &id, const std::string &rootPath) = 0;
};

inline Lines statusBar(HubRig &rig) {
    scenario::begin();
    rig.onChange([&rig] {
        const auto line = rig.model().line(rig.nowMs());
        note(line ? line->text + " " + std::to_string(line->done) + "/" + std::to_string(line->total) : std::string("nothing"));
    });
    const auto view = [](IntakeStatus one, IntakeStatus two) {
        return viewOf({{"itk_00000001", "/income/One", one}, {"itk_00000002", "/income/Two", two}});
    };
    ActivityResult good, bad;
    bad.succeeded = false;
    bad.reason = "no answer";

    rig.begin("a", ActivityKind::Assign, 2, "Fixture");
    rig.rename("a", ActivityKind::AssignThenPropose, 2, "Fixture");
    rig.rename("none", ActivityKind::AssignThenPropose, 2, "Fixture");
    rig.progress("a", 1, 2, "Fixture Two");
    rig.progress("a", 1, 2, "Fixture Two");
    rig.end("a", good);
    rig.end("a", good);
    rig.wait(9);
    note("still there");
    rig.wait(2);
    // A run follows the views.
    note(rig.labelFor("itk_00000001", "/income/One"));
    rig.published(view(IntakeStatus::Approved, IntakeStatus::Approved));
    note(rig.labelFor("itk_00000001", "") + ", " + rig.labelFor("itk_00000009", "/income/Nine/") + ", " +
         rig.labelFor("itk_00000009", ""));
    rig.beginRun("r1", CliCommand::Execute, {"itk_00000001", "itk_00000002"});
    rig.published(view(IntakeStatus::Placed, IntakeStatus::Approved));
    rig.wait(1);
    rig.published(view(IntakeStatus::Placed, IntakeStatus::Approved));
    rig.wait(1);
    rig.end(activityRunKey("r1"), good);
    rig.published(view(IntakeStatus::Placed, IntakeStatus::Placed));
    rig.wait(1);
    // No answer in time.
    rig.begin("b", ActivityKind::ExecuteDryRun, 1, "One");
    rig.deadline("b", 2000, bad);
    rig.wait(3);
    rig.end("b", good);
    rig.wait(11);
    rig.begin("c", ActivityKind::Swap, 3, "");
    rig.end("c", good);
    rig.clear();
    rig.clear();
    rig.begin("d", ActivityKind::Swap, 3, "");
    rig.published(view(IntakeStatus::Placed, IntakeStatus::Placed));
    rig.wait(11);
    return finish();
}

// --- fields ---

struct FieldRig {
    virtual ~FieldRig() = default;
    virtual void wait(int milliseconds) = 0;
    virtual void start() = 0;
    virtual void publish(std::shared_ptr<const IntakeView> view) = 0;
    virtual void reseed(const char *why) = 0;
    virtual void learn(const char *itemPath, const char *native) = 0;
    virtual void shutdown() = 0;
    // "-": none.
    virtual std::string value(uint32_t index, const std::string &path) = 0;

    // foobar2000's side.
    std::vector<std::string> rows;
    std::vector<MountEntry> mounts;
    static std::string canonical(const std::string &native) {
        note("canonical " + native);
        if (native == "/Volumes/broken/") throw 5;
        if (native == "/Volumes/music/") return "mac-volume://AAAA/";
        if (native == "/Volumes/odd/") return "mac-volume://BBBB/";
        return native;
    }
    static std::string native(const std::string &canonical) {
        note("native " + canonical);
        return canonical == "mac-volume://AAAA/" ? "/Volumes/music/" : "";
    }
};

inline Lines fieldRefreshes(FieldRig &rig) {
    begin();
    const auto view = [](IntakeStatus status) {
        return viewOf({{"itk_00000001", "/income/One", status}, {"itk_00000002", "/Volumes/music/Two", status},
                       {"itk_00000003", "/Volumes/late/Three", IntakeStatus::New}});
    };
    rig.mounts = {{"/", "/dev/disk3s1s1", "apfs", true}, {"/Volumes/music", "//user@nas/music", "smbfs", false},
                  {"/Volumes/odd", "/dev/disk4", "hfs", true}, {"/Volumes/none", "/dev/disk5", "hfs", true},
                  {"/volumes/broken", "/dev/disk6", "hfs", true}};
    rig.rows = {"file:///income/One/01.flac", "/income/One/02.flac", "/income/Other/01.flac", "mac-volume://AAAA/Two/01.flac",
                "file:///income/One/01.flac", "mac-volume://CCCC/Three/01.flac"};
    rig.reseed("too early");
    rig.start();
    rig.start();
    rig.wait(200);
    note("no view: " + rig.value(0, "/income/One/01.flac"));
    rig.publish(view(IntakeStatus::New));
    rig.wait(600);
    note(rig.value(0, "/income/One/01.flac") + " " + rig.value(0, "mac-volume://aaaa/Two/01.flac") + " " +
         rig.value(0, "mac-volume://CCCC/Three/01.flac") + " " + rig.value(kIntakeFieldCount, "/income/One/01.flac"));
    // Two changes at once are one refresh, and the next waits its second.
    rig.publish(view(IntakeStatus::Proposed));
    rig.publish(view(IntakeStatus::Approved));
    rig.wait(400);
    rig.publish(view(IntakeStatus::Rejected));
    rig.wait(500);
    note("not yet");
    rig.wait(400);
    // A volume id learned from a row, one that can't be, and one known.
    rig.learn("mac-volume://CCCC/Three/01.flac", "/Volumes/late/Three/01.flac");
    rig.learn("mac-volume://cccc/Three/01.flac", "/Volumes/late/Three/01.flac");
    rig.learn("mac-volume://DDDD/Three/01.flac", "/elsewhere/02.flac");
    rig.learn("mac-volume://DDDD/Three/01.flac", "/elsewhere/02.flac");
    rig.learn("mac-volume://AAAA/Two/01.flac", "/Volumes/music/Two/01.flac");
    rig.learn("/income/One", "/income/One");
    rig.wait(1200);
    note(rig.value(0, "mac-volume://CCCC/Three/01.flac"));
    // Asked again while it reads: once more after it.
    rig.mounts.resize(2);
    rig.reseed("mount change");
    rig.reseed("refresh");
    rig.wait(300);
    rig.learn("mac-volume://DDDD/Three/01.flac", "/elsewhere/02.flac");
    rig.publish(view(IntakeStatus::New));
    rig.wait(50);
    rig.shutdown();
    rig.publish(view(IntakeStatus::Proposed));
    rig.reseed("refresh");
    rig.learn("mac-volume://EEEE/Three/01.flac", "/Volumes/late/Three/01.flac");
    rig.wait(1500);
    note("at quit: " + rig.value(0, "/income/One/01.flac"));
    return finish();
}

} // namespace scenario
