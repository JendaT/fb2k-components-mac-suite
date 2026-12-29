// Sessions of the component's actions, and what is seen of them from outside, line by line: the questions asked, the
// CLI's calls, the tooltips and the status bar's line they leave, the refreshes they ask for, their log lines, and
// what the lane then allows.
#pragma once
#include <algorithm>
#include <deque>
#include <map>
#include <set>
#include <stdexcept>
#include <unordered_set>

#include "intake/IntakeActionTable.h"
#include "intake/IntakeActivityHub.h"
#include "intake/IntakeAutoScanDriver.h"
#include "intake/IntakeExitWatch.h"
#include "intake/IntakeIncomeSwap.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeMutationLane.h"
#include "intake/IntakeRootErrors.h"
#include "intake/IntakeService.h"
#include "intake/IntakeSetupModel.h"
#include "intake/IntakePath.h"
#include "intake/IntakeSwapWork.h"
#include "intake/IntakeView.h"
#include "intake/tests/CliFilesFake.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/RunFilesFake.h"
#include "intake/tests/Suite.h"

namespace actions {

using namespace jl::intake;
using Texts = std::vector<std::string>;

inline std::string joined(const Texts &all, const char *between = ",") {
    std::string out;
    for (const std::string &one : all) out += (&one == &all.front() ? "" : between) + one;
    return out;
}

inline std::string id(int n) {
    const std::string digits = std::to_string(n);
    return "itk_" + std::string(8 - digits.size(), '0') + digits;
}
inline Texts idsOf(const std::vector<int> &all) {
    Texts out;
    for (int n : all) out.push_back(id(n));
    return out;
}
inline std::vector<int> range(int from, int to) {
    std::vector<int> out;
    for (int n = from; n <= to; n++) out.push_back(n);
    return out;
}

// The system and the rest of the component. The paths have "/", unless `drive` begins them.
struct World {
    const jl::path::Style style;
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<ProcessesFake> processes = std::make_shared<ProcessesFake>(executor);
    Texts seen;
    ServiceActionInfo info;
    CliConfig config;
    std::string outputDirectory = "/cache";
    std::map<int, IntakeRecord> records;
    std::string inertReason;
    std::shared_ptr<const IntakeView> view;
    std::deque<std::function<void(const LoaderStatus &)>> refreshes;  // asked for, not back yet
    std::map<std::string, std::string> stored;                          // settings
    int stuckTagWrite = 0;
    std::uint64_t mutes = 0;
    bool scanWanted = true;
    std::string parts;  // the other flows, as they are begun and ended

    // The playlists' entries on income paths. A swap waits for the test, and leaves those of a locked playlist.
    struct Entry {
        int album;
        size_t playlist = 0;
        std::string file = "a.flac";
    };
    std::vector<Entry> entries;
    size_t uncheckedEntries = 0;
    size_t playlists = 1;
    std::set<size_t> locked;
    std::string swapRefusal;  // of the next swap
    std::function<void()> swapEnds;

    // The sidecars: what they list, unless it is a.flac and b.flac; why one can't be read; and a share that doesn't answer.
    std::map<int, std::vector<SidecarFile>> sidecars;
    std::map<int, std::string> unreadable;
    bool shareIsSlow = false;
    std::vector<std::function<void()>> lateSidecars;
    bool libraryKnown = false;  // the views know the library copies

    // The runs: their files, the processes that live, those that hold an output open, and the ends that are waited for.
    RunFilesFake runFiles;
    std::set<std::int64_t> live = {99};
    std::map<std::string, std::int64_t> writers;
    std::map<std::int64_t, std::function<void()>> exits;

    ActivityHub hub{{executor, std::shared_ptr<jl::Clock>(executor, &executor->clock()), [this] { return view; }, style}};

    explicit World(jl::path::Style s = jl::path::Style::Posix)
        : style(s), runFiles(s == jl::path::Style::Windows ? "C:\\cache\\" : "/cache/") {
        if (style == jl::path::Style::Windows) outputDirectory = "C:\\cache";
        info.running = info.cliConfigured = true;
        info.cli.cli = "0.4.0";
        info.cli.hasCommands = true;
        info.cli.commands = {"version", "status", "collections", "income", "scan", "propose", "assign", "approve", "reject", "execute", "resume", "gc"};
        config.cliPath = "/opt/intake";
        config.cliVersion = "0.4.0";
        config.baseEnvironment = Texts{"PATH=/bin"};
        hub.setChangeHandler([this] { bar(); });
    }

    void say(std::string line) {
        // The one time that is measured, not told by the executor.
        if (const size_t ms = line.find(" unchecked, "); ms != std::string::npos && line.ends_with(" ms")) line.resize(ms + 10);
        const auto ms = std::chrono::duration_cast<jl::Millis>(executor->clock().awake() - std::chrono::hours(1)).count();
        seen.push_back(line.empty() ? line : std::to_string(ms) + " " + line);
    }
    void bar() {
        const std::optional<ActivityLine> line = hub.model().line(hub.nowMs());
        if (!line) return say("bar: -");
        const char *icon = line->icon == ActivityIcon::Check ? " [check]" : line->icon == ActivityIcon::Cross ? " [cross]" : "";
        say("bar: " + line->text + icon + (line->total != 0 ? " " + std::to_string(line->done) + "/" + std::to_string(line->total) : ""));
    }

    // A record of an album, and what the CLI proposed for it.
    IntakeRecord &album(int n, IntakeStatus status) {
        IntakeRecord &r = records[n];
        r.id = id(n);
        r.rootPath = r.rootKey = "/Income/" + std::to_string(n);
        r.status = status;
        r.albumartist = "Artist " + std::to_string(n);
        r.album = "Album " + std::to_string(n);
        return r;
    }
    void proposed(int n, const std::string &collection, const Texts &ranked) {
        IntakeRecord &r = album(n, IntakeStatus::Proposed);
        r.hasProposal = true;
        r.proposal.targetCollection = collection;
        r.proposal.targetPathState = TargetPathState::Set;
        r.proposal.targetPath = "/Library/" + collection + "/" + std::to_string(n);
        r.proposal.ranked.clear();
        for (const std::string &name : ranked) {
            RankedCandidate c;
            c.collection = name;
            r.proposal.ranked.push_back(c);
        }
        r.proposal.rankedState = RankedState::Present;
    }
    void publish() {
        std::vector<IntakeRecord> all;
        for (const auto &[n, r] : records) {
            all.push_back(r);
            normalizePath(r.rootPath, all.back().rootKey, style);
        }
        std::shared_ptr<const LibraryIndex> library;
        if (libraryKnown) {
            std::vector<PlacedRootFiles> placed;
            for (const auto &[n, r] : records) {
                if (r.hasPlaced) placed.push_back(filesOfAlbum(n));
            }
            library = LibraryIndex::build(placed, *MountAliases::none(), style);
        }
        view = IntakeView::make(IntakeSnapshot::build(std::move(all), MemberTable(), IntakePalette(), style), nullptr, inertReason, library, style);
    }

