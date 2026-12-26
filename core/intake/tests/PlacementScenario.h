// Sessions of the actions that place albums, swap their rows and delete their local copies: Execute placement…, Resume,
// Delete local copy…, Swap, what follows a run, the runs an earlier session left, and the menu's own rows.
#pragma once
#include "intake/tests/ActionScenario.h"

namespace actions {

class PlacementScript : public Script {
public:
    using Script::Script;
    struct Case {
        const char *name;
        void (PlacementScript::*run)();
    };
    static const std::vector<Case> &cases();
    void runCase(const std::string &name) {
        for (const Case &c : cases()) {
            if (c.name != name) continue;
            (this->*c.run)();
            parts();
        }
    }

    // --- each session ---

    void executes();
    void executeFails();
    void executeIsChecked();
    void runsEnd();
    void afterRuns();
    void leftovers();
    void leftoversEnd();
    void leftoversWithoutPaths();
    void noFolder();
    void folderCantBeRead();
    void deletes();
    void deletesOfCli05();
    void deleteIsChecked();
    void deleteCountsRows();
    void gcLists();
    void swaps();
    void otherItems();
    void quits();
    void quitDryRun();
    void quitExecuteSheet();
    void quitRun();
    void quitRunScan();
    void quitAdoptedRun();
    void quitFollowUpGc();
    void quitDeleteReads();
    void quitDeleteSheet();
    void quitDeleteSwaps();
    void swapLeavesRows();
    void quitBeforeReload();

protected:
    void parts() { w_.say("the others: " + std::exchange(w_.parts, {})); }
    void files() {
        std::string line = "run files:";
        for (const auto &[path, text] : w_.runFiles.files) line += " " + path;
        w_.say(line);
    }
    void watching() {
        std::string line = "watched:";
        for (const auto &[pid, exit] : w_.exits) line += " " + std::to_string(pid);
        w_.say(line);
    }

    void approved(int n) {
        w_.proposed(n, "[Dub]", {});
        w_.records[n].status = IntakeStatus::Approved;
    }
    void placed(int n, bool verified = true) {
        IntakeRecord &r = w_.album(n, IntakeStatus::Placed);
        r.hasPlaced = true;
        r.placedVerified = verified;
        r.placedTargetPath = "/Library/" + std::to_string(n);
    }
    // `count` entries of one track of the album.
    void inPlaylist(int album, size_t count, size_t playlist = 0, const std::string &file = "a.flac") {
        for (size_t i = 0; i < count; i++) w_.entries.push_back({album, playlist, file});
    }

