// A session of the component's service from before on_init to after on_quit,
// and what is seen of it from outside, line by line: what the service asks of
// the component's parts, the CLI and the system, and what it answers.
#pragma once
#include "intake/IntakeDoctor.h"
#include "intake/IntakeLoader.h"
#include "intake/IntakeLog.h"
#include "intake/IntakeSettings.h"
#include "intake/IntakeWatcher.h"
#include "intake/tests/CliFilesFake.h"
#include "intake/tests/ProcessesFake.h"

namespace scenario {

using namespace jl::intake;
using Texts = std::vector<std::string>;

inline std::string joined(const Texts &all) {
    std::string out;
    for (const std::string &one : all) out += (out.empty() ? "" : ",") + one;
    return "[" + out + "]";
}

inline std::string envelope(const std::string &data, const std::string &errors = "") {
    return "{\"ok\":" + std::string(errors.empty() ? "true" : "false") + ",\"data\":" + data + ",\"errors\":[" + errors + "]}";
}

// The system and the component's parts. The paths have "/".
struct World {
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<ProcessesFake> loads = std::make_shared<ProcessesFake>(executor);   // the loader's calls
    std::shared_ptr<ProcessesFake> checks = std::make_shared<ProcessesFake>(executor);  // Test CLI and the requirements
    Texts seen;
    IntakeSettings settings;
    std::vector<MountEntry> mounts = {{"/", "/dev/disk1", "apfs", true}, {"/Volumes/music", "//me@nas/music", "smbfs", false}};
    std::map<std::string, std::string> links = {{"/Users/me/NAS", "/Volumes/music"}};
    BundledCli bundled{"/Bundle/intake", "0.6.0"};
    bool bundledThere = true;
    PathCheck bundledCheck = PathCheck::Ok;
    bool slowVolume = false;
    std::string rootError;  // on every record
    WatchEventId eventId = 100;

    void say(const std::string &line) { seen.push_back(line); }

    struct Streams final : WatchStreams {
        World &world;
        std::vector<std::function<void(std::vector<WatchEvent>)>> onEvents;
        explicit Streams(World &w) : world(w) {}
        struct Stream final : WatchStream {
            World &world;
            explicit Stream(World &w) : world(w) {}
            ~Stream() override { world.say("stream ends"); }
            void flush() override {}
        };
        std::unique_ptr<WatchStream> start(const Texts &paths, WatchEventId since, double,
                                           std::function<void(std::vector<WatchEvent>)> events, std::string &) override {
            world.say("stream on " + joined(paths) + " from " + (since == kWatchSinceNow ? "now" : std::to_string(since)));
            onEvents.push_back(std::move(events));
            return std::make_unique<Stream>(world);
        }
    };
    std::shared_ptr<Streams> streams = std::make_shared<Streams>(*this);
    struct Disk final : SidecarFileAccess {
        bool listDirectory(const std::string &, Texts &, jl::Error &error) override { return missing(error); }
        bool readFile(const std::string &, std::string &, jl::Error &error) override { return missing(error); }
        static bool missing(jl::Error &error) {
            error.kind = jl::ErrorKind::NotFound;
            return false;
        }
    } disk;

    std::chrono::steady_clock::time_point now() const {
        return std::chrono::steady_clock::time_point(
            std::chrono::duration_cast<std::chrono::steady_clock::duration>(executor->clock().awake()));
    }
    CliHost cliHost() const {
        CliHost host;
        host.files = filesOf({"/opt/intake", "/opt/other", "/Bundle/intake"});
        host.style = jl::path::Style::Posix;
        host.executor = executor;
        return host;
    }
    // What the loader needs of the system.
    LoaderSettings loaderSettings() {
        LoaderSettings s;
        s.executor = executor;
        s.processes = loads;
        s.host = cliHost();
        s.now = [this] { return now(); };
        s.files = &disk;
        s.readLink = [this](const std::string &path, std::string &target) {
            const auto it = links.find(path);
            if (it == links.end()) return LinkCheck::NotLink;
            target = it->second;
            return LinkCheck::Link;
        };
        return s;
    }
    WatchHost watchHost() {
        WatchHost host;
        host.executor = executor;
        host.streams = streams;
        host.now = [this] { return DebounceWindow::TimePoint(std::chrono::duration_cast<DebounceWindow::Duration>(executor->clock().awake())); };
        host.style = jl::path::Style::Posix;
        return host;
    }