    // --- the playlists and the sidecars ---

    std::string pathOf(const Entry &e) const { return records.at(e.album).rootPath + (style == jl::path::Style::Windows ? "\\" : "/") + e.file; }
    IncomeRowCensus census(const RootIds &ids, size_t first) const {
        IncomeRowCensus c;
        c.unchecked = uncheckedEntries;
        for (c.searched = 0; c.searched < playlists; c.searched++) {
            const size_t playlist = c.searched == 0 ? first : c.searched <= first ? c.searched - 1 : c.searched;
            size_t here = 0;
            for (const Entry &e : entries) {
                if (e.playlist != playlist || !records.contains(e.album) || !ids.contains(records.at(e.album).id)) continue;
                here++;
                auto row = std::ranges::find(c.rows, pathOf(e), &IncomeRowCensus::Row::native);
                if (row == c.rows.end()) row = c.rows.insert(row, {records.at(e.album).id, pathOf(e)});
                row->entries++;
            }
            if (here != 0) c.playlists.push_back({playlist, {}});
            if (playlist == first) c.inFirst = here;
            c.total += here;
        }
        return c;
    }
    // The tracks of `ids` in a playlist, each once.
    size_t tracksIn(size_t playlist, const RootIds &ids) const {
        std::set<std::string> paths;
        for (const Entry &e : entries) {
            if (e.playlist == playlist && records.contains(e.album) && ids.contains(records.at(e.album).id)) paths.insert(pathOf(e));
        }
        return paths.size();
    }
    bool startSwap(size_t playlist, size_t tracks, const RootIds &ids, std::function<void()> done, std::string &why) {
        why = std::exchange(swapRefusal, {});
        if (!why.empty()) return false;
        say("swap of " + std::to_string(tracks) + (playlist == 0 ? "" : " in playlist " + std::to_string(playlist)));
        swapEnds = [this, playlist, ids, done] {
            std::erase_if(entries, [&](const Entry &e) {
                return e.playlist == playlist && !locked.contains(playlist) && records.contains(e.album) && ids.contains(records.at(e.album).id);
            });
            done();
        };
        return true;
    }
    IncomeSwapHost playlistsHost() {
        IncomeSwapHost host;
        host.clock = {executor, &executor->clock()};
        host.activePlaylist = [] { return PlaylistRef{0, {}}; };
        host.census = [this](const RootIds &ids, const IntakeView &, const PlaylistRef &first) { return census(ids, first.index); };
        host.swap = [this](const PlaylistRef &playlist, const RootIds &ids, const std::shared_ptr<const IntakeView> &, std::function<void()> done,
                           std::string &why) {
            const size_t tracks = tracksIn(playlist.index, ids);
            if (tracks == 0) return SwapStart::NoRows;
            return startSwap(playlist.index, tracks, ids, std::move(done), why) ? SwapStart::Started : SwapStart::Refused;
        };
        return host;
    }
    PlacedRootFiles filesOfAlbum(int n) const {
        PlacedRootFiles files;
        const IntakeRecord &r = records.at(n);
        files.id = r.id;
        files.rootPath = r.rootPath;
        normalizePath(r.rootPath, files.rootKey, style);
        files.targetPath = r.placedTargetPath;
        files.files = sidecars.contains(n) ? sidecars.at(n) : std::vector<SidecarFile>{{"a.flac"}, {"b.flac"}};
        return files;
    }
    void readSidecars(const std::vector<IntakeRecord> &wanted, std::function<void(std::vector<PlacedFilesReply>)> done) {
        say("read the sidecars of " + std::to_string(wanted.size()));
        std::vector<PlacedFilesReply> replies;
        for (const IntakeRecord &r : wanted) {
            const int n = std::ranges::find_if(records, [&](const auto &one) { return one.second.id == r.id; })->first;
            PlacedFilesReply reply;
            reply.id = r.id;
            reply.ok = !unreadable.contains(n);
            if (reply.ok) reply.files = filesOfAlbum(n);
            else reply.error = unreadable.at(n);
            replies.push_back(reply);
        }
        if (shareIsSlow) return lateSidecars.push_back([done, replies] { done(replies); });
        executor->postMain([done, replies] { done(replies); });
    }

    // --- the processes of runs ---

    bool isLive(std::int64_t pid) const { return live.contains(pid); }
    bool writerOf(const std::string &path, std::int64_t &pid, ProcessStartTime &start) const {
        const auto it = writers.find(path);
        if (it == writers.end()) return false;
        pid = it->second;
        start.seconds = 5;
        return true;
    }
    struct Watch final : ExitWatch {
        World &world;
        const std::int64_t pid;
        Watch(World &w, std::int64_t p) : world(w), pid(p) {}
        ~Watch() override { world.exits.erase(pid); }
        void cancel() override { world.exits.erase(pid); }
    };
    std::unique_ptr<ExitWatch> watch(std::int64_t pid, std::shared_ptr<jl::Lane> lane, jl::Task onExit) {
        exits[pid] = [lane, onExit] { lane->post(onExit); };
        return std::make_unique<Watch>(*this, pid);
    }

