// The actions of core as a subject of tests/ActionScenario.h, with questions that are only models.
#pragma once
#include <fstream>
#include <sstream>

#include "intake/IntakeAfterExecute.h"
#include "intake/IntakeAskingActions.h"
#include "intake/IntakeDeleteActions.h"
#include "intake/IntakeExecuteActions.h"
#include "intake/IntakeLaneRuns.h"
#include "intake/IntakeRejectReason.h"
#include "intake/tests/PlacementScenario.h"

namespace actions {

inline std::string head(const std::string &title, const std::string &message, const std::string &button, bool enabled) {
    return "    " + title + "\n    " + message + "\n    buttons: [" + button + (enabled ? "]" : " -]") + " [Cancel]";
}

struct RejectSheet final : Sheet {
    RejectSheet(std::shared_ptr<RejectForm> f, Answered a) : form(std::move(f)), answered(std::move(a)) {}
    std::shared_ptr<RejectForm> form;
    Answered answered;

    std::string shown() override {
        std::string out = head(form->title(), form->message(), kRejectButton, true) + "\n    " + kRejectPopupName + ":";
        const auto &all = rejectReasonChoices();
        for (size_t i = 0; i < all.size(); i++) out += (i == form->choice() ? " *" : " ") + all[i] + ";";
        return out + "\n    " + kRejectFieldName + " (" + kRejectPlaceholder + "): \"" + form->text() + "\"" + (form->freeText() ? "" : " -");
    }
    void type(const std::string &text) override { form->type(text); }
    std::string focus() override { return form->freeText() ? "the field" : "the pop-up"; }
    void choose(size_t reason) override { form->choose(reason); }
    void key(Key) override {}
    void click(size_t, bool) override {}
    void press(bool confirm) override { answer(confirm); }
    void answer(bool confirm) override { answered(confirm); }
};

struct PickerSheet final : Sheet {
    PickerSheet(std::shared_ptr<CollectionPicker> p, Answered a) : picker(std::move(p)), answered(std::move(a)) {}
    std::shared_ptr<CollectionPicker> picker;
    Answered answered;

    std::string shown() override {
        std::string out = head(picker->title(), picker->message(), kPickerAssign, picker->canAssign()) + "\n    " + kPickerSearch + " (" +
                          kPickerSearch + "): \"" + picker->text() + "\"\n    " + kPickerList + ":";
        for (size_t i = 0; i < picker->rows().size(); i++) {
            const PickerRow &row = picker->rows()[i];
            out += std::string("\n    ") + (static_cast<std::int64_t>(i) == picker->highlighted() ? "> " : "  ") + (row.header ? "# " : "") + row.text;
        }
        return out;
    }
    void type(const std::string &text) override { picker->type(text); }
    std::string focus() override { return "the field"; }
    void choose(size_t) override {}
    void key(Key key) override {
        if (key == Key::Down || key == Key::Up) picker->move(key == Key::Down ? 1 : -1);
        else press(key == Key::Return);
    }
    void click(size_t row, bool twice) override {
        if (twice) {
            if (picker->doubleClick(static_cast<std::int64_t>(row))) press(true);
        } else if (picker->isName(static_cast<std::int64_t>(row))) {
            picker->click(static_cast<std::int64_t>(row));
        }
    }
    void press(bool confirm) override {
        if (!confirm || picker->canAssign()) answer(confirm);
    }
    void answer(bool confirm) override { answered(confirm); }
};

inline std::string asked(const std::string &title, const std::string &message, const Texts &buttons) {
    std::string out = "    " + title + "\n    " + message + "\n    buttons:";
    for (const std::string &button : buttons) out += " [" + button + "]";
    return out;
}

// Of a question that isn't Reject… nor the picker.
struct AlertSheet : Sheet {
    std::string shown() override { return asked(); }
    void type(const std::string &) override {}
    std::string focus() override { return {}; }
    void choose(size_t) override {}
    void key(Key) override {}
    void click(size_t, bool) override {}
    void press(bool confirm) override { answer(confirm); }
    void answer(bool confirm) override { pressButton(confirm ? 0 : 1); }
};

struct ExecuteSheet final : AlertSheet {
    ExecuteSheet(std::shared_ptr<ExecuteForm> f, Answered a) : form(std::move(f)), answered(std::move(a)) {}
    std::shared_ptr<ExecuteForm> form;
    Answered answered;