    // The parts, as the service calls them.
    void annotate(std::vector<IntakeRecord> &records) {
        say("annotate " + std::to_string(records.size()));
        for (IntakeRecord &r : records) r.lastError = rootError;
    }
    void published(const std::shared_ptr<const IntakeView> &view, bool invalidateAll, bool load) {
        ViewScratch scratch;
        std::string line = std::string("publish") + (load ? " load" : "") + (invalidateAll ? " all" : "");
        for (const char *path : {"/Income/One/a.flac", "/Volumes/music/Two/a.flac", "/Users/me/NAS/Two/a.flac"}) {
            const IntakeRecord *r = view->recordFor(path, scratch);
            line += r == nullptr ? " -" : " " + r->id + (r->lastError.empty() ? "" : "(" + r->lastError + ")");
        }
        say(line);
    }
    void autoScanLoad(const LoaderStatus &st) {
        say("auto-scan after load: " + std::string(st.state == LoaderState::Ready ? "ready" : "not ready") + ", " +
            std::to_string(st.autoScanIncomes.size()) + " incomes" + (executor->onMain() ? "" : " NOT ON MAIN"));
    }
};

// The service, as the rest of the component calls it.
struct Subject {
    using Finished = std::function<void(const LoaderStatus &)>;
    struct Doctor {
        std::vector<DoctorFinding> findings;
        std::string error, notRun;
    };
    struct Info {
        bool running, cliConfigured, confirmReject, confirmGc;
        std::string cli;
        Texts incomeFolders;
    };
    virtual ~Subject() = default;
    virtual void onInit() = 0;
    virtual void onQuit() = 0;
    virtual void reload(bool recheck, Finished finished) = 0;
    virtual void refresh(Finished finished) = 0;
    virtual void relink() = 0;
    virtual std::string statusLine() = 0;
    virtual LoaderStatus status() = 0;
    virtual Info info() = 0;
    virtual bool mutationConfig(CliConfig &out) = 0;
    virtual bool setupConfig(CliConfig &out, std::string &why) = 0;
    virtual void testCli(std::function<void(bool, const std::string &)> completion) = 0;
    virtual void doctor(std::function<void(const Doctor &)> completion) = 0;
    // As the system and the preferences page tell them.
    virtual void volumesChanged() = 0;
    virtual void settingsChanged() = 0;
};

class Script {
public:
    Script(World &world, Subject &subject) : w_(world), s_(subject) {}

    void run() {
        beforeInit();
        start();
        requests();
        volumes();
        settings();
        checks();
        setupAndInfo();
        end();
    }

private:
    World &w_;
    Subject &s_;
    const std::string version_ = envelope(R"({"cli":"0.6.0","schema":1,"commands":["status","income","version","doctor","scan"]})");