    // The service.
    bool mutationConfig(CliConfig &out) const {
        if (!info.running || !info.cliConfigured) return false;
        out = config;
        return true;
    }
    void refresh(std::function<void(const LoaderStatus &)> finished) {
        say(finished ? "refresh, and tell" : "refresh");
        refreshes.push_back(std::move(finished));
    }
    // The auto-scan.
    std::uint64_t mute(const Texts &rootPaths) {
        say("mute " + joined(rootPaths));
        return ++mutes;
    }
    void unmute(std::uint64_t handle) { say("unmute " + std::to_string(handle)); }
    std::string setting(const char *key) const {
        const auto it = stored.find(key);
        return it == stored.end() ? std::string() : it->second;
    }
};

// Of a session's record, in tests/fixtures/actions.
inline std::string fileName(std::string session) {
    std::erase(session, '\'');
    std::erase(session, ',');
    std::ranges::replace(session, ' ', '-');
    return session + ".txt";
}

inline World *g_world = nullptr;  // for the log lines
inline void listen(World &world) {
    g_world = &world;
    setLogLevel(LogLevel::Debug);
    setLogBackend([](LogLevel level, const char *line) {
        g_world->say(std::string(level == LogLevel::Error ? "ERROR " : level == LogLevel::Info ? "Info " : "Debug ") + line);
    });
}

inline std::string record(const World &world) { return joined(world.seen, "\n") + "\n"; }

// A session against its record, from the first line that differs.
inline void compare(const std::string &is, const std::string &was) {
    CHECK(was.size() > 100, "the recorded session is there");
    if (is == was) return;
    const size_t at = static_cast<size_t>(std::ranges::mismatch(is, was).in1 - is.begin());
    const size_t line = at == 0 ? 0 : is.rfind('\n', at - 1) + 1;
    CHECK_EQ(is.substr(line, 300), was.substr(line, 300), "as recorded");
}

// A question on the screen, as the user has it before them.
struct Sheet {
    enum class Key { Down, Up, Return, Escape };
    virtual ~Sheet() = default;
    virtual std::string shown() = 0;
    virtual void type(const std::string &text) = 0;  // into its field, over what is there
    virtual std::string focus() = 0;                 // where typing goes
    virtual void choose(size_t reason) = 0;          // of Reject…'s pop-up
    virtual void key(Key key) = 0;                   // in the picker's field
    virtual void click(size_t row, bool twice) = 0;
    virtual void press(bool confirm) = 0;            // the button, when it is enabled
    virtual void answer(bool confirm) = 0;           // whatever the button says
    // Of Execute placement… and Delete local copy…: the question with its checkboxes, and each of them.
    virtual std::string asked() { return {}; }
    virtual void tick(size_t) {}
    virtual std::string button(size_t) { return {}; }
    virtual void pressButton(size_t) {}
};

// The actions, as the rest of the component calls them.
struct Subject {
    virtual ~Subject() = default;
    virtual void startRunScan() = 0;
    virtual ActionTable menu(const std::vector<int> &roots) = 0;       // the latest is the one clicked
    virtual ActionTable menuOf(const Texts &paths) = 0;                // of rows with these paths
    virtual void click(size_t item) = 0;
    virtual RootErrorStore &errors() = 0;
    virtual bool laneBusy() = 0;
    virtual bool laneFree() = 0;
    virtual std::string whyNotStartable() = 0;
    virtual std::string whyNoBootstrap() = 0;
    virtual void afterRunScan(std::function<void()> fn) = 0;
    virtual AutoScanStart startAutoScan(const AutoScanJob &job, AutoScanDone done) = 0;
    virtual std::uint64_t acquireTagWriteLane() = 0;
    virtual std::uint64_t acquireSetupLane(LaneHolder holder, std::string &why) = 0;
    virtual void releaseLane(std::uint64_t token) = 0;
    virtual void setSetupHold(bool on) = 0;
    virtual void tooltip(int root, const std::string &text) = 0;
    virtual std::shared_ptr<Sheet> sheet() = 0;  // the last one opened that is still open, or null
    virtual void shutdown() = 0;
};

class Script {
public:
    using Session = void (Script::*)();
    struct Named {
        const char *name;
        Session run;
    };
    static const std::vector<Named> &sessions();

    Script(World &world, Subject &subject) : w_(world), s_(subject) {}
    void run(const std::string &name) {
        for (const Named &session : sessions()) {
            if (session.name == name) (this->*session.run)();
        }
    }

    // --- each session ---

    void beforeTheRunScan();
    void singleCalls();
    void assigns();
    void chain();
    void chainWaits();
    void chainStops();
    void scans();
    void scansOfCli05();
    void laneHolders();
    void gc();
    void rejects();
    void rejectsAtOnce();
    void picker();
    void pickerFails();
    void quitCall();
    void quitAssign();
    void quitChain();
    void quitChainWaiting();
    void quitScan();
    void quitScanPropose();
    void quitCollections();
    void quitPicker();
    void quitReject();

protected:
    World &w_;
    Subject &s_;
    size_t told_ = 0;    // calls of the CLI
    std::string state_;  // as last told

    void step(const std::string &name) {
        w_.say("");
        w_.seen.push_back("# " + name);
    }
    // Everything posted runs; then the calls it made, and what the lane and the tooltips are now, if that is new.
    void settle() {
        w_.executor->runAll();
        for (; told_ < w_.processes->calls.size(); told_++) {
            const auto &spec = w_.processes->calls[told_].spec;
            w_.say("runs " + joined(Texts(spec.arguments.begin() + 1, spec.arguments.end()), " | ") +
                   (spec.output == OutputTarget::Files ? " > " + spec.outputDirectory + "/" + spec.stdoutFileName : ""));
        }
        std::string now = "lane: " + (s_.whyNotStartable().empty() ? "free" : s_.whyNotStartable()) + (s_.laneBusy() ? " (busy)" : "") +
                          (s_.laneFree() ? ", a scan may start" : "") + "; build: " + s_.whyNoBootstrap();
        for (const auto &[n, r] : w_.records) {
            const std::string text = s_.errors().errorFor(r.id);
            if (!text.empty()) now += "\n    " + r.id + (s_.errors().isTimeout(r.id) ? " (timeout) " : " ") + text;
        }
        if (now != state_) w_.say(now);
        state_ = now;
    }
    void wait(int ms) {
        w_.executor->advance(jl::Millis(ms));
        settle();
    }
    void begin() {
        w_.publish();
        s_.startRunScan();
        settle();
    }

    void showMenu(const std::vector<int> &roots) {
        std::string line = "menu:";
        for (const ActionEntry &e : s_.menu(roots).entries) line += " [" + e.title + (e.enabled ? "]" : " -]");
        w_.say(line);
    }
    // The item that begins with `title`.
    void click(const std::vector<int> &roots, const std::string &title) {
        const ActionTable table = s_.menu(roots);
        for (size_t i = 0; i < table.entries.size(); i++) {
            if (!table.entries[i].title.starts_with(title)) continue;
            w_.say("click " + table.entries[i].title);
            s_.click(i);
            settle();
            return;
        }
        w_.say("NO ITEM " + title);
    }