    static std::string box(bool on, const char *title, bool enabled) {
        return std::string("\n    ") + (on ? "[x] " : "[ ] ") + title + (enabled ? "" : " -");
    }
    std::string asked() override {
        const FollowUpCheckboxes boxes = form->boxes();
        return actions::asked(form->title(), form->message(), {kExecuteButton, "Cancel"}) +
               box(boxes.swapOn, kExecuteSwapBox, true) + box(boxes.deleteOn, kExecuteDeleteBox, boxes.deleteEnabled);
    }
    void tick(size_t which) override {
        if (which == 0) form->tickSwap(!form->boxes().swapOn);
        else form->tickDelete(!form->boxes().deleteOn);
    }
    std::string button(size_t index) override { return index == 0 ? kExecuteButton : "Cancel"; }
    void pressButton(size_t index) override { answered(index == 0); }
};

struct DeleteSheet final : AlertSheet {
    DeleteSheet(std::shared_ptr<DeleteForm> f, std::function<void(DeleteAnswer)> a) : form(std::move(f)), answered(std::move(a)) {
        form->onChange([this] { changes++; });
    }
    std::shared_ptr<DeleteForm> form;
    std::function<void(DeleteAnswer)> answered;
    int changes = 0;

    Texts buttons() const {
        Texts all = {kDeleteButton, "Cancel"};
        if (form->offersSwap()) all.push_back(kSwapThenDeleteButton);
        return all;
    }
    std::string asked() override { return actions::asked(form->title(), form->message(), buttons()); }
    std::string button(size_t index) override { return buttons().at(index); }
    void pressButton(size_t index) override {
        form->onChange(nullptr);
        answered(index == 0 ? DeleteAnswer::Delete : index == 2 ? DeleteAnswer::SwapThenDelete : DeleteAnswer::Cancel);
    }
};

struct Utc final : jl::LocalCalendar {
    jl::CivilTime local(jl::WallTime t) const override { return jl::utcCivil(t); }
    jl::WallTime startOfDay(jl::Date) const override { return {}; }
    std::string displayDate(jl::WallTime) const override { return {}; }
};

inline LaneRunsHost hostOf(World &world, RootErrorStore &errors) {
    LaneRunsHost host;
    host.executor = world.executor;
    host.lane = world.executor->makeLane("intake mutation", jl::Priority::UserInitiated);
    host.processes = world.processes;
    host.cli.files = filesOf({world.config.cliPath});
    host.cli.style = world.style;
    host.outputDirectory = world.outputDirectory;
    host.hub = &world.hub;
    host.errors = &errors;
    host.info = [&world] { return world.info; };
    host.config = [&world](CliConfig &config) { return world.mutationConfig(config); };
    host.view = [&world] { return world.view; };
    host.refresh = [&world](std::function<void(const LoaderStatus &)> finished) { world.refresh(std::move(finished)); };
    host.scanWanted = [&world](std::uint64_t) { return world.scanWanted; };
    host.muteGc = [&world](const std::vector<std::string> &rootPaths) { return world.mute(rootPaths); };
    host.unmuteGc = [&world](std::uint64_t mute) { world.unmute(mute); };
    host.stuckTagWrite = [&world] { return world.stuckTagWrite; };
    host.liveRunIds = [] { return std::vector<std::string>(); };
    host.followUps = [] { return false; };
    host.asking = nullptr;  // Menu, and ended
    return host;
}

// The component's menu, as far as these sessions click it.
struct Menu final : Subject {
    World &world;
    RootErrorStore store{RootErrorStore::Clock::now};
    LaneRuns runs;
    AskingActions asking;
    ExecuteActions execute;
    IncomeSwap swap;
    AfterExecute after;
    DeleteActions remove;
    std::vector<std::shared_ptr<Sheet>> sheets;  // open, the latest last
    ActionTable table;
    bool scanned = false;
    int ended = 0;  // calls LaneRunsHost::ended told of