    void step(const std::string &name) {
        w_.say("");
        w_.say("# " + name);
    }
    void settle() { w_.executor->runAll(); }
    void after(int ms) {
        w_.executor->advance(jl::Millis(ms));
        settle();
    }
    static void answer(ProcessesFake &to, const std::string &text, int code = 0) { to.answer(to.calls.size() - 1, code, text); }
    void said(const ProcessesFake &from, const char *who) {
        const auto &spec = from.calls.back().spec;
        w_.say(std::string(who) + " runs " + joined(spec.arguments) + " env " + joined(spec.environment));
    }
    // Answers the loader's calls until it has none.
    void load(const std::string &rows = R"([{"id":"itk_0000000a","status":"resolved","root_path":"/Income/One"},)"
                                        R"({"id":"itk_0000000b","status":"proposed","root_path":"/Volumes/music/Two"}])") {
        for (int i = 0; i < 6; i++) {
            settle();
            if (w_.loads->calls.empty() || w_.loads->calls.back().ended) return;
            said(*w_.loads, "loader");
            const std::string word = w_.loads->word(w_.loads->calls.size() - 1);
            answer(*w_.loads, word == "version" ? version_
                              : word == "income" ? envelope(R"([{"name":"dump","path":"/Income","exists":true}])")
                                                 : envelope(rows));
        }
        settle();
    }
    Subject::Finished finished(const std::string &name) {
        return [this, name](const LoaderStatus &st) {
            w_.say(name + " finished: state " + std::to_string(static_cast<int>(st.state)) + (w_.executor->onMain() ? "" : " NOT ON MAIN"));
        };
    }
    void sayConfig(const std::string &name, bool ok, const CliConfig &c) {
        w_.say(name + ": " + (ok ? "yes " : "no ") + c.cliPath + " source " + std::to_string(static_cast<int>(c.cliSource)) + " reason '" +
               c.noCliReason + "' bun '" + c.bunPath + "' rules '" + c.rulesDir + "' version '" + c.cliVersion + "' commands " +
               std::to_string(c.cliListsCommands) + " env " + (c.baseEnvironment ? joined(*c.baseEnvironment) : "none"));
    }
    void sayInfo() {
        const Subject::Info i = s_.info();
        w_.say("info: running " + std::to_string(i.running) + " cli " + std::to_string(i.cliConfigured) + " '" + i.cli + "' reject " +
               std::to_string(i.confirmReject) + " gc " + std::to_string(i.confirmGc) + " " + joined(i.incomeFolders));
        w_.say("status: " + s_.statusLine() + " / state " + std::to_string(static_cast<int>(s_.status().state)));
    }
    void ask(const std::string &name) {
        sayInfo();
        CliConfig mutation, setup;
        std::string why;
        const bool can = s_.mutationConfig(mutation);
        sayConfig(name + " mutation", can, mutation);
        const bool canSet = s_.setupConfig(setup, why);
        sayConfig(name + " setup", canSet, setup);
        if (!canSet) w_.say("why: " + why);
    }
    void testCli() {
        s_.testCli([this](bool ok, const std::string &text) {
            w_.say(std::string("Test CLI ") + (ok ? "passed: " : "failed: ") + text + (w_.executor->onMain() ? "" : " NOT ON MAIN"));
        });
        w_.say("asked");
        settle();
    }
    void doctor() {
        s_.doctor([this](const Subject::Doctor &d) {
            std::string line = "doctor: error '" + d.error + "' not run '" + d.notRun + "'";
            for (const DoctorFinding &f : d.findings) line += "\n  " + f.key + " " + doctorStateWord(f.state) + ": " + f.detail;
            w_.say(line + (w_.executor->onMain() ? "" : " NOT ON MAIN"));
        });
        w_.say("asked");
        settle();
    }
    void change(const std::string &name, const std::function<void(IntakeSettings &)> &edit) {
        step(name);
        edit(w_.settings);
        s_.settingsChanged();
        load();
        sayInfo();
    }

    void beforeInit() {
        step("before on_init");
        ask("before");
        s_.reload(true, finished("reload"));
        s_.refresh(finished("refresh"));
        s_.reload(true, nullptr);
        s_.relink();
        testCli();
        doctor();
    }

    void start() {
        step("on_init");
        IntakeSettings &s = w_.settings;
        s.cliPath = "/opt/intake";
        s.rulesDir = "/Rules";
        s.logLevel = 2;
        s.decorStats = true;
        s.autoScan = false;
        s.watchFolders = {"/Extra", "/Income"};
        s.ignoredWatchFolders = {"relative/folder"};
        s.shareLinks = {"/Users/me/NAS"};
        s.ignoredShareLinks = {"NAS"};
        s.palette.tintNew = 0x11223344;
        s.tintProblems = {"tint_review: not a colour"};
        s_.onInit();
        ask("starting");
        load();
        ask("loaded");
    }

