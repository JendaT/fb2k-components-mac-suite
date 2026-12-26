//
//  IntakeActionsMockTests.mm
//  foo_jl_intake_mac
//
//  The actions (src/Integration/IntakeActions.mm) with real processes, real
//  queues and the mock CLI: approve, the picker's assign with its propose,
//  reject with a reason, and an automatic scan whose six albums are proposed
//  in two chunks. What each step asks and says is IntakeActionsTests'.
//
// TEST_DEPS: src/Integration/IntakeActions.mm ../../core/intake/fb2k/IntakeActionFlow.cpp src/Core/IntakeProcess.mm src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdk
// TEST_FRAMEWORKS: AppKit
//

#include "ActionsHost.h"
#include "MockCliSupport.h"

#include "../src/Core/IntakePathChecks.h"
#include "intake/IntakeStatusModel.h"

using namespace jl::intake;

actions::World &world() {
    static auto *only = new actions::World;
    return *only;
}

namespace intake JL_HIDDEN {
const CliHost &cliHostOnMac() {
    static const auto *host = [] {
        auto *h = new CliHost;
        h->files = cliFilesOnDisk();
        return h;
    }();
    return *host;
}
} // namespace intake

namespace {

std::string g_state;  // the mock's folder

template <typename Done>
bool pumpUntil(Done done, double seconds = 120) {
    const auto start = mock::Clock::now();
    while (!done()) {
        if (mock::secondsSince(start) > seconds) return false;
        [NSRunLoop.mainRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        world().executor->runAll();
    }
    return true;
}

// The view of what the mock's status lists now, for every refresh asked for.
void load() {
    std::string out;
    CHECK_EQ(mock::runCapture({mock::mockPath(), "status", "--json"}, mock::mockEnv(g_state), out), 0, "status");
    StatusParseResult parsed = parseStatusRows(parseEnvelope(out, 0).data);
    world().view = IntakeView::make(IntakeSnapshot::build(std::move(parsed.records), MemberTable()), nullptr);
    LoaderStatus ready;
    ready.state = LoaderState::Ready;
    for (const auto &finished : std::exchange(world().refreshes, {})) {
        if (finished) finished(ready);
    }
}

bool said(const std::string &line) {
    return std::any_of(world().seen.begin(), world().seen.end(), [&](const std::string &s) { return s.find(line) != std::string::npos; });
}
// The arguments, with one blank between them.
bool called(const std::string &words) {
    std::string calls = mock::callsLog(g_state);
    std::replace(calls.begin(), calls.end(), '\t', ' ');
    return ("\n" + calls).find("\n" + words + "\n") != std::string::npos;
}

// The item that begins with `title`, for the album in the folder that ends with `folder`.
void click(host::Actions &subject, const std::string &folder, const std::string &title) {
    metadb_handle_list rows;
    for (const IntakeRecord &r : world().view->snapshot().records()) {
        if (!r.rootPath.ends_with(folder)) continue;
        metadb_handle_ptr h;
        h.handle = std::make_shared<metadb_handle>(metadb_handle{r.rootPath + "/01 - Test Track One.wav"});
        rows.add_item(h);
    }
    CHECK_EQ(rows.get_count(), size_t(1), folder.c_str());
    pfc::list_t<jl_context_action> items;
    jl::intake::buildContextActions(rows, items);
    for (size_t i = 0; i < items.get_count(); i++) {
        if (!std::string(items[i].title.c_str()).starts_with(title)) continue;
        CHECK(items[i].enabled, title.c_str());
        jl::intake::executeContextAction(items[i].action_id, rows);
        return;
    }
    CHECK_EQ(std::string("no such item"), title, "the menu");
}

bool ended() { return pumpUntil([] { return !jl::intake::actionMenu().runs().lane().busy() && !world().refreshes.empty(); }); }

} // namespace

TEST(mockCli) {
    @autoreleasepool {
        actions::listen(world());
        setLogLevel(LogLevel::Info);  // the queue's own lines are Debug
        host::prepare();
        g_state = mock::setupState("cli-0.5");
        CHECK(!g_state.empty(), "the mock's folder");
        world().config.cliPath = mock::mockPath();
        world().config.cliVersion = world().info.cli.cli = "0.5.0";
        world().config.baseEnvironment = mock::mockEnv(g_state);
        world().outputDirectory = mock::newDir("cache");
        host::Actions subject;
        subject.startRunScan();
        CHECK(pumpUntil([&] { return subject.laneFree(); }), "the run scan ends");
        load();

        g_context = "approve";
        click(subject, "05 Proposed", "Approve");
        CHECK(ended(), "it ends");
        CHECK(called("approve itk_000a0005 --json"), "the call");
        CHECK(said("Info [intake] approve: done for 1 root"), "the line");
        load();

        g_context = "assign to another";
        click(subject, "03 Resolved", "Assign to other");
        CHECK(pumpUntil([&] { return subject.sheet() != nullptr; }), "the picker opens");
        subject.sheet()->type("ambient");
        subject.sheet()->key(actions::Sheet::Key::Return);
        CHECK(ended(), "it ends");
        CHECK(called("collections --json"), "the list");
        CHECK(called("assign itk_000a0003 --collection Test & Ambient --by user --json"), "the name goes as it is");
        CHECK(called("propose itk_000a0003 --json"), "a propose follows");
        CHECK(said("Info [intake] propose: done for 1 root"), "the line");
        load();

        g_context = "reject";
        click(subject, "06 Proposed Review", "Reject");
        CHECK(subject.sheet() != nullptr, "the question");
        subject.sheet()->choose(3);
        subject.sheet()->type("a \"bad\" rip");
        subject.sheet()->press(true);
        CHECK(ended(), "it ends");
        CHECK(called("reject itk_000a0006 --reason a \"bad\" rip --json"), "the reason goes as it is");
        CHECK(said("Info [intake] reject: done for 1 root"), "the line");
        load();

        g_context = "auto-scan";
        mock::writeFile(g_state + "/scan.next", "scan-deferred-six\n");
        mock::writeFile(g_state + "/propose.next", "proposed-30-33\nproposed-34-35\n");
        AutoScanJob job;
        job.token = 1;
        job.income.name = "uat";
        job.income.path = job.income.fsPath = job.income.fsKey = g_state + "/root/income/uat";
        std::vector<std::string> left;
        bool told = false;
        const AutoScanStart how = subject.startAutoScan(job, [&](AutoScanExit exit, const std::vector<std::string> &deferred) {
            told = exit == AutoScanExit::Finished;
            left = deferred;
        });
        CHECK(how == AutoScanStart::Started, "it starts");
        CHECK(pumpUntil([&] {
            if (!world().refreshes.empty()) load();
            return told;
        }), "the scan and both chunks end");
        CHECK(called("scan uat --json"), "the scan");
        CHECK(called("propose itk_000a0030 itk_000a0031 itk_000a0032 itk_000a0033 --json"), "the first chunk");
        CHECK(called("propose itk_000a0034 itk_000a0035 --json"), "the second");
        CHECK(said("Info [intake] propose: done for 6 roots in 2 chunks"), "the line");
        CHECK_EQ(left.size(), size_t(2), "the archives left");

        g_context = "after";
        CHECK(!said("ERROR"), "no error line");
        subject.shutdown();
        CHECK(pumpUntil([] { return ::intake::actionsRunner().runningCount() == 0; }), "nothing runs");
        jl::intake::setLogBackend(nullptr);
    }
    mock::killLeftovers();
    mock::removeTempRoot();
}