    explicit Menu(World &w) : world(w), runs(laneHost()), asking(runs, askingHost()), execute(runs, executeHost()), swap(runs, world.playlistsHost()), after(runs, swap), remove(runs, swap, deleteHost()) {}

    LaneRunsHost laneHost() {
        LaneRunsHost host = hostOf(world, store);
        host.asking = [this] { return asking.asking() || execute.asking() || remove.asking(); };
        host.followUps = [this] { return after.pending(); };
        host.liveRunIds = [this] { return execute.liveRunIds(); };
        host.ended = [this](std::uint64_t token) {
            ended++;
            after.callEnded(token);
        };
        return host;
    }
    AskingHost askingHost() {
        const LaneRunsHost lane = hostOf(world, store);
        AskingHost host;
        host.executor = lane.executor;
        host.lane = lane.lane;
        host.processes = lane.processes;
        host.cli = lane.cli;
        host.confirmReject = [this] { return world.info.confirmReject; };
        host.config = lane.config;
        host.recentCollections = [this] { return world.setting("recent_collections"); };
        host.setRecentCollections = [this](const std::string &names) { world.stored["recent_collections"] = names; };
        host.askReject = [this](std::shared_ptr<RejectForm> form, Answered answered) {
            sheets.push_back(std::make_shared<RejectSheet>(form, closing(std::move(answered))));
        };
        host.collectionQuestion = [this] {
            return [this](std::shared_ptr<CollectionPicker> picker, Answered answered) {
                sheets.push_back(std::make_shared<PickerSheet>(picker, closing(std::move(answered))));
            };
        };
        return host;
    }
    ExecuteHost executeHost() {
        ExecuteHost host;
        host.clock = {world.executor, &world.executor->clock()};
        host.calendar = std::make_shared<Utc>();
        host.runFiles = &world.runFiles;
        host.live = [this](std::int64_t pid, const ProcessStartTime &) { return world.isLive(pid); };
        host.writer = [this](const std::string &path, std::int64_t &pid, ProcessStartTime &start) { return world.writerOf(path, pid, start); };
        host.watchExit = [this](std::int64_t pid, const ProcessStartTime &, std::shared_ptr<jl::Lane> lane, jl::Task onExit) {
            return world.watch(pid, std::move(lane), std::move(onExit));
        };
        host.swapAfter = [this] { return world.stored.contains("execute_swap_after") ? std::stoll(world.setting("execute_swap_after")) : kExecuteSwapAfterDefault; };
        host.setSwapAfter = [this](std::int64_t on) { world.stored["execute_swap_after"] = std::to_string(on); };
        host.question = [this] {
            return [this](std::shared_ptr<ExecuteForm> form, Answered answered) {
                sheets.push_back(std::make_shared<ExecuteSheet>(form, closing(std::move(answered))));
            };
        };
        host.afterRun = [this](const std::string &stem, const Texts &ids, const RunFollowUps &choice, bool earlier) { return after.after(stem, ids, choice, earlier); };
        host.adoptTagWrite = [this](const LeftoverRun &run) { world.parts += "tags adopt " + run.stem + ";"; };
        host.finishTagWrite = [this](const LeftoverRun &run, const EnvelopeResult &) { world.parts += "tags finish " + run.stem + ";"; };
        return host;
    }
    DeleteHost deleteHost() {
        DeleteHost host;
        host.readSidecars = [this](std::vector<IntakeRecord> records, std::function<void(std::vector<PlacedFilesReply>)> done) {
            world.readSidecars(records, std::move(done));
        };
        host.question = [this] {
            return [this](std::shared_ptr<DeleteForm> form, std::function<void(DeleteAnswer)> answered) {
                sheets.push_back(std::make_shared<DeleteSheet>(form, closing(std::move(answered))));
            };
        };
        return host;
    }
    // A button closes the latest sheet, then its answer goes out.
    template <class Answer> std::function<void(Answer)> closing(std::function<void(Answer)> answered) {
        return [this, answered](Answer answer) {
            const auto kept = sheets.back();
            sheets.pop_back();
            answered(answer);
        };
    }

