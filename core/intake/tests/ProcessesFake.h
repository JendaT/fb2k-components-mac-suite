// A ProcessService whose processes the test starts, reports and ends.
#pragma once
#include "common/tests/Fakes.h"
#include "intake/IntakeProcessTypes.h"

struct ProcessesFake final : jl::intake::ProcessService {
    struct Call {
        jl::intake::ProcessSpec spec;
        std::shared_ptr<jl::Lane> callbacks;
        jl::intake::ProcessSpawnHandler onSpawn;
        jl::intake::ProcessBudgetHandler onBudget;
        jl::intake::ProcessCompletion onComplete;
        bool ended = false;
    };

    explicit ProcessesFake(std::shared_ptr<jl::ManualExecutor> executor) : executor_(std::move(executor)) {}

    std::vector<Call> calls;
    int cancels = 0, closes = 0;

    // The first argument after the executable: the CLI's command.
    std::string word(size_t i) const { return calls.at(i).spec.arguments.at(1); }
    bool passes(size_t i, const std::string &argument) const {
        const std::vector<std::string> &all = calls.at(i).spec.arguments;
        return std::find(all.begin(), all.end(), argument) != all.end();
    }

    void spawn(size_t i, std::int64_t pid = 4321, bool startTimeKnown = true) {
        jl::intake::ProcessSpawnInfo info;
        info.pid = pid;
        info.startTimeKnown = startTimeKnown;
        info.startTime = {1700000000, 5};
        if (calls.at(i).onSpawn) deliver(i, [handler = calls[i].onSpawn, info] { handler(info); });
    }
    void budget(size_t i) {
        if (calls.at(i).onBudget) deliver(i, [handler = calls[i].onBudget] { handler(4321); });
    }
    void end(size_t i, jl::intake::ProcessResult result) {
        assert(!calls.at(i).ended);
        calls[i].ended = true;
        auto shared = std::make_shared<jl::intake::ProcessResult>(std::move(result));
        deliver(i, [handler = calls[i].onComplete, shared] { handler(std::move(*shared)); });
    }
    void answer(size_t i, int code, const std::string &text) {
        jl::intake::ProcessResult result;
        result.end = jl::intake::ProcessEnd::Exited;
        result.exitCode = code;
        result.stdoutData = text;
        result.stdoutEOF = true;
        result.pid = 4321;
        end(i, std::move(result));
    }

    // Killed at its budget; `abandoned`: it didn't die of that.
    void timeOut(size_t i, bool abandoned = false) {
        jl::intake::ProcessResult result;
        result.end = abandoned ? jl::intake::ProcessEnd::Abandoned : jl::intake::ProcessEnd::Signaled;
        result.termSignal = 15;
        result.budgetExceeded = result.killedForTimeout = true;
        end(i, std::move(result));
        abandoned_ += abandoned ? 1 : 0;
    }
    void abandonedEnds() { abandoned_--; }

    uint64_t start(jl::intake::ProcessSpec spec, std::shared_ptr<jl::Lane> callbacks,
                   jl::intake::ProcessSpawnHandler onSpawn, jl::intake::ProcessBudgetHandler onBudget,
                   jl::intake::ProcessCompletion onComplete) override {
        calls.push_back({std::move(spec), std::move(callbacks), std::move(onSpawn), std::move(onBudget),
                         std::move(onComplete)});
        return calls.size();
    }
    size_t cancelReadLane() override { return static_cast<size_t>(++cancels); }
    size_t closeReadLane() override { return static_cast<size_t>(++closes); }
    size_t runningCount() const override {
        return abandoned_ + static_cast<size_t>(std::count_if(calls.begin(), calls.end(), [](const Call &c) { return !c.ended; }));
    }

private:
    void deliver(size_t i, jl::Task task) {
        if (calls[i].callbacks) calls[i].callbacks->post(std::move(task));
        else executor_->postMain(std::move(task));
    }
    std::shared_ptr<jl::ManualExecutor> executor_;
    size_t abandoned_ = 0;
};
