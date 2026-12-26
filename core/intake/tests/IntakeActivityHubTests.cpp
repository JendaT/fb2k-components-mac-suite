//
//  IntakeActivityHubTests.cpp
//  foo_jl_intake
//
//  The session's status bar: the story of Scenarios.h, and a result that runs
//  out while the computer sleeps.
//

#include "common/tests/Fakes.h"
#include "intake/IntakeActivityHub.h"
#include "intake/tests/Scenarios.h"

using namespace scenario;
using std::chrono::seconds;

namespace {

struct Rig final : HubRig {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<const IntakeView> view;
    ActivityHub hub{{executor, std::shared_ptr<jl::Clock>(executor, &executor->clock()), [this] { return view; }}};

    Rig() {
        const jl::MonoTime start = executor->clock().continuous();
        g_second = [this, start] {
            return std::chrono::floor<seconds>(executor->clock().continuous() - start).count();
        };
    }
    void wait(int s) override { executor->advance(seconds(s)); }
    const ActivityModel &model() override { return hub.model(); }
    int64_t nowMs() override { return hub.nowMs(); }
    void onChange(std::function<void()> handler) override { hub.setChangeHandler(std::move(handler)); }
    void begin(const std::string &key, ActivityKind kind, size_t count, const std::string &label) override {
        hub.begin(key, kind, count, label);
    }
    void beginRun(const std::string &stem, CliCommand command, const std::vector<std::string> &ids) override {
        hub.beginRun(stem, command, ids, "Fixture");
    }
    void deadline(const std::string &key, int64_t afterMs, const ActivityResult &result) override {
        hub.deadline(key, afterMs, result);
    }
    void rename(const std::string &key, ActivityKind kind, size_t count, const std::string &label) override {
        hub.rename(key, kind, count, label);
    }
    void progress(const std::string &key, uint32_t done, uint32_t total, const std::string &label) override {
        hub.progress(key, done, total, label);
    }
    void end(const std::string &key, const ActivityResult &result) override { hub.end(key, result); }
    void clear() override { hub.clear(); }
    void published(std::shared_ptr<const IntakeView> next) override {
        view = std::move(next);
        hub.viewPublished(view);
        executor->runMain();
    }
    std::string labelFor(const std::string &id, const std::string &rootPath) override { return hub.labelFor(id, rootPath); }
};

} // anonymous namespace

TEST(aSession) {
    g_context = "session";
    Rig rig;
    const Lines got = statusBar(rig);
    const Lines expected = {
        "0 Assigning 2 albums… 0/0",
        "0 Proposing 2 albums… 0/0",
        "0 Proposing 1/2: Fixture Two 1/2",
        "0 Assigned and proposed 2 albums 0/0",
        "9 still there",
        "10 nothing",
        "11 One",
        "11 One, Nine, itk_00000009",
        "11 Placing 2 albums… 0/2",
        "11 Placing 1/2 1/2",
        "13 Placed 2 albums 0/0",
        "14 Checking placement of One… 0/0",
        "16 Placement check failed: no answer 0/0",
        "23 Placement check failed: no answer 0/0",
        "26 nothing",
        "28 Swapping 3 playlist rows… 0/0",
        "28 Swapped 3 playlist rows 0/0",
        "28 nothing",
    };
    for (size_t i = 0; i < std::max(got.size(), expected.size()); i++) {
        CHECK_EQ(i < got.size() ? got[i] : "(end)", i < expected.size() ? expected[i] : "(end)", "the story");
    }
}

TEST(adoptedRun) {
    g_context = "adopted";
    Rig rig;
    rig.published(viewOf({{"itk_00000001", "/income/One", IntakeStatus::Placed}, {"itk_00000002", "/income/Two", IntakeStatus::Approved}}));
    rig.beginRun("r1", CliCommand::Execute, {"itk_00000001", "itk_00000002"});
    const auto line = rig.model().line(rig.nowMs());
    CHECK(line && line->done == 1 && line->total == 2, "half done before the next view");
}

TEST(sleep) {
    g_context = "sleep";
    Rig rig;
    int changes = 0;
    rig.begin("a", ActivityKind::Swap, 1, "One");
    rig.end("a", ActivityResult());
    rig.onChange([&changes] { changes++; });
    rig.executor->sleep(seconds(9));
    CHECK(changes == 0 && rig.model().line(rig.nowMs()), "still shown");
    rig.executor->sleep(seconds(2));
    CHECK(changes == 1 && !rig.model().line(rig.nowMs()), "gone on waking");
}