    // The CLI: the oldest call still running reports, or ends.
    size_t running() {
        size_t i = 0;
        while (i < w_.processes->calls.size() && w_.processes->calls[i].ended) i++;
        if (i == w_.processes->calls.size()) throw std::logic_error("no call runs after: " + w_.seen.back());
        return i;
    }
    void budget() {
        w_.say("10 s have passed");
        w_.processes->budget(running());
        settle();
    }
    void ends(int code, const std::string &data, const std::string &errors = "") {
        w_.say("exit " + std::to_string(code));
        w_.processes->answer(running(), code, "{\"ok\":" + std::string(code == 0 ? "true" : "false") + ",\"data\":" + data + ",\"errors\":[" + errors + "]}");
        settle();
    }
    static std::string rows(const std::vector<int> &roots) {
        Texts all;
        for (int n : roots) all.push_back("{\"id\":\"" + id(n) + "\"}");
        return "[" + joined(all) + "]";
    }
    static std::string error(const std::string &code, int n, const std::string &msg = "no way") {
        return "{\"code\":\"" + code + "\",\"msg\":\"" + msg + "\",\"path\":\"/Income/" + std::to_string(n) + "\"}";
    }
    void killedAtTheCap() {
        w_.say("killed at the 15-minute cap");
        ProcessResult r;
        r.end = ProcessEnd::Signaled;
        r.termSignal = 15;
        r.budgetExceeded = r.killedForTimeout = r.hardCapHit = true;
        w_.processes->end(running(), std::move(r));
        settle();
    }
    void cannotStart() {
        w_.say("the CLI cannot be started");
        ProcessResult r;
        r.spawnStage = "spawn";
        r.spawnErrno = 2;
        r.spawnErrorText = "No such file";
        w_.processes->end(running(), std::move(r));
        settle();
    }

    void become(const std::vector<int> &roots, IntakeStatus status) {
        for (int n : roots) w_.album(n, status);
    }
    // Every refresh asked for is back, with the statuses of now.
    void loaded(LoaderState state = LoaderState::Ready, const std::string &error = "", bool timedOut = false) {
        w_.say(state == LoaderState::Ready ? "loaded" : "not loaded");
        w_.publish();
        LoaderStatus status;
        status.state = state;
        status.error = error;
        status.timedOut = timedOut;
        auto finished = std::exchange(w_.refreshes, {});
        for (const auto &one : finished) {
            if (one) one(status);
        }
        settle();
    }

    void timesOut(LoaderState state = LoaderState::Stale) { loaded(state, "status: timed out", true); }

    AutoScanJob job(const std::string &name, bool startup = false, bool rescan = false) {
        AutoScanJob j;
        j.token = 77;
        j.income.name = name;
        j.income.path = j.income.fsPath = j.income.fsKey = "/Income";
        j.startup = startup;
        j.rescan = rescan;
        return j;
    }
    void scan(const AutoScanJob &j) {
        const AutoScanStart how = s_.startAutoScan(j, [this](AutoScanExit exit, const Texts &deferred) {
            const char *names[] = {"missing", "lane taken", "refused", "finished", "cap killed"};
            w_.say(std::string("the auto-scan hears: ") + names[static_cast<int>(exit)] + (deferred.empty() ? "" : ", left " + joined(deferred)));
        });
        const char *names[] = {"started", "lane taken", "refused"};
        w_.say("auto-scan of " + j.income.name + ": " + names[static_cast<int>(how)]);
        settle();
    }
    static std::string written(const std::vector<int> &roots, const std::string &more = "", const std::string &status = "resolved") {
        Texts all;
        for (int n : roots) all.push_back("{\"id\":\"" + id(n) + "\",\"root_path\":\"/Income/" + std::to_string(n) + "\",\"status\":\"" + status + "\"}");
        return "[{\"written\":[" + joined(all) + "],\"kept\":[{}]" + more + "}]";
    }