    void requests() {
        step("a changed sidecar");
        w_.streams->onEvents.back()({{"/Income/One/.intake.json", fsevent::kItemModified | fsevent::kItemIsFile, 200}});
        settle();
        after(3000);
        load();
        step("reload");
        w_.rootError = "E_MOVE";
        s_.reload(true, finished("reload"));
        s_.refresh(finished("refresh"));
        load();
        step("reload with a slow volume");
        w_.slowVolume = true;
        s_.reload(false, nullptr);
        load();
        step("refresh with a slow volume");
        w_.slowVolume = true;
        s_.refresh(nullptr);
        load();
        step("relink");
        s_.relink();
        settle();
        w_.links["/Users/me/NAS"] = "/Volumes/elsewhere";
        s_.relink();
        settle();
    }

    void volumes() {
        step("a volume comes");
        s_.volumesChanged();
        load();
        w_.links["/Users/me/NAS"] = "/Volumes/music";
        after(1999);
        w_.say("2 s");
        after(1);
        w_.links["/Users/me/NAS"] = "/Volumes/elsewhere";
        after(7999);
        w_.say("10 s");
        after(1);
        step("two volumes go");
        w_.mounts.pop_back();
        w_.slowVolume = false;
        s_.volumesChanged();
        after(1000);
        s_.volumesChanged();
        load();
        w_.links["/Users/me/NAS"] = "/Volumes/music";
        after(1000);
        w_.links["/Users/me/NAS"] = "/Volumes/elsewhere";
        after(1000);
        after(20000);
    }

    void settings() {
        change("nothing changed", [](IntakeSettings &) {});
        change("less to log", [](IntakeSettings &s) { s.logLevel = 0; });
        change("more to log", [](IntakeSettings &s) { s.logLevel = 2; });
        change("confirmations", [](IntakeSettings &s) { s.confirmReject = s.confirmGc = false; });
        change("hidden ones wait for the next start", [](IntakeSettings &s) { s.decorStats = false; s.logFile = true; });
        change("auto-scan on", [](IntakeSettings &s) { s.autoScan = true; });
        change("auto-scan off", [](IntakeSettings &s) { s.autoScan = false; });
        change("watched folders", [](IntakeSettings &s) { s.watchFolders = {"/Else"}; s.ignoredWatchFolders = {"x", "y"}; });
        change("share links", [](IntakeSettings &s) { s.shareLinks = {"/Users/me/NAS", "/Users/me/Other"}; s.ignoredShareLinks.clear(); });
        change("a colour", [](IntakeSettings &s) { s.palette.tintProposed = 0; });
        change("a malformed colour", [](IntakeSettings &s) { s.tintProblems = {"tint_new: not a colour", "tint_placed: not a colour"}; });
        change("another bun", [](IntakeSettings &s) { s.bunPath = "/opt/bun"; });
        change("other rules", [](IntakeSettings &s) { s.rulesDir = "/Rules2"; });
        change("another CLI", [](IntakeSettings &s) { s.cliPath = "/opt/other"; });
        change("no CLI", [](IntakeSettings &s) { s.cliPath.clear(); });
        change("the bundled CLI", [](IntakeSettings &s) { s.useBundledCli = true; });
        w_.bundledCheck = PathCheck::NotExecutable;
        change("one that can't run", [](IntakeSettings &) {});
        w_.bundledCheck = PathCheck::Ok;
        change("everything at once", [](IntakeSettings &s) {
            s.cliPath = "/opt/intake";
            s.watchFolders = {"/Extra"};
            s.ignoredShareLinks = {"NAS"};
            s.shareLinks = {"/Users/me/NAS"};
            s.palette = IntakePalette();
            s.tintProblems.clear();
            s.autoScan = true;
            s.logLevel = 1;
        });
        change("more to log again", [](IntakeSettings &s) { s.logLevel = 2; });
    }

