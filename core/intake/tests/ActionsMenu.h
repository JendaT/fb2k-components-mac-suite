// The actions of core as a subject of tests/ActionScenario.h, with questions that are only models.
#pragma once
#include <fstream>
#include <sstream>

#include "intake/IntakeAskingActions.h"
#include "intake/IntakeLaneRuns.h"
#include "intake/IntakeRejectReason.h"
#include "intake/tests/ActionScenario.h"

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
    std::vector<std::shared_ptr<Sheet>> sheets;  // open, the latest last
    ActionTable table;
    bool scanned = false;
    int ended = 0;  // calls LaneRunsHost::ended told of

    explicit Menu(World &w) : world(w), runs(laneHost()), asking(runs, askingHost()) {}

    LaneRunsHost laneHost() {
        LaneRunsHost host = hostOf(world, store);
        host.asking = [this] { return asking.asking(); };
        host.ended = [this](std::uint64_t) { ended++; };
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
    // A button closes the latest sheet, then its answer goes out.
    Answered closing(Answered answered) {
        return [this, answered](bool confirmed) {
            const auto kept = sheets.back();
            sheets.pop_back();
            answered(confirmed);
        };
    }

    void startRunScan() override {
        if (!std::exchange(scanned, true)) world.executor->postMain([this] { runs.runScanDone(); });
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
        const std::string first = entry.action == IntakeAction::DeleteLocal ? "no confirmation (confirm_gc 0); gc: " : "";
        return first + runs.run(entry, std::string());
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
        world.hub.clear();
        table = {};
        asking.stop();
        runs.dropChain();
    }
};

// The sessions, each against its record.
inline void asRecorded(const std::vector<const char *> &names) {
    for (const char *name : names) {
        g_context = name;
        World world;
        listen(world);
        Menu menu(world);
        Script(world, menu).run(name);
        setLogBackend(nullptr);
        std::ostringstream was;
        was << std::ifstream(std::string(JL_FIXTURES) + "/actions/" + fileName(name), std::ios::binary).rdbuf();
        compare(record(world), was.str());
    }
}

} // namespace actions