    void showSheet() {
        const std::shared_ptr<Sheet> sheet = s_.sheet();
        w_.say(sheet ? "sheet:\n" + sheet->shown() : "no sheet");
    }
    void press(bool confirm) {
        w_.say(confirm ? "the button" : "Cancel");
        if (const auto sheet = s_.sheet()) sheet->press(confirm);
        settle();
    }
    void answer(bool confirm) {
        w_.say(confirm ? "confirmed" : "dismissed");
        if (const auto sheet = s_.sheet()) sheet->answer(confirm);
        settle();
    }
    void ownQuit() {
        w_.say("quit");
        s_.shutdown();
        settle();
    }
    void albumsToAssign() {
        w_.proposed(1, "[Dub]", {"[Dub]", "[Ambient]", "[Folktronica & Ezo techno]"});
        w_.proposed(2, "[Ambient]", {"[Ambient]", "[Dub]"});
        w_.album(3, IntakeStatus::Resolved);
        w_.album(4, IntakeStatus::New);
    }
    const std::string collections_ =
        R"([{"collection":"[Dub]"},{"collection":"[Ambient]","artists":3},{"collection":"[Folktronica & Ezo techno]"},{"collection":"[Caf\u00e9]"},{"collection":"[Ambient]"},{"artists":1}])";
};

inline const std::vector<Script::Named> &Script::sessions() {
    static const std::vector<Named> all = {
        {"before the run scan", &Script::beforeTheRunScan},
        {"single calls", &Script::singleCalls},
        {"assign, then propose", &Script::assigns},
        {"propose in chunks", &Script::chain},
        {"chunks that wait", &Script::chainWaits},
        {"chunks that stop", &Script::chainStops},
        {"auto-scan", &Script::scans},
        {"auto-scan of CLI 0.5.0", &Script::scansOfCli05},
        {"who holds the lane", &Script::laneHolders},
        {"gc", &Script::gc},
        {"reject", &Script::rejects},
        {"reject at once", &Script::rejectsAtOnce},
        {"assign to another collection", &Script::picker},
        {"no picker", &Script::pickerFails},
        {"quit during a call", &Script::quitCall},
        {"quit during an assign", &Script::quitAssign},
        {"quit during a chunk", &Script::quitChain},
        {"quit between chunks", &Script::quitChainWaiting},
        {"quit during a scan", &Script::quitScan},
        {"quit during a scan's propose", &Script::quitScanPropose},
        {"quit while the collections load", &Script::quitCollections},
        {"quit with the picker open", &Script::quitPicker},
        {"quit with Reject open", &Script::quitReject},
    };
    return all;
}

inline void Script::beforeTheRunScan() {
    w_.album(1, IntakeStatus::Resolved);
    w_.publish();
    settle();
    s_.afterRunScan([this] { w_.say("told: first"); });
    s_.afterRunScan([this] { w_.say("told: second"); });
    showMenu({1});
    click({1}, "Propose");
    scan(job("web"));
    std::string why;
    w_.say("setup lane: " + std::to_string(s_.acquireSetupLane(LaneHolder::Mutating, why)) + " " + why);
    step("the scan is done");
    s_.startRunScan();
    settle();
    s_.startRunScan();
    settle();
    s_.afterRunScan([this] { w_.say("told: at once"); });
    showMenu({1});
}

inline void Script::singleCalls() {
    for (int n : {1, 2, 3}) w_.album(n, IntakeStatus::Resolved);
    w_.proposed(4, "[Dub]", {});
    w_.proposed(5, "[Ambient]", {});
    w_.album(8, IntakeStatus::Resolved).id = "itk_bad";
    begin();

    step("one album");
    showMenu({1});
    click({1}, "Propose");
    showMenu({1, 4});
    click({4}, "Approve");
    click({4}, "Refresh");
    ends(0, rows({1}));
    become({1}, IntakeStatus::New);
    loaded();

    step("a part fails");
    become({1}, IntakeStatus::Resolved);
    w_.publish();
    click({1, 2, 3}, "Propose");
    ends(1, rows({2}), error("E_BAD_STATUS", 1) + "," + error("E_LOCKED", 3) + "," + error("E_LOCKED", 3, "again"));
    loaded();
    click({1}, "Propose");
    ends(0, rows({1}));
    loaded();

    step("a slow call");
    click({2, 3}, "Propose");
    budget();
    loaded();
    click({2}, "Refresh");
    loaded();
    ends(1, rows({2}), error("E_BAD_STATUS", 3));
    loaded();
    click({2}, "Propose");
    budget();
    ends(0, rows({2}));
    loaded();

    step("killed");
    click({4, 5}, "Approve");
    budget();
    killedAtTheCap();
    loaded();
    click({4}, "Refresh");
    loaded();

    step("every album fails");
    click({4, 5}, "Approve");
    ends(2, "null", R"({"code":"E_NO_RULES","msg":"no rules"})");
    loaded();
    click({4, 5}, "Approve");
    ends(0, rows({4, 5}));
    loaded();

    step("no CLI to start");
    click({1}, "Propose");
    cannotStart();
    loaded();
    w_.config.baseEnvironment.reset();
    click({1}, "Propose");
    loaded();
    w_.config.baseEnvironment = Texts{};

    step("refused");
    click({8}, "Propose");
    w_.info.cliConfigured = false;
    showMenu({1});
    click({1}, "Propose");
    click({1}, "Refresh");
    w_.info.cliConfigured = true;
    const ActionTable table = s_.menu({1});
    w_.info.cliConfigured = false;
    s_.click(0);
    w_.info.running = false;
    s_.click(0);
    settle();
    w_.info.running = w_.info.cliConfigured = true;

    step("not an answer");
    click({1}, "Propose");
    w_.processes->answer(running(), 0, "Segmentation fault");
    settle();
    loaded();
    s_.tooltip(2, "from the tag window");
    settle();
    w_.inertReason = "too old";
    w_.publish();
    showMenu({1});
}

inline void Script::assigns() {
    albumsToAssign();
    w_.proposed(5, "[Dub]", {"[Dub]", "[Ambient]"});
    for (int n = 11; n <= 16; n++) {
        w_.proposed(n, "[Dub]", {"[Dub]", "[Ambient]"});
        w_.records[n].status = IntakeStatus::Resolved;
    }
    begin();

    step("nothing to propose");
    showMenu({1});
    click({1}, "Assign to [Ambient]");
    budget();
    ends(0, rows({1}));
    loaded();

    step("a propose follows");
    click({11}, "Assign to [Ambient]");
    showMenu({11});
    ends(0, rows({11}));
    budget();
    ends(0, rows({11}));
    loaded();

    step("the propose fails");
    click({12}, "Assign to [Ambient]");
    ends(0, rows({12}));
    ends(1, "[]", error("E_BAD_STATUS", 12));
    loaded();

    step("the assign fails");
    click({13}, "Assign to [Ambient]");
    ends(2, "null", error("E_BAD_STATUS", 13));
    loaded();

    step("the propose can't start");
    click({14}, "Assign to [Ambient]");
    w_.info.cliConfigured = false;
    ends(0, rows({14}));
    w_.info.cliConfigured = true;
    loaded();
    click({14}, "Assign to [Ambient]");
    w_.config.baseEnvironment.reset();
    ends(0, rows({14}));
    w_.config.baseEnvironment = Texts{};
    loaded();

    step("no answer in time, then killed");
    click({15}, "Assign to [Ambient]");
    budget();
    killedAtTheCap();
    loaded();
    click({15}, "Assign to [Ambient]");
    ends(0, rows({15}));
    killedAtTheCap();
    loaded();
}

inline void Script::chain() {
    for (int n : range(1, 12)) w_.album(n, IntakeStatus::Resolved);
    begin();

    step("ten albums");
    click(range(1, 10), "Propose");
    showMenu({11});
    loaded();
    budget();
    click({11}, "Propose");
    become({1, 2, 3, 4}, IntakeStatus::Proposed);
    ends(0, rows({1, 2, 3, 4}));
    step("one of them is something else now");
    become({6}, IntakeStatus::Approved);
    loaded();
    ends(1, rows({5, 7}), error("E_LOCKED", 8));
    loaded();
    step("all of the last chunk fail");
    ends(2, "null", error("E_BAD_STATUS", 9) + "," + error("E_BAD_STATUS", 10));
    loaded();

    step("more join");
    for (int n : range(1, 12)) become({n}, IntakeStatus::Resolved);
    w_.publish();
    click(range(1, 5), "Propose");
    loaded();
    click(range(1, 6), "Propose");
    ends(1, rows({1, 2}), error("E_LOCKED", 3) + "," + error("E_LOCKED", 4));
    step("between two chunks");
    click(range(1, 6), "Propose");
    click(range(1, 8), "Propose");
    click(range(3, 8), "Propose");
    w_.records.erase(5);
    loaded();
    ends(0, rows({6, 7, 8}));
    loaded();

    step("nothing is left to do");
    become({5}, IntakeStatus::Resolved);
    w_.publish();
    click(range(5, 9), "Propose");
    become(range(5, 9), IntakeStatus::Proposed);
    loaded();
    wait(11000);
}

inline void Script::chainWaits() {
    for (int n : range(1, 12)) w_.album(n, IntakeStatus::Resolved);
    begin();
    step("a call in the gap");
    click(range(1, 9), "Propose");
    loaded();
    ends(0, rows({1, 2, 3, 4}));
    click({12}, "Propose");
    become({1, 2, 3, 4}, IntakeStatus::Proposed);
    loaded();
    wait(1999);
    wait(1);
    wait(2000);
    step("no more join while the lane is taken");
    click(range(5, 11), "Propose");
    loaded();
    ends(0, rows({12}));
    wait(2000);
    click(range(5, 9), "Propose");
    loaded();
    step("a call that came and went during the refresh");
    ends(0, rows({5, 6, 7, 8}));
    become(range(5, 8), IntakeStatus::Proposed);
    click({12}, "Propose");
    ends(0, rows({12}));
    loaded();
    loaded();
    loaded();
    ends(0, rows({9, 10, 11}));
    loaded();
    step("a chain can't begin while the lane is busy");
    become(range(1, 12), IntakeStatus::Resolved);
    w_.publish();
    click({12}, "Propose");
    s_.click(0);
    ends(0, rows({12}));
    const ActionTable before = s_.menu(range(1, 6));
    std::string why;
    const std::uint64_t lane = s_.acquireSetupLane(LaneHolder::Mutating, why);
    s_.click(0);
    settle();
    s_.releaseLane(lane);
    settle();
}

inline void Script::chainStops() {
    const auto start = [this](const std::string &name) {
        step(name);
        for (int n : range(1, 6)) w_.album(n, IntakeStatus::Resolved);
        w_.publish();
        click(range(1, 6), "Propose");
    };
    begin();
    start("the refresh fails");
    loaded(LoaderState::Stale, "status: no answer");
    start("the view turns inert");
    loaded();
    w_.inertReason = "too old";
    ends(0, rows({1, 2, 3, 4}));
    loaded();
    w_.inertReason.clear();
    start("the CLI goes");
    w_.info.cliConfigured = false;
    loaded();
    w_.info.cliConfigured = true;
    start("killed");
    loaded();
    budget();
    killedAtTheCap();
    loaded();
    click({1}, "Refresh");
    loaded();
    start("the CLI can't be started");
    loaded();
    cannotStart();
    loaded();
    step("refused");
    for (int n : range(1, 6)) w_.album(n, IntakeStatus::Resolved);
    w_.records[2].id = "itk_bad";
    w_.publish();
    click(range(1, 6), "Propose");
    loaded();
}

inline void Script::scans() {
    for (int n : range(1, 9)) w_.album(n, IntakeStatus::Resolved);
    begin();
    step("nothing new");
    scan(job("web", true));
    showMenu({1});
    const ActionTable table = s_.menu({1});
    click({1}, "Propose");
    scan(job("other"));
    budget();
    ends(0, written({}));
    loaded();

    step("new albums, none to propose");
    scan(job("web"));
    ends(1, written({1, 2}, "", "new"), error("E_IO", 3));
    loaded();

    step("a propose follows");
    scan(job("web"));
    ends(0, written({1, 2}));
    showMenu({3});
    budget();
    ends(0, rows({1, 2}));
    loaded();

    step("the scan had errors and so has the propose");
    scan(job("web"));
    ends(1, written({1, 2}), error("E_IO", 3));
    ends(1, rows({1}), error("E_LOCKED", 2));
    loaded();
    scan(job("web"));
    ends(0, written({3}));
    killedAtTheCap();
    loaded();

    step("the propose can't start");
    scan(job("web"));
    w_.info.cliConfigured = false;
    ends(0, written({1}));
    w_.info.cliConfigured = true;
    loaded();
    scan(job("web"));
    w_.inertReason = "too old";
    w_.publish();
    ends(0, written({1}));
    scan(job("web"));
    w_.inertReason.clear();
    loaded();
    w_.info.cliConfigured = false;
    scan(job("web"));
    w_.info.cliConfigured = true;
    scan(job("web"));
    ends(0, "[{\"written\":[{\"id\":\"itk_bad\",\"root_path\":\"/Income/1\",\"status\":\"resolved\"}]}]");
    loaded();

    step("many albums");
    scan(job("web"));
    ends(0, written(range(1, 6)));
    loaded();
    scan(job("web"));
    showMenu({1});
    ends(0, rows(range(1, 4)));
    scan(job("web"));
    loaded();
    ends(0, written({}));
    wait(2000);
    loaded();
    ends(0, rows({5, 6}));
    loaded();

    step("the scan fails");
    scan(job("web"));
    ends(2, "null", R"({"code":"E_NO_RULES","msg":"no rules"})");
    loaded();
    scan(job("web"));
    budget();
    killedAtTheCap();
    loaded();
    scan(job("web"));
    cannotStart();
    loaded();
    scan(job("-web"));
    ends(0, written({}));
    scan(job(""));
}

inline void Script::scansOfCli05() {
    w_.info.cli.cli = "0.5.0";
    for (int n : range(1, 9)) w_.album(n, IntakeStatus::Resolved);
    begin();
    const std::string left = R"(,"deferred":["/Income/a.zip","/Income/b.zip"])";
    step("albums that grew, archives left");
    scan(job("web"));
    ends(0, written({1, 21}, left));
    ends(0, rows({1, 21}));
    loaded();
    AutoScanJob again = job("web", false, true);
    again.deferredBefore = {"/Income/a.zip", "/Income/b.zip"};
    scan(again);
    ends(0, written({}, left));
    loaded();
    w_.scanWanted = false;
    scan(job("web"));
    ends(0, written({}, left));
    w_.scanWanted = true;
    loaded();
    step("the scan waits for the chunks");
    scan(job("web"));
    ends(0, written(range(1, 6), left));
    loaded();
    scan(job("web"));
    ends(0, rows(range(1, 4)));
    scan(job("web"));
    loaded();
    ends(0, rows({5, 6}));
    loaded();
    step("a chain that stops tells it too");
    scan(job("web"));
    ends(0, written(range(1, 6), left));
    loaded(LoaderState::Failed);
}

inline void Script::laneHolders() {
    for (int n : range(1, 9)) w_.album(n, IntakeStatus::Resolved);
    begin();
    step("a tag write");
    std::uint64_t token = s_.acquireTagWriteLane();
    settle();
    showMenu({1});
    w_.stuckTagWrite = 4321;
    showMenu({1});
    w_.stuckTagWrite = 0;
    w_.say("again: " + std::to_string(s_.acquireTagWriteLane()));
    s_.releaseLane(0);
    settle();
    s_.releaseLane(token);
    settle();
    for (const LaneHolder holder : {LaneHolder::Mutating, LaneHolder::Bootstrap}) {
        step(laneHolderText(holder));
        std::string why;
        const ActionTable open = s_.menu({1});
        token = s_.acquireSetupLane(holder, why);
        settle();
        w_.say("again: " + std::to_string(s_.acquireSetupLane(holder, why)) + " " + why);
        s_.click(0);
        showMenu({1});
        s_.releaseLane(token);
        settle();
    }
    step("the setup's hold");
    s_.setSetupHold(true);
    s_.setSetupHold(true);
    settle();
    scan(job("web"));
    s_.setSetupHold(false);
    settle();
    step("a chain waits for each");
    click(range(1, 6), "Propose");
    token = s_.acquireTagWriteLane();
    loaded();
    s_.releaseLane(token);
    std::string why;
    token = s_.acquireSetupLane(LaneHolder::Bootstrap, why);
    wait(2000);
    s_.releaseLane(token);
    wait(2000);
    loaded();
    ends(0, rows(range(1, 4)));
    token = s_.acquireSetupLane(LaneHolder::Bootstrap, why);
    loaded();
    s_.releaseLane(token);
    wait(2000);
    loaded();
    ends(0, rows({5, 6}));
}

inline void Script::gc() {
    w_.info.confirmGc = false;
    for (int n : {1, 2}) {
        IntakeRecord &r = w_.album(n, IntakeStatus::Placed);
        r.hasPlaced = r.placedVerified = true;
        r.placedTargetPath = "/Library/" + std::to_string(n);
    }
    begin();
    showMenu({1, 2});
    click({1, 2}, "Delete local copy");
    budget();
    ends(1, rows({1}), R"({"code":"E_VERIFY","msg":"differs","path":"/Library/2"})");
    loaded();
    click({2}, "Delete local copy");
    killedAtTheCap();
    loaded();
    click({2}, "Delete local copy");
    cannotStart();
    loaded();
    w_.records[2].id = "itk_bad";
    w_.publish();
    click({2}, "Delete local copy");
}

inline void Script::rejects() {
    albumsToAssign();
    for (int n : range(11, 22)) w_.album(n, IntakeStatus::Resolved);
    begin();
    step("one album, cancelled");
    click({1}, "Reject");
    showSheet();
    w_.say("focus: " + s_.sheet()->focus());
    scan(job("web"));
    ends(0, written({}));
    loaded();
    press(false);

    step("with a preset");
    click({1, 3}, "Reject");
    showSheet();
    s_.sheet()->choose(2);
    showSheet();
    press(true);
    ends(0, rows({1, 3}));
    loaded();

    step("the last choice comes first");
    click({1}, "Reject");
    showSheet();
    s_.sheet()->choose(3);
    w_.say("focus: " + s_.sheet()->focus());
    showSheet();
    s_.sheet()->type("  a bad \"rip\" ");
    s_.sheet()->choose(0);
    showSheet();
    s_.sheet()->choose(3);
    showSheet();
    press(true);
    ends(1, "[]", error("E_BAD_STATUS", 1));
    loaded();

    step("Other, without a text");
    click(range(11, 22), "Reject");
    showSheet();
    w_.say("focus: " + s_.sheet()->focus());
    s_.sheet()->type("   ");
    press(true);
    ends(0, rows(range(11, 22)));
    loaded();

    step("the lane is taken while it is open");
    click({1}, "Reject");
    std::string why;
    std::uint64_t token = s_.acquireSetupLane(LaneHolder::Bootstrap, why);
    s_.sheet()->choose(1);
    press(true);
    s_.releaseLane(token);
    settle();
    click({1}, "Reject");
    showSheet();
    w_.info.cliConfigured = false;
    press(true);
    w_.info.cliConfigured = true;

    step("two at once, a scan waits");
    w_.info.cli.cli = "0.5.0";
    click({1}, "Reject");
    click({3}, "Reject");
    scan(job("web"));
    press(false);
    press(true);
    ends(0, rows({1}));
    loaded();

    step("not even asked");
    const ActionTable table = s_.menu({1});
    size_t reject = 0;
    while (!table.entries[reject].title.starts_with("Reject")) reject++;
    token = s_.acquireTagWriteLane();
    s_.click(reject);
    settle();
    s_.releaseLane(token);
    w_.info.cliConfigured = false;
    s_.click(reject);
    settle();
}

inline void Script::rejectsAtOnce() {
    w_.info.confirmReject = false;
    albumsToAssign();
    begin();
    showMenu({1});
    click({1, 2}, "Reject");
    ends(0, rows({1, 2}));
    loaded();
}

inline void Script::picker() {
    albumsToAssign();
    w_.proposed(5, "[Dub]", {"[Dub]"});
    for (int n : range(11, 22)) w_.album(n, IntakeStatus::Resolved);
    w_.stored["recent_collections"] = "[Gone]\n[Folktronica & Ezo techno]\n[Dub]";
    begin();
    using Key = Sheet::Key;
    const auto open = [this](const std::vector<int> &roots) {
        click(roots, "Assign to other");
        ends(0, collections_);
    };
    const auto key = [this](Key k) {
        const char *names[] = {"Down", "Up", "Return", "Escape"};
        w_.say(names[static_cast<int>(k)]);
        s_.sheet()->key(k);
        settle();
    };

    step("one album");
    click({1}, "Assign to other");
    click({3}, "Assign to other");
    showSheet();
    scan(job("web"));
    ends(0, collections_);
    showSheet();
    w_.say("focus: " + s_.sheet()->focus());
    click({3}, "Assign to other");
    ends(0, written({}));
    loaded();
    press(true);
    key(Key::Return);
    s_.sheet()->type("FOLK");
    showSheet();
    key(Key::Return);
    ends(0, rows({1}));
    loaded();
    w_.say("recent: " + w_.setting("recent_collections"));

    step("many albums, the keys");
    open({11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22});
    showSheet();
    key(Key::Up);
    showSheet();
    key(Key::Down);
    showSheet();
    key(Key::Up);
    key(Key::Up);
    key(Key::Up);
    key(Key::Up);
    key(Key::Up);
    key(Key::Up);
    key(Key::Up);
    key(Key::Up);
    showSheet();
    key(Key::Escape);

    step("albums that don't agree");
    open({1, 2, 5});
    showSheet();
    key(Key::Down);
    showSheet();
    key(Key::Down);
    key(Key::Down);
    showSheet();
    s_.sheet()->type("nothing like it");
    showSheet();
    key(Key::Down);
    key(Key::Return);
    s_.sheet()->type("");
    showSheet();
    press(false);

    step("the mouse");
    open({3});
    s_.sheet()->click(0, false);
    showSheet();
    s_.sheet()->click(1, false);
    showSheet();
    s_.sheet()->click(0, true);
    settle();
    showSheet();
    s_.sheet()->click(5, true);
    settle();
    w_.say("recent: " + w_.setting("recent_collections"));
    ends(0, rows({3}));
    ends(0, rows({3}));
    loaded();

    step("a name as it is typed");
    open({4});
    s_.sheet()->type("[Cafe\u0301]");
    showSheet();
    press(true);
    ends(1, "[]", error("E_BAD_STATUS", 4));
    loaded();
    open({4});
    s_.sheet()->type("[dub]");
    showSheet();
    press(false);
    open({4});
    s_.sheet()->type("no such");
    answer(true);

    step("the lane is taken while it is open");
    open({3});
    s_.sheet()->type("dub");
    std::string why;
    std::uint64_t token = s_.acquireSetupLane(LaneHolder::Mutating, why);
    press(true);
    s_.releaseLane(token);
    settle();
    w_.say("recent: " + w_.setting("recent_collections"));

    step("CLI 0.5.0: a scan waits for the answer");
    w_.info.cli.cli = "0.5.0";
    click({3}, "Assign to other");
    scan(job("web"));
    ends(0, collections_);
    scan(job("web"));
    press(false);
}

inline void Script::pickerFails() {
    albumsToAssign();
    begin();
    const auto fails = [this](const std::string &name, int code, const std::string &data, const std::string &errors = "") {
        step(name);
        click({1}, "Assign to other");
        ends(code, data, errors);
        showSheet();
    };
    fails("an error", 2, "null", R"({"code":"E_NO_RULES","msg":"no rules"})");
    fails("a partial reply", 1, collections_, R"({"code":"E_IO","msg":"unreadable"})");
    fails("no list", 0, "{}");
    fails("an empty list", 0, "[]");
    fails("no name in it", 0, R"([{"artists":1},7])");
    step("too slow");
    click({1}, "Assign to other");
    budget();
    click({3}, "Assign to other");
    ProcessResult r;
    r.end = ProcessEnd::Signaled;
    r.termSignal = 15;
    r.budgetExceeded = r.killedForTimeout = true;
    w_.processes->end(running(), std::move(r));
    settle();
    ends(0, collections_);
    showSheet();
    press(false);
    step("no CLI to start");
    click({1}, "Assign to other");
    cannotStart();
    w_.config.baseEnvironment.reset();
    click({1}, "Assign to other");
    w_.config.baseEnvironment = Texts{};
    step("not even asked");
    const ActionTable table = s_.menu({1});
    size_t item = 0;
    while (!table.entries[item].title.starts_with("Assign to other")) item++;
    const std::uint64_t token = s_.acquireTagWriteLane();
    s_.click(item);
    settle();
    s_.releaseLane(token);
    w_.info.cliConfigured = false;
    s_.click(item);
    settle();
    showMenu({1});
    click({1}, "Assign to other");
}

// --- on_quit ---

inline void Script::quitCall() {
    for (int n : {1, 2}) w_.album(n, IntakeStatus::Resolved);
    begin();
    click({1}, "Propose");
    ownQuit();
    showMenu({1});
    s_.click(0);
    budget();
    ends(1, "[]", error("E_LOCKED", 1));
    std::string why;
    w_.say("setup lane: " + std::to_string(s_.acquireSetupLane(LaneHolder::Mutating, why)) + " " + why);
    w_.say("tag lane: " + std::to_string(s_.acquireTagWriteLane()));
    s_.afterRunScan([this] { w_.say("NOT AFTER QUIT"); });
    scan(job("web"));
}

inline void Script::quitAssign() {
    albumsToAssign();
    w_.records[1].status = IntakeStatus::Resolved;
    begin();
    click({1}, "Assign to [Ambient]");
    ownQuit();
    ends(0, rows({1}));
}

inline void Script::quitChain() {
    for (int n : range(1, 9)) w_.album(n, IntakeStatus::Resolved);
    begin();
    click(range(1, 9), "Propose");
    loaded();
    ownQuit();
    budget();
    ends(0, rows(range(1, 4)));
    loaded();
}

inline void Script::quitChainWaiting() {
    for (int n : range(1, 9)) w_.album(n, IntakeStatus::Resolved);
    begin();
    click(range(1, 5), "Propose");
    const std::uint64_t token = s_.acquireTagWriteLane();
    loaded();
    ownQuit();
    s_.releaseLane(token);
    wait(5000);
    loaded();
}

inline void Script::quitScan() {
    w_.album(1, IntakeStatus::Resolved);
    begin();
    scan(job("web"));
    ownQuit();
    budget();
    ends(0, written({1}));
}

inline void Script::quitScanPropose() {
    w_.album(1, IntakeStatus::Resolved);
    begin();
    scan(job("web"));
    ends(0, written({1}));
    ownQuit();
    budget();
    ends(0, rows({1}));
}

inline void Script::quitCollections() {
    albumsToAssign();
    begin();
    click({1}, "Assign to other");
    ownQuit();
    w_.say("the read lane is closed: " + std::to_string(w_.processes->closes));
    ends(0, collections_);
    showSheet();
}

inline void Script::quitPicker() {
    albumsToAssign();
    begin();
    click({1}, "Assign to other");
    ends(0, collections_);
    s_.sheet()->type("dub");
    ownQuit();
    press(true);
    w_.say("recent: " + w_.setting("recent_collections"));
}

inline void Script::quitReject() {
    albumsToAssign();
    begin();
    click({1}, "Reject");
    ownQuit();
    press(true);
}

} // namespace actions