    void checks() {
        const auto test = [this](const std::string &name, const std::string &reply, int code = 0) {
            step("Test CLI: " + name);
            testCli();
            said(*w_.checks, "check");
            answer(*w_.checks, reply, code);
            settle();
        };
        test("passes", version_);
        test("another schema", envelope(R"({"cli":"9.0.0","schema":2})"));
        test("partial", envelope(R"({"cli":"0.6.0","schema":1})", R"({"code":"E_PARSE","msg":"odd"})"), 1);
        test("an error", envelope("null", R"({"code":"E_NO_RULES","msg":"no rules"})"), 2);
        test("no JSON", "hello", 3);
        step("Test CLI: with what was just typed");
        w_.settings.cliPath = "/opt/other";
        testCli();
        load();
        said(*w_.checks, "check");
        answer(*w_.checks, version_);
        settle();
        step("Test CLI: a file that isn't there");
        w_.settings.cliPath = "/opt/none";
        testCli();
        load();
        step("doctor: a CLI that isn't there");
        doctor();
        w_.settings.cliPath = "/opt/intake";
        s_.settingsChanged();
        step("doctor: before the version is known");
        doctor();
        load();

        const auto check = [this](const std::string &name, const std::string &reply, int code = 0) {
            step("doctor: " + name);
            doctor();
            said(*w_.checks, "check");
            answer(*w_.checks, reply, code);
            settle();
        };
        const std::string found = envelope(R"({"python":{"path":"/usr/bin/python3","source":"path","version":"3.12.1","error":null},"beets":null,)"
                                           R"("mutagen":"1.47","scripts":{"shim":null,"tag_io":"/s/tag_io.py"},"shim_override":false,)"
                                           R"("tools":{"flac":"/bin/flac","unar":null},"discogs_token":"missing","discogs_token_file":"/t"})");
        check("findings", found);
        check("another shape", envelope("[]"));
        check("an error", envelope("null", R"({"code":"E_INTERNAL","msg":"broken"})"), 2);
        check("no JSON", "hello", 3);
        step("doctor: no end");
        doctor();
        jl::intake::ProcessResult killed;
        killed.end = ProcessEnd::Signaled;
        killed.termSignal = 15;
        killed.killedForTimeout = true;
        w_.checks->end(w_.checks->calls.size() - 1, killed);
        settle();
        change("the bundled CLI again", [](IntakeSettings &s) { s.cliPath.clear(); });
        check("findings of the bundled CLI", found);
        change("no CLI again", [](IntakeSettings &s) { s.useBundledCli = false; });
        step("doctor: no CLI");
        doctor();
        step("Test CLI: no CLI");
        testCli();
    }

    void setupAndInfo() {
        step("setup without a CLI in use");
        ask("bundled");
        w_.bundledCheck = PathCheck::NotExecutable;
        ask("can't run");
        w_.bundledThere = false;
        ask("missing");
        w_.bundledThere = true;
        w_.bundledCheck = PathCheck::Ok;
        change("an own CLI", [](IntakeSettings &s) { s.cliPath = "/opt/intake"; s.watchFolders = {"/Extra"}; });
        ask("own");
    }

    void end() {
        step("on_quit");
        s_.reload(false, finished("never"));
        settle();
        testCli();
        s_.volumesChanged();
        settle();
        s_.onQuit();
        w_.say("closed: loader " + std::to_string(w_.loads->closes) + ", checks " + std::to_string(w_.checks->closes));
        step("after on_quit");
        s_.volumesChanged();
        s_.settingsChanged();
        ask("after");
        s_.reload(true, finished("reload"));
        s_.refresh(finished("refresh"));
        s_.relink();
        s_.testCli([this](bool, const std::string &text) { w_.say("Test CLI: " + text); });
        doctor();
        step("late answers");
        for (ProcessesFake *p : {w_.loads.get(), w_.checks.get()}) {
            for (size_t i = 0; i < p->calls.size(); i++) {
                if (!p->calls[i].ended) p->answer(i, 0, version_);
            }
        }
        settle();
        after(20000);
    }
};

inline std::string text(const World &world) {
    std::string out;
    for (const std::string &line : world.seen) out += line + "\n";
    return out;
}

} // namespace scenario