    void startRunScan() override {
        if (std::exchange(scanned, true)) return;
        for (const char *part : {"tags", "setup"}) world.parts += std::string(part) + (part[0] == 't' ? " begin in " : " begins in ") + world.outputDirectory + ";";
        execute.scanLeftovers();
    }
    ActionTable menu(const std::vector<int> &roots) override {
        table = {};
        if (runs.stopped()) return table;
        std::vector<const IntakeRecord *> rows;
        for (int n : roots) {
            const IntakeRecord *r = world.view->snapshot().recordForId(world.records.at(n).id);
            if (!world.view->rendersNothing()) rows.push_back(r);
        }
        table = buildActionTable(selectionRoots(rows), runs.context(world.view.get()), menuActions());
        logDebug("menu: " + std::to_string(table.entries.size()) + " item(s) for " + rootCountText(roots.size()) + " in " +
                 std::to_string(roots.size()) + " row(s)");
        return table;
    }
    ActionTable menuOf(const Texts &) override { return {}; }
    std::string chosen(const ActionEntry &entry) {
        if (entry.action == IntakeAction::Refresh) {
            logInfo("refresh requested");
            if (const size_t n = store.clearTimeouts(); n > 0) {
                logInfo("refresh: cleared " + std::to_string(n) + (n == 1 ? " timeout tooltip" : " timeout tooltips"));
            }
            world.say("reload, the version too");
            world.refreshes.push_back(nullptr);
            return "refresh requested";
        }
        if (!entry.enabled) return "not run: the item is disabled";
        if (entry.action == IntakeAction::Reject) return asking.reject(entry);
        if (entry.action == IntakeAction::AssignOther) return asking.assignToOther(entry);
        if (entry.action == IntakeAction::Execute) return execute.place(entry);
        if (entry.action == IntakeAction::Resume) return execute.resume(entry);
        if (entry.action == IntakeAction::DeleteLocal) return remove.remove(entry);
        return runs.run(entry, std::string());
    }
    void click(size_t item) override {
        if (runs.stopped() || item >= table.entries.size()) return;
        const ActionEntry entry = table.entries[item];
        logDebug("menu: " + entry.title + ": " + chosen(entry));
    }
    RootErrorStore &errors() override { return store; }
    bool laneBusy() override { return runs.lane().busy(); }
    bool laneFree() override { return runs.laneFree(); }
    std::string whyNotStartable() override { return runs.whyNotStartable(); }
    std::string whyNoBootstrap() override { return runs.whyNoBootstrap(); }
    void afterRunScan(std::function<void()> fn) override { runs.afterRunScan(std::move(fn)); }
    AutoScanStart startAutoScan(const AutoScanJob &job, AutoScanDone done) override { return runs.startAutoScan(job, std::move(done)); }
    std::uint64_t acquireTagWriteLane() override { return runs.acquireTagWriteLane(); }
    std::uint64_t acquireSetupLane(LaneHolder holder, std::string &why) override { return runs.acquireSetupLane(holder, why); }
    void releaseLane(std::uint64_t token) override { runs.releaseLane(token); }
    void setSetupHold(bool on) override { runs.setSetupHold(on); }
    void tooltip(int root, const std::string &text) override { runs.setRootTooltip(id(root), text, IntakeStatus::Unknown, false); }
    std::shared_ptr<Sheet> sheet() override { return sheets.empty() ? nullptr : sheets.back(); }
    void shutdown() override {
        runs.stop();
        world.parts += "tags end;setup ends;";
        world.hub.clear();
        table = {};
        asking.stop();
        world.parts += "swap ends;";
        remove.stop();
        runs.dropChain();
        after.stop();
        execute.stop();
    }
};

// The sessions, each against its record.
inline void asRecorded(const std::vector<const char *> &names) {
    for (const char *name : names) {
        g_context = name;
        World world;
        listen(world);
        Menu menu(world);
        PlacementScript script(world, menu);
        script.run(name);
        script.runCase(name);
        setLogBackend(nullptr);
        std::ostringstream was;
        was << std::ifstream(std::string(JL_FIXTURES) + "/actions/" + fileName(name), std::ios::binary).rdbuf();
        compare(record(world), was.str());
    }
}

} // namespace actions