    void showAlert() { w_.say(s_.sheet() ? "sheet:\n" + s_.sheet()->asked() : "no sheet"); }
    void tick(size_t box) {
        if (const auto sheet = s_.sheet()) sheet->tick(box);
        else w_.say("NO SHEET");
    }
    void pressButton(size_t index) {
        const auto sheet = s_.sheet();
        if (!sheet) return w_.say("NO SHEET");
        w_.say("the button " + sheet->button(index));
        sheet->pressButton(index);
        settle();
    }
    // Where the item that begins with `title` is in the menu, which stays the one clicked.
    size_t item(const std::vector<int> &roots, const std::string &title) {
        const ActionTable table = s_.menu(roots);
        for (size_t i = 0; i < table.entries.size(); i++) {
            if (table.entries[i].title.starts_with(title)) return i;
        }
        throw std::logic_error("no item " + title);
    }
    void clickAgain(size_t index) {
        s_.click(index);
        settle();
    }
    void spawned(bool startTimeKnown = true) {
        w_.processes->spawn(running(), 4321, startTimeKnown);
        settle();
    }
    // The newest call answers, not the oldest.
    void lastEnds(int code, const std::string &data, const std::string &errors = "") {
        w_.say("the last call: exit " + std::to_string(code));
        size_t i = w_.processes->calls.size() - 1;
        while (w_.processes->calls[i].ended) i--;
        w_.processes->answer(i, code, "{\"ok\":" + std::string(code == 0 ? "true" : "false") + ",\"data\":" + data + ",\"errors\":[" + errors + "]}");
        settle();
    }
    void swapEnds() {
        w_.say("the swap ends");
        std::exchange(w_.swapEnds, nullptr)();
        settle();
    }
    void sidecarsCome() {
        w_.say("the sidecars come");
        for (const auto &one : std::exchange(w_.lateSidecars, {})) one();
        settle();
    }
    void exited(std::int64_t pid) {
        w_.say("the process " + std::to_string(pid) + " ends");
        w_.live.erase(pid);
        w_.exits.at(pid)();
        settle();
    }
    static std::string dryRun(const std::vector<int> &roots) {
        Texts all;
        for (int n : roots) all.push_back("{\"id\":\"" + id(n) + "\",\"target_path\":\"/Library/[Dub]/" + std::to_string(n) + "\",\"files\":2}");
        return "[" + joined(all) + "]";
    }
    // What gc would delete.
    static std::string listed(const std::vector<int> &roots) {
        Texts all;
        for (int n : roots) {
            const std::string at = "{\"path\":\"/Income/" + std::to_string(n);
            all.push_back("{\"id\":\"" + id(n) + "\",\"paths\":[" + at + "/a.flac\",\"kind\":\"audio\"}," + at + "/low.mp3\",\"kind\":\"shadow\"}," + at +
                          "/cover.jpg\",\"kind\":\"artifact\"}]}");
        }
        return "[" + joined(all) + "]";
    }
    // Execute, from the click to the run.
    void starts(const std::vector<int> &roots, bool deleteToo) {
        for (int n : roots) approved(n);
        w_.publish();
        click(roots, "Execute");
        ends(0, dryRun(roots));
        if (deleteToo) tick(1);
        pressButton(0);
        spawned();
    }
    // A run file of an earlier session, with its output.
    void left(const std::string &stem, const std::vector<int> &roots, std::int64_t pid, const std::string &output,
              CliCommand command = CliCommand::Execute, bool followUps = true, bool paths = true) {
        RunFile file;
        file.command = command;
        file.provisional = pid == 0;
        file.pid = pid;
        file.start.seconds = pid == 0 ? 0 : 5;
        file.ids = idsOf(roots);
        for (int n : roots) {
            if (paths) file.rootPaths.push_back("/Income/" + std::to_string(n));
        }
        file.output = runOutputName(stem);
        if (followUps) file.followUps.recorded = file.followUps.swap = file.followUps.deleteLocal = true;
        std::string error;
        writeRunFile(w_.runFiles, w_.outputDirectory, stem, file, error, w_.style);
        if (!output.empty()) w_.runFiles.put(file.output, output);
    }
    static std::string reply(const std::vector<int> &roots) { return "{\"ok\":true,\"data\":" + rows(roots) + ",\"errors\":[]}"; }
};

inline const std::vector<PlacementScript::Case> &PlacementScript::cases() {
    static const std::vector<Case> all = {
        {"execute, swap and delete", &PlacementScript::executes},
        {"no execute", &PlacementScript::executeFails},
        {"execute is checked", &PlacementScript::executeIsChecked},
        {"how runs end", &PlacementScript::runsEnd},
        {"swap and delete after runs", &PlacementScript::afterRuns},
        {"runs of an earlier session", &PlacementScript::leftovers},
        {"runs of an earlier session end", &PlacementScript::leftoversEnd},
        {"runs of an earlier session without paths", &PlacementScript::leftoversWithoutPaths},
        {"no folder for run files", &PlacementScript::noFolder},
        {"a folder that can't be read", &PlacementScript::folderCantBeRead},
        {"delete local copy", &PlacementScript::deletes},
        {"delete local copy of CLI 0.5.0", &PlacementScript::deletesOfCli05},
        {"delete is checked", &PlacementScript::deleteIsChecked},
        {"delete counts the rows", &PlacementScript::deleteCountsRows},
        {"gc's own list", &PlacementScript::gcLists},
        {"swap", &PlacementScript::swaps},
        {"the other items", &PlacementScript::otherItems},
        {"quit with everything under way", &PlacementScript::quits},
        {"quit during a dry run", &PlacementScript::quitDryRun},
        {"quit with Execute open", &PlacementScript::quitExecuteSheet},
        {"quit during a run", &PlacementScript::quitRun},
        {"quit during the run scan", &PlacementScript::quitRunScan},
        {"quit as an adopted run ends", &PlacementScript::quitAdoptedRun},
        {"quit during the gc after a run", &PlacementScript::quitFollowUpGc},
        {"quit while Delete reads", &PlacementScript::quitDeleteReads},
        {"quit with Delete open", &PlacementScript::quitDeleteSheet},
        {"a swap before a delete leaves rows", &PlacementScript::swapLeavesRows},
        {"quit before the reload after a run", &PlacementScript::quitBeforeReload},
        {"quit while Delete swaps", &PlacementScript::quitDeleteSwaps},
    };
    return all;
}

// --- Execute and Resume ---

inline void PlacementScript::executes() {
    for (int n : {1, 2}) approved(n);
    for (int n : range(11, 19)) w_.album(n, IntakeStatus::Resolved);
    w_.stored["execute_swap_after"] = "0";
    begin();
    step("the question");
    click({1}, "Execute");
    click({1}, "Execute");
    ends(0, dryRun({1}));
    showAlert();
    click({2}, "Execute");
    tick(0);
    tick(1);
    showAlert();
    pressButton(0);
    files();
    spawned();
    showMenu({1, 2});
    step("the run ends while many albums wait to be proposed");
    ends(0, rows({1}));
    click(range(11, 16), "Propose");
    for (const char *file : {"a.flac", "b.flac", "c.flac"}) inPlaylist(1, 1, 0, file);
    placed(1);
    loaded();
    wait(2000);
    swapEnds();
    files();
    ends(0, rows({1}));
    wait(2000);
    loaded();
    ends(0, rows({11, 12, 13, 14}));
    loaded();
    ends(0, rows({15, 16}));
    loaded();
    step("the delete finds the lane taken");
    approved(1);
    w_.publish();
    click({1}, "Execute");
    ends(0, dryRun({1}));
    tick(1);
    pressButton(0);
    spawned();
    ends(0, rows({1}));
    placed(1);
    inPlaylist(1, 1);
    loaded();
    std::string why;
    const std::uint64_t lane = s_.acquireSetupLane(LaneHolder::Mutating, why);
    swapEnds();
    s_.releaseLane(lane);
    loaded();
    step("the reload after it fails");
    approved(1);
    w_.publish();
    click({1}, "Execute");
    ends(0, dryRun({1}));
    pressButton(0);
    spawned();
    ends(0, rows({1}));
    loaded(LoaderState::Stale, "no answer");
    step("resume");
    w_.album(3, IntakeStatus::Placing);
    w_.publish();
    click({3}, "Resume");
    spawned();
    ends(1, "[]", error("E_IO", 3));
    loaded();
}

inline void PlacementScript::executeFails() {
    for (int n : {1, 2}) approved(n);
    begin();
    step("cancelled");
    click({1}, "Execute");
    ends(0, dryRun({1}));
    pressButton(1);
    step("a late dry run");
    click({1, 2}, "Execute");
    budget();
    showAlert();
    ends(0, dryRun({1}));
    w_.album(1, IntakeStatus::Resolved);
    w_.album(2, IntakeStatus::Resolved);
    w_.publish();
    pressButton(0);
    step("none can be placed");
    for (int n : {1, 2}) approved(n);
    w_.publish();
    click({1, 2}, "Execute");
    ends(2, "null", error("E_TARGET_EXISTS", 1) + "," + error("E_TARGET_EXISTS", 2));
    loaded();
    step("refused");
    w_.records[1].id = "itk_bad";
    w_.publish();
    click({1}, "Execute");
    approved(1);
    w_.publish();
    step("no run file");
    click({1}, "Execute");
    ends(0, dryRun({1}));
    w_.runFiles.writeError = "disk full";
    pressButton(0);
}

inline void PlacementScript::executeIsChecked() {
    for (int n : range(1, 16)) approved(n);
    begin();
    step("not even a dry run");
    size_t execute = item({1}, "Execute");
    std::uint64_t lane = s_.acquireTagWriteLane();
    clickAgain(execute);
    s_.releaseLane(lane);
    w_.info.cliConfigured = false;
    clickAgain(execute);
    w_.info.running = false;
    clickAgain(execute);
    w_.info.running = w_.info.cliConfigured = true;
    const size_t resume = item({1}, "Resume");
    clickAgain(resume);

    step("the dry run can't start");
    click({1}, "Execute");
    cannotStart();
    loaded();
    w_.config.baseEnvironment.reset();
    click({1}, "Execute");
    loaded();
    w_.config.baseEnvironment = Texts{};

    step("it says nothing of them");
    click({1}, "Execute");
    ends(0, "[]");
    click({1}, "Execute");
    w_.processes->answer(running(), 0, "Segmentation fault");
    settle();
    loaded();

    step("it refuses one of them");
    click({1, 2}, "Execute");
    ends(1, dryRun({1}), error("E_TARGET_EXISTS", 2));
    showAlert();
    loaded();
    pressButton(0);
    spawned();
    ends(0, rows({1}));
    loaded();

    step("albums change while it is open");
    for (int n : range(1, 5)) approved(n);
    w_.publish();
    click(range(1, 5), "Execute");
    ends(0, dryRun(range(1, 5)));
    w_.records[1].status = IntakeStatus::Resolved;
    w_.records[2].proposal.targetPath = "/Library/Elsewhere/2";
    w_.records[3].proposal.targetPath.clear();
    w_.records[3].proposal.targetPathState = TargetPathState::Null;
    w_.records.erase(4);
    w_.publish();
    pressButton(0);
    spawned();
    ends(0, rows({5}));
    loaded();

    step("the lane, then the CLI, then the view go while it is open");
    for (int n : range(1, 5)) approved(n);
    w_.publish();
    click({1}, "Execute");
    ends(0, dryRun({1}));
    lane = s_.acquireTagWriteLane();
    pressButton(0);
    s_.releaseLane(lane);
    click({1}, "Execute");
    ends(0, dryRun({1}));
    w_.info.cliConfigured = false;
    pressButton(0);
    w_.info.cliConfigured = true;
    click({1}, "Execute");
    ends(0, dryRun({1}));
    w_.view = nullptr;
    pressButton(0);
    w_.publish();
    spawned();
    ends(0, rows({1}));
    loaded();

    step("what is ticked");
    w_.say("setting: " + w_.setting("execute_swap_after"));
    click({1}, "Execute");
    ends(0, dryRun({1}));
    tick(1);
    tick(0);
    showAlert();
    tick(0);
    showAlert();
    tick(1);
    tick(0);
    pressButton(1);
    w_.say("setting: " + w_.setting("execute_swap_after"));
    click({1}, "Execute");
    ends(0, dryRun({1}));
    tick(1);
    tick(0);
    pressButton(0);
    w_.say("setting: " + w_.setting("execute_swap_after"));
    w_.seen.push_back(w_.runFiles.files.begin()->second);
    spawned();
    ends(0, rows({1}));
    loaded();
    click({1}, "Execute");
    ends(0, dryRun({1}));
    showAlert();
    pressButton(1);

    step("no answer, ever");
    click({1}, "Execute");
    budget();
    pressButton(1);
    wait(15 * 60 * 1000);
    ends(0, dryRun({1}));

    step("many albums");
    click(range(1, 14), "Execute");
    ends(1, dryRun(range(1, 12)), error("E_LOCKED", 13) + "," + error("E_LOCKED", 14));
    showAlert();
    pressButton(1);
}

inline void PlacementScript::runsEnd() {
    w_.stored["execute_swap_after"] = "0";
    for (int n : range(1, 4)) approved(n);
    begin();
    const auto run = [this](const std::vector<int> &roots) {
        for (int n : roots) approved(n);
        w_.publish();
        click(roots, "Execute");
        ends(0, dryRun(roots));
        pressButton(0);
    };
    step("it is over before its pid is known");
    run({1});
    spawned(false);
    files();
    ends(0, rows({1}));
    loaded();
    step("its pid can't be written");
    run({1});
    w_.runFiles.writeError = "disk full";
    spawned();
    w_.runFiles.writeError.clear();
    ends(0, rows({1}));
    files();
    loaded();
    step("it can't be started");
    run({1});
    cannotStart();
    files();
    loaded();
    click({1}, "Execute");
    ends(0, dryRun({1}));
    w_.config.baseEnvironment.reset();
    pressButton(0);
    w_.config.baseEnvironment = Texts{};
    files();
    loaded();
    w_.album(5, IntakeStatus::Placing).id = "itk_bad";
    w_.publish();
    click({5}, "Resume");
    files();
    w_.records.erase(5);
    step("as the albums are placed");
    run({1, 2, 3});
    spawned();
    w_.records[1].status = IntakeStatus::Placing;
    w_.publish();
    w_.hub.viewPublished(w_.view);
    settle();
    ends(1, rows({1, 2}), error("E_IO", 3));
    loaded();
    step("every album fails");
    run({1, 2});
    spawned();
    ends(2, "null", error("E_IO", 1) + R"(,{"code":"E_IO","msg":"exists","path":"/Library/[Dub]/2"})");
    loaded();
    run({1});
    spawned();
    w_.processes->answer(running(), 0, "Segmentation fault");
    settle();
    loaded();
    step("resume gives up");
    for (int n : {1, 2}) become({n}, IntakeStatus::Placing);
    w_.publish();
    click({1, 2}, "Resume");
    showMenu({1, 3});
    spawned();
    ends(0, "[{\"id\":\"" + id(1) + "\",\"resumed\":\"reverted_to_approved\"},{\"id\":\"" + id(2) + "\",\"resumed\":\"completed\"}]");
    loaded();
    become({1}, IntakeStatus::Approved);
    loaded();
    become({1}, IntakeStatus::Proposed);
    loaded();
    step("the lane goes to it once");
    become({1}, IntakeStatus::Placing);
    w_.publish();
    const size_t resume = item({1}, "Resume");
    clickAgain(resume);
    clickAgain(resume);
    ends(0, rows({1}));
}

// --- what follows a run ---

inline void PlacementScript::afterRuns() {
    w_.playlists = 3;
    for (int n : range(1, 9)) approved(n);
    begin();
    step("only one of them is placed and verified");
    starts({1, 2, 3}, true);
    ends(1, rows({1, 2}), error("E_IO", 3));
    placed(1);
    placed(2, false);
    inPlaylist(1, 2, 0);
    inPlaylist(1, 1, 2);
    inPlaylist(2, 1, 1);
    loaded();
    scan(job("web"));
    swapEnds();
    swapEnds();
    ends(0, rows({1}));
    loaded();
    w_.entries.clear();

    step("none is");
    starts({1}, true);
    ends(0, rows({1}));
    loaded();

    step("rows are left");
    starts({1, 2}, true);
    ends(0, rows({1, 2}));
    placed(1);
    placed(2);
    inPlaylist(1, 1, 0);
    inPlaylist(2, 1, 1);
    w_.locked = {1};
    loaded();
    swapEnds();
    swapEnds();
    ends(0, rows({1}));
    loaded();
    w_.locked.clear();
    w_.entries.clear();

    step("rows can't be checked");
    starts({1}, true);
    ends(0, rows({1}));
    placed(1);
    w_.uncheckedEntries = 2;
    loaded();
    loaded();
    w_.uncheckedEntries = 0;

    step("a playlist is not swapped");
    starts({1}, true);
    ends(0, rows({1}));
    placed(1);
    inPlaylist(1, 1, 0);
    inPlaylist(1, 1, 1);
    w_.swapRefusal = "another swap is still running";
    loaded();
    swapEnds();
    loaded();
    w_.entries.clear();

    step("the swap alone");
    starts({1}, false);
    ends(0, rows({1}));
    placed(1);
    inPlaylist(1, 1, 1);
    loaded();
    swapEnds();
    w_.entries.clear();

    step("no rows");
    starts({1}, true);
    ends(0, rows({1}));
    placed(1);
    loaded();
    ends(1, "[]", R"({"code":"E_VERIFY","msg":"differs","path":"/Library/1"})");
    loaded();

    step("gc can't be started");
    starts({1}, true);
    ends(0, rows({1}));
    placed(1);
    loaded();
    cannotStart();
    loaded();
    starts({1}, true);
    ends(0, rows({1}));
    placed(1);
    w_.info.cliConfigured = false;
    loaded();
    w_.info.cliConfigured = true;
    loaded();

    step("intake turns inert");
    starts({1}, true);
    ends(0, rows({1}));
    placed(1);
    w_.inertReason = "too old";
    loaded();
    w_.inertReason.clear();
    w_.publish();
    starts({1}, true);
    ends(0, rows({1}));
    placed(1);
    inPlaylist(1, 1);
    loaded();
    w_.inertReason = "too old";
    w_.publish();
    swapEnds();
    loaded();
    w_.inertReason.clear();
    w_.publish();
    w_.entries.clear();

    step("the album changes during the swap");
    starts({1, 2}, true);
    ends(0, rows({1, 2}));
    placed(1);
    placed(2);
    inPlaylist(1, 1);
    loaded();
    w_.records.erase(2);
    become({1}, IntakeStatus::GcDone);
    w_.publish();
    swapEnds();
    loaded();
}

// --- the runs of an earlier session ---

inline void PlacementScript::leftovers() {
    for (int n : {1, 2}) approved(n);
    left("execute-20260101-000000-1", {1}, 99, reply({1}));
    left("execute-20260101-000000-2", {2}, 98, reply({2}));
    begin();
    files();
    showMenu({1});
    placed(2);
    inPlaylist(2, 1);
    loaded();
    ownQuit();
    files();
    swapEnds();
}

inline void PlacementScript::leftoversEnd() {
    for (int n : range(1, 7)) approved(n);
    w_.live = {90, 91, 92, 93};
    left("execute-20260101-000000-1", {1, 2}, 90, reply({1, 2}));
    left("execute-20260101-000000-2", {3}, 91, "", CliCommand::Resume, false);
    // Begun, but its pid was never written: its output says who it is, that it has ended, or that it never began.
    left("execute-20260101-000000-3", {4}, 0, reply({4}));
    w_.writers["/cache/execute-20260101-000000-3.json"] = 92;
    left("execute-20260101-000000-4", {5}, 0, reply({5}));
    left("execute-20260101-000000-5", {6}, 0, "");
    left("execute-20260101-000000-6", {9}, 80, "{\"ok\":false,\"data\":[],\"errors\":[" + error("E_IO", 9) + "]}", CliCommand::Execute, false);
    w_.runFiles.put("execute-20260101-000000-7.run", "{}");
    w_.runFiles.put("execute-20260101-000000-8.json", "x");
    w_.runFiles.put("intake-1-2.json", "another's");
    for (const std::int64_t pid : {93, 94}) {
        RunFile tags;
        tags.command = CliCommand::TagApply;
        tags.pid = pid;
        tags.start.seconds = 5;
        tags.ids = {id(7)};
        tags.output = "tagwrite-" + std::to_string(pid) + ".json";
        std::string why;
        writeRunFile(w_.runFiles, "/cache", "tagwrite-" + std::to_string(pid), tags, why, w_.style);
        w_.runFiles.put(tags.output, reply({7}));
    }
    s_.afterRunScan([this] { w_.say("told: the scan is done"); });
    begin();
    files();
    watching();
    scan(job("web"));
    showMenu({1, 3});
    step("the reload after the one that had ended");
    placed(5);
    inPlaylist(5, 1);
    loaded();
    swapEnds();
    loaded();
    step("the others end");
    exited(91);
    exited(90);
    watching();
    files();
    placed(1);
    placed(2);
    inPlaylist(1, 1);
    loaded();
    exited(92);
    placed(4);
    loaded();
    swapEnds();
    ends(0, rows({1, 2}));
    ends(0, rows({4}));
    loaded();
    files();
}

// An error that names only a folder still finds its album.
inline void PlacementScript::leftoversWithoutPaths() {
    for (int n : range(1, 4)) approved(n);
    w_.live = {90};
    const auto failed = [](int placed, int other) { return "{\"ok\":false,\"data\":" + rows({placed}) + ",\"errors\":[" + error("E_IO", other) + "]}"; };
    left("execute-20260101-000000-1", {1, 2}, 80, failed(1, 2), CliCommand::Execute, false, false);
    left("execute-20260101-000000-2", {3, 4}, 90, failed(3, 4), CliCommand::Execute, false, false);
    begin();
    loaded();
    exited(90);
    loaded();
}

inline void PlacementScript::noFolder() {
    w_.outputDirectory.clear();
    w_.album(1, IntakeStatus::Placing);
    begin();
    showMenu({1});
}

inline void PlacementScript::folderCantBeRead() {
    w_.runFiles.listError = "not permitted";
    w_.album(1, IntakeStatus::Placing);
    begin();
    showMenu({1});
}

// --- Delete local copy… ---

inline void PlacementScript::deletes() {
    for (int n : {1, 2}) placed(n);
    begin();
    step("cancelled");
    click({1, 2}, "Delete");
    showAlert();
    click({1}, "Delete");
    pressButton(1);
    step("deleted");
    click({1}, "Delete");
    pressButton(0);
    ends(0, rows({1}));
    loaded();
    step("swap, then delete");
    for (const char *file : {"a.flac", "b.flac"}) inPlaylist(1, 1, 0, file);
    click({1}, "Delete");
    showAlert();
    pressButton(2);
    swapEnds();
    ends(0, rows({1}));
    loaded();
    step("the lane is taken meanwhile");
    click({1}, "Delete");
    const std::uint64_t lane = s_.acquireTagWriteLane();
    pressButton(0);
    s_.releaseLane(lane);
    settle();
}

inline void PlacementScript::deletesOfCli05() {
    w_.info.cli.cli = "0.5.0";
    for (int n : {1, 2}) placed(n);
    begin();
    step("gc's list comes first");
    click({1}, "Delete");
    ends(0, rows({1}));
    showAlert();
    pressButton(1);
    step("it comes late");
    click({1}, "Delete");
    scan(job("web"));
    budget();
    wait(10000);
    showAlert();
    pressButton(0);
    ends(0, rows({1}));
    ends(0, rows({1}));
    loaded();
    step("it can't be started");
    w_.config.baseEnvironment.reset();
    click({1}, "Delete");
    pressButton(1);
    w_.config.baseEnvironment = Texts{};
    w_.records[2].id = "itk_bad";
    w_.publish();
    click({2}, "Delete");
    pressButton(1);
    step("quit while it runs");
    click({1}, "Delete");
    ownQuit();
    ends(0, rows({1}));
}

inline void PlacementScript::deleteIsChecked() {
    for (int n : range(1, 3)) placed(n);
    placed(4, false);
    begin();
    step("not even asked");
    const size_t remove = item({1}, "Delete");
    std::uint64_t lane = s_.acquireTagWriteLane();
    clickAgain(remove);
    s_.releaseLane(lane);
    w_.info.cliConfigured = false;
    clickAgain(remove);
    w_.info.cliConfigured = true;
    w_.inertReason = "too old";
    w_.publish();
    clickAgain(remove);
    w_.inertReason.clear();
    w_.publish();
    click({4}, "Delete");
    click({1, 4}, "Delete");
    pressButton(1);

    step("albums change while it is open");
    click({1, 2, 3}, "Delete");
    w_.records.erase(1);
    become({2}, IntakeStatus::GcDone);
    w_.publish();
    pressButton(0);
    ends(0, rows({3}));
    loaded();
    for (int n : {1, 2}) placed(n);
    w_.publish();
    click({1, 2}, "Delete");
    placed(1, false);
    become({2}, IntakeStatus::Approved);
    w_.publish();
    pressButton(0);
    for (int n : {1, 2}) placed(n);
    w_.publish();

    step("intake changes while it is open");
    click({1}, "Delete");
    w_.inertReason = "too old";
    w_.publish();
    pressButton(0);
    w_.inertReason.clear();
    w_.publish();
    click({1}, "Delete");
    w_.info.cliConfigured = false;
    pressButton(0);
    w_.info.cliConfigured = true;
    click({1}, "Delete");
    w_.view = nullptr;
    pressButton(0);
    w_.publish();

    step("lists that can't be read");
    w_.unreadable[1] = "cannot open";
    click({1, 2}, "Delete");
    showAlert();
    pressButton(1);
    click({1}, "Delete");
    showAlert();
    pressButton(1);
    w_.unreadable.clear();

    step("the share does not answer");
    w_.shareIsSlow = true;
    click({1, 2}, "Delete");
    click({2}, "Delete");
    scan(job("web"));
    ends(0, written({}));
    wait(9999);
    wait(1);
    showAlert();
    w_.unreadable[2] = "cannot open";
    click({2}, "Delete");
    w_.unreadable.clear();
    sidecarsCome();
    showAlert();
    pressButton(1);
    wait(10000);
    w_.shareIsSlow = false;

    step("gc fails");
    click({1, 2}, "Delete");
    pressButton(0);
    budget();
    ends(1, rows({1}), R"({"code":"E_NO_JOURNAL","msg":"no journal","path":"/Income/2"})");
    loaded();

    step("many files");
    w_.sidecars[1] = {};
    for (int n : range(1, 14)) w_.sidecars[1].push_back({std::to_string(n) + ".flac", n == 2});
    click({1}, "Delete");
    showAlert();
    pressButton(1);
}

inline void PlacementScript::deleteCountsRows() {
    w_.playlists = 3;
    for (int n : range(1, 2)) placed(n);
    begin();
    step("rows in three playlists");
    inPlaylist(1, 2, 0);
    inPlaylist(1, 1, 1);
    inPlaylist(2, 1, 2, "b.flac");
    click({1, 2}, "Delete");
    showAlert();
    pressButton(2);
    swapEnds();
    swapEnds();
    swapEnds();
    ends(0, rows({1, 2}));
    loaded();

    step("a swap leaves some");
    inPlaylist(1, 2, 0);
    inPlaylist(1, 1, 1);
    w_.locked = {1};
    click({1}, "Delete");
    pressButton(2);
    swapEnds();
    w_.uncheckedEntries = 1;
    swapEnds();
    w_.locked.clear();

    step("one can't be checked");
    click({1}, "Delete");
    showAlert();
    pressButton(2);
    swapEnds();
    w_.uncheckedEntries = 0;
    w_.entries.clear();

    step("a swap doesn't start");
    inPlaylist(1, 1, 0);
    inPlaylist(1, 1, 1);
    click({1}, "Delete");
    w_.swapRefusal = "another swap is still running";
    pressButton(2);
    click({1}, "Delete");
    pressButton(1);

    step("the rows go before the swap");
    click({1}, "Delete");
    w_.entries.clear();
    pressButton(2);
    ends(0, rows({1}));
    loaded();

    step("the album changes during the swap");
    inPlaylist(1, 1, 0);
    click({1}, "Delete");
    pressButton(2);
    become({1}, IntakeStatus::GcDone);
    w_.publish();
    swapEnds();
    placed(1);
    w_.publish();
    inPlaylist(1, 1, 0);
    click({1}, "Delete");
    pressButton(2);
    const std::uint64_t lane = s_.acquireTagWriteLane();
    swapEnds();
    s_.releaseLane(lane);
    inPlaylist(1, 1, 0);
    click({1}, "Delete");
    pressButton(2);
    w_.view = nullptr;
    swapEnds();
    w_.publish();
    inPlaylist(1, 1, 0);
    click({1}, "Delete");
    w_.view = nullptr;
    pressButton(2);
    w_.publish();

    step("rows without a library copy");
    w_.entries.clear();
    w_.sidecars[1] = {{"a.flac"}, {"low.mp3", true}};
    inPlaylist(1, 1, 0);
    inPlaylist(1, 2, 0, "low.mp3");
    inPlaylist(1, 1, 1, "new.flac");
    click({1}, "Delete");
    showAlert();
    pressButton(1);
    w_.records[1].placedTargetPath.clear();
    w_.publish();
    w_.entries.clear();
    inPlaylist(1, 1, 0);
    click({1}, "Delete");
    showAlert();
    pressButton(0);
    ends(0, rows({1}));
    loaded();

    step("a list that can't be read says nothing of them");
    w_.unreadable[1] = "cannot open";
    click({1}, "Delete");
    showAlert();
    pressButton(1);
}

inline void PlacementScript::swapLeavesRows() {
    w_.info.cli.cli = "0.5.0";
    placed(1);
    begin();
    for (bool late : {false, true}) {
        step(late ? "and gc's list comes meanwhile" : "none unchecked");
        w_.entries.clear();
        inPlaylist(1, 2, 0);
        w_.locked = {0};
        click({1}, "Delete");
        if (late) {
            budget();
            wait(10000);
        } else {
            ends(0, listed({1}));
        }
        showAlert();
        pressButton(2);
        if (late) ends(0, listed({1}));
        swapEnds();
    }
}

inline void PlacementScript::gcLists() {
    w_.info.cli.cli = "0.5.0";
    for (int n : range(1, 3)) placed(n);
    begin();
    step("before the sidecars");
    w_.shareIsSlow = true;
    click({1}, "Delete");
    ends(0, listed({1}));
    showAlert();
    sidecarsCome();
    showAlert();
    pressButton(1);

    step("after them");
    w_.shareIsSlow = false;
    click({1, 2}, "Delete");
    showAlert();
    ends(1, listed({1}), R"({"code":"E_VERIFY","msg":"differs","path":"/Library/2"})");
    showAlert();
    pressButton(1);
    wait(10000);

    step("while the sheet is open");
    click({1, 2}, "Delete");
    budget();
    wait(10000);
    showAlert();
    ends(0, listed({1, 2}));
    showAlert();
    pressButton(0);
    ends(0, rows({1, 2}));
    loaded();

    step("no 10 s report");
    click({1}, "Delete");
    wait(10000);
    showAlert();
    pressButton(1);
    ends(0, listed({1}));

    step("for one album while another's runs");
    click({1, 2}, "Delete");
    budget();
    wait(10000);
    pressButton(1);
    click({3}, "Delete");
    showAlert();
    pressButton(1);
    click({2}, "Delete");
    showAlert();
    ends(1, listed({2}), error("E_NO_JOURNAL", 1));
    showAlert();
    pressButton(1);
    click({3}, "Delete");
    ends(0, listed({3}));
    showAlert();
    pressButton(1);

    step("neither comes");
    w_.shareIsSlow = true;
    click({1}, "Delete");
    wait(10000);
    showAlert();
    sidecarsCome();
    ends(0, listed({1}));
    w_.shareIsSlow = false;

    step("it fails");
    click({1}, "Delete");
    ends(2, "null", R"({"code":"E_NO_RULES","msg":"no rules"})");
    showAlert();
    pressButton(1);
    click({1}, "Delete");
    cannotStart();
    pressButton(1);

    step("no question");
    w_.info.confirmGc = false;
    click({1}, "Delete");
    ends(0, rows({1}));
    loaded();
}

// --- Swap to library paths, and the rest of the menu ---

inline void PlacementScript::swaps() {
    for (int n : {1, 2}) placed(n);
    approved(3);
    w_.playlists = 2;
    begin();
    inPlaylist(1, 1);
    inPlaylist(2, 1);
    showMenu({1, 2, 3});
    click({1, 2}, "Swap");
    swapEnds();
    step("while a run has the lane");
    starts({3}, false);
    click({1}, "Swap");
    swapEnds();
    ends(0, rows({3}));
    loaded();
    step("it doesn't start");
    w_.swapRefusal = "another swap is still running";
    click({1}, "Swap");
    const size_t swap = item({1}, "Swap");
    w_.records.erase(1);
    w_.publish();
    clickAgain(swap);
    w_.view = nullptr;
    clickAgain(swap);
}

inline void PlacementScript::otherItems() {
    w_.info.cli.cli = "0.6.0";
    w_.info.cli.commands.push_back("tags");
    w_.info.cli.commands.push_back("tag-apply");
    w_.info.incomeFolders = {"/Income"};
    w_.libraryKnown = true;
    for (int n : {1, 2}) placed(n);
    w_.album(3, IntakeStatus::Resolved);
    begin();
    const auto menu = [this](const Texts &paths) {
        std::string line = "menu of " + joined(paths, ", ") + ":";
        const ActionTable table = s_.menuOf(paths);
        for (const ActionEntry &e : table.entries) line += "\n    [" + e.title + (e.enabled ? "]" : " -]");
        w_.say(line);
        return table;
    };
    const auto clickOf = [&](const Texts &paths, const std::string &title) {
        const ActionTable table = menu(paths);
        for (size_t i = 0; i < table.entries.size(); i++) {
            if (table.entries[i].title.starts_with(title)) return clickAgain(i);
        }
        w_.say("NO ITEM " + title);
    };
    step("rows of the library");
    menu({"/Library/1/a.flac"});
    menu({"/Library/1/a.flac", "/Income/1/a.flac", "/Library/2/b.flac"});
    clickOf({"/Library/2/a.flac"}, "Delete");
    ends(0, listed({2}));
    pressButton(1);
    step("tags");
    clickOf({"/Income/3/a.flac"}, "Review");
    clickOf({"/Library/1/a.flac"}, "Edit");
    step("a folder that is no album of intake's");
    clickOf({"/Library/Other/CD 1/a.flac", "/Library/Other/CD 2/b.flac"}, "Find");
    menu({"/Library/Other/a.flac", "/Library/Another/b.flac"});
    menu({"/Income/New/a.flac"});
    menu({"/Library/Other/a.flac", "/Library/1/a.flac"});
    menu({"/Library/Other/a.flac", "/Income/3/a.flac"});
    menu({"/Library/Other/a.flac", ""});
    menu({});
    step("a slow volume");
    menu({"mac-volume://slow/1", "mac-volume://slow/2", "mac-volume://slow/3", "mac-volume://slow/4", "mac-volume://slow/5", "/Income/3/a.flac"});
    w_.proposed(3, "[Dub]", {"[Dub]", "[Ambient]"});
    w_.publish();
    menu({"/Income/3/a.flac"});
    menu({"mac-volume://slow/1", "mac-volume://slow/2", "mac-volume://slow/3", "mac-volume://slow/4", "/Income/3/a.flac"});
    step("no longer the latest menu");
    s_.click(1000);
    settle();
    step("intake is inert, or empty");
    w_.inertReason = "too old";
    w_.publish();
    menu({"/Library/Other/a.flac"});
    menu({"/Income/3/a.flac"});
    w_.inertReason.clear();
    w_.records.clear();
    w_.publish();
    menu({"/Library/Other/a.flac"});
    w_.view = nullptr;
    menu({"/Library/Other/a.flac"});
}

// --- on_quit ---

inline void PlacementScript::quits() {
    for (int n : {1, 2}) approved(n);
    placed(3);
    for (int n : range(11, 19)) w_.album(n, IntakeStatus::Resolved);
    begin();
    click({1}, "Execute");
    ends(0, dryRun({1}));
    tick(0);
    tick(0);
    tick(1);
    pressButton(0);
    spawned();
    ends(0, rows({1}));
    click(range(11, 19), "Propose");
    click({2}, "Reject");
    ownQuit();
    parts();
    press(true);
    loaded();
    wait(5000);
}

inline void PlacementScript::quitDryRun() {
    approved(1);
    begin();
    click({1}, "Execute");
    ownQuit();
    budget();
    ends(0, dryRun({1}));
    showAlert();
    wait(15 * 60 * 1000);
}

inline void PlacementScript::quitExecuteSheet() {
    approved(1);
    begin();
    click({1}, "Execute");
    ends(0, dryRun({1}));
    ownQuit();
    pressButton(0);
    w_.say("setting: " + w_.setting("execute_swap_after"));
}

inline void PlacementScript::quitRun() {
    approved(1);
    w_.live = {90};
    begin();
    click({1}, "Execute");
    ends(0, dryRun({1}));
    pressButton(0);
    ownQuit();
    spawned();
    files();
    w_.seen.push_back(w_.runFiles.files.begin()->second);
    ends(0, rows({1}));
    files();
}

inline void PlacementScript::quitRunScan() {
    approved(1);
    left("execute-20260101-000000-1", {1}, 99, reply({1}));
    w_.publish();
    s_.startRunScan();
    ownQuit();
    files();
    watching();
}

// The end is reported already, too late to be cancelled: the run is the next session's.
inline void PlacementScript::quitAdoptedRun() {
    approved(1);
    w_.live = {90};
    left("execute-20260101-000000-1", {1}, 90, reply({1}));
    begin();
    w_.say("the process 90 ends");
    w_.live.erase(90);
    w_.exits.at(90)();
    ownQuit();
    watching();
    files();
}

inline void PlacementScript::quitFollowUpGc() {
    w_.playlists = 2;
    begin();
    starts({1}, true);
    ends(0, rows({1}));
    placed(1);
    loaded();
    ownQuit();
    ends(0, rows({1}));
}

inline void PlacementScript::quitBeforeReload() {
    begin();
    starts({1}, true);
    ends(0, rows({1}));
    ownQuit();
    loaded(LoaderState::Stale, "no answer");
}

inline void PlacementScript::quitDeleteReads() {
    placed(1);
    begin();
    w_.shareIsSlow = true;
    click({1}, "Delete");
    ownQuit();
    wait(10000);
    showAlert();
}

inline void PlacementScript::quitDeleteSheet() {
    w_.info.cli.cli = "0.5.0";
    placed(1);
    begin();
    click({1}, "Delete");
    budget();
    wait(10000);
    ownQuit();
    ends(0, listed({1}));
    showAlert();
    pressButton(0);
}

inline void PlacementScript::quitDeleteSwaps() {
    placed(1);
    inPlaylist(1, 1);
    begin();
    click({1}, "Delete");
    pressButton(2);
    ownQuit();
    swapEnds();
}

} // namespace actions
