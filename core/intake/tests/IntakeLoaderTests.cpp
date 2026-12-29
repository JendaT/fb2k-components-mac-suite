//
//  IntakeLoaderTests.cpp
//  foo_jl_intake
//
//  IntakeLoader with processes, a disk and a time of the test's own, in both
//  systems' paths: the calls of a load, what it publishes, watches and
//  reports, the retry after an unreadable sidecar, the time limit on the
//  disk, changed folders, new settings and the end. The Mac's
//  IntakeLoaderTests runs every other case against the mock CLI.
//

#include "intake/IntakeLoader.h"

#include "intake/IntakeLog.h"
#include "intake/tests/CliFilesFake.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using Texts = std::vector<std::string>;

namespace {

Texts g_log;

const std::string kVersion = "{\"cli\":\"0.6.0\",\"schema\":1,\"commands\":[\"status\",\"income\",\"version\"]}";

std::string quoted(const std::string &text) {
    std::string out = "\"";
    for (const char c : text) out += c == '\\' ? "\\\\" : std::string(1, c);
    return out + "\"";
}

std::string envelope(const std::string &data, const std::string &errors = "") {
    return "{\"ok\":" + std::string(errors.empty() ? "true" : "false") + ",\"data\":" + data + ",\"errors\":[" + errors + "]}";
}

struct Disk final : SidecarFileAccess {
    std::map<std::string, Texts> folders;
    std::map<std::string, std::string> files;
    Texts listed;
    std::function<void()> onCall;
    bool listDirectory(const std::string &directory, Texts &names, jl::Error &error) override {
        if (onCall) onCall();
        listed.push_back(directory);
        const auto it = folders.find(directory);
        if (it == folders.end()) return missing(error);
        names = it->second;
        return true;
    }
    bool readFile(const std::string &path, std::string &contents, jl::Error &error) override {
        if (onCall) onCall();
        const auto it = files.find(path);
        if (it == files.end()) return missing(error);
        contents = it->second;
        return true;
    }
    static bool missing(jl::Error &error) {
        error.kind = jl::ErrorKind::NotFound;
        return false;
    }
};

struct Load {
    const jl::path::Style style;
    const std::string root, income;
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<ProcessesFake> processes = std::make_shared<ProcessesFake>(executor);
    Disk disk;
    WatchEventId eventId = 100;
    std::vector<MountEntry> mounts;

    struct Published {
        std::shared_ptr<const IntakeView> view;
        bool invalidate;
        PublishReason reason;
    };
    std::vector<Published> published;
    std::vector<LoaderStatus> finished;
    std::vector<WatchHandover> handovers;
    std::unique_ptr<IntakeLoader> loader;

    explicit Load(jl::path::Style s) : style(s), root(s == kWindows ? "D:\\Music" : "/m"), income(in(root, "income")) {
        g_context = s == kWindows ? "windows" : "posix";
        g_log.clear();
        setLogBackend([](LogLevel, const char *line) { g_log.push_back(std::string(line).substr(9)); });
        setLogLevel(LogLevel::Info);
        LoaderSettings settings;
        settings.executor = executor;
        settings.processes = processes;
        settings.host.files = {[](const std::string &) { return false; }, [](const std::string &) { return true; }};
        settings.host.style = style;
        settings.now = [e = executor.get()] {
            return std::chrono::steady_clock::time_point(
                std::chrono::duration_cast<std::chrono::steady_clock::duration>(e->clock().awake()));
        };
        settings.files = &disk;
        settings.cli = cli("intake");
        settings.publish = [this](std::shared_ptr<const IntakeView> view, bool invalidate, PublishReason reason) {
            published.push_back({std::move(view), invalidate, reason});
        };
        settings.readMounts = [this] { return mounts; };
        settings.onLoadFinished = [this](const LoaderStatus &st) { finished.push_back(st); };
        settings.onWatchSet = [this](const WatchHandover &h) { handovers.push_back(h); };
        settings.currentEventId = [this] { return ++eventId; };
        loader = std::make_unique<IntakeLoader>(std::move(settings));
    }
    ~Load() {
        loader.reset();
        for (size_t i = 0; i < processes->calls.size(); i++) {
            if (!processes->calls[i].ended) processes->answer(i, 0, envelope("[]"));
        }
        run();
        setLogBackend(nullptr);
    }

    std::string in(const std::string &folder, const std::string &name) const { return jl::path::join(folder, name, style); }
    CliConfig cli(const std::string &name) const {
        CliConfig c;
        c.cliPath = in(root, name);
        c.baseEnvironment = Texts{};
        return c;
    }
    void run() { executor->runAll(); }
    void after(int ms) {
        executor->advance(jl::Millis(ms));
        run();
    }
    size_t calls() const { return processes->calls.size(); }
    std::string last() const { return processes->word(calls() - 1); }
    void answer(const std::string &text, int code = 0) {
        processes->answer(calls() - 1, code, text);
        run();
    }
    std::string row(const std::string &id, const std::string &folder) const {
        return "{\"id\":\"" + id + "\",\"status\":\"resolved\",\"root_path\":" + quoted(folder) + "}";
    }
    // Everything up to the `status` call.
    void toStatus(bool recheck = true) {
        loader->reload(recheck);
        run();
        if (last() == "version") answer(envelope(kVersion));
        if (last() == "income") {
            answer(envelope("[{\"name\":\"dump\",\"path\":" + quoted(income) + ",\"exists\":true}]"));
        }
        CHECK_EQ(last(), "status", "status comes last");
    }
    const IntakeRecord *recordFor(const std::string &path) {
        ViewScratch scratch;
        return published.empty() ? nullptr : published.back().view->recordFor(path, scratch);
    }
    std::string unreadable(const std::string &folder) const {
        return "{\"code\":\"E_PARSE\",\"msg\":\"unreadable sidecar\",\"path\":" + quoted(in(folder, ".intake.json")) + "}";
    }
};

bool logged(const std::string &part) {
    return std::ranges::any_of(g_log, [&](const std::string &line) { return line.find(part) != std::string::npos; });
}

} // anonymous namespace

static void testALoad(jl::path::Style style) {
    Load t(style);
    const std::string album = t.in(t.income, "Album"), other = t.in(t.root, "Elsewhere"), old = t.in(other, "Old");
    t.loader->reload(true);
    t.run();
    CHECK_EQ(t.last(), "version", "the version first");
    CHECK(t.processes->calls[0].spec.arguments[0] == t.in(t.root, "intake"), "with the CLI of the settings");
    CHECK_EQ(t.loader->status().state == LoaderState::Loading, true, "loading");
    t.answer(envelope(kVersion));
    CHECK_EQ(t.last(), "income", "then the income folders");
    t.answer(envelope("[{\"name\":\"dump\",\"path\":" + quoted(t.income) + ",\"exists\":true}]"));
    CHECK_EQ(t.last(), "status", "then the albums");
    t.executor->clock().advance(jl::Millis(1250));
    // The income folder itself as a root: a loose file at its top.
    t.answer(envelope("[" + t.row("itk_0000000a", album) + "," + t.row("itk_0000000b", old) + "," +
                      t.row("itk_0000000c", t.income) + "]"));

    CHECK_EQ(t.published.size(), 1u, "one view");
    CHECK(t.published.at(0).invalidate && t.published[0].reason == PublishReason::Load, "every row anew");
    const IntakeRecord *r = t.recordFor("file://" + t.in(album, "01.flac"));
    CHECK(r && r->id == "itk_0000000a", "a row finds its album");
    CHECK(t.recordFor(t.in(t.income, "loose.flac")) == nullptr, "a loose one finds none");
    CHECK(logged("root itk_0000000c is the income folder dump itself; ignored"), "and why");
    CHECK(logged("loaded 2 roots (CLI 0.6.0) in 1.25 s"), "the time by the clock given");
    CHECK_EQ(t.loader->statusLine(), "Ready \xC2\xB7 CLI 0.6.0 \xC2\xB7 2 roots", "the status line");
    CHECK(t.finished.size() == 1 && t.finished[0].rootFolders == (Texts{other, t.income}), "the albums' folders");
    CHECK(t.finished.at(0).autoScanIncomes.size() == 1 && t.finished[0].autoScanIncomes[0].fsPath == t.income, "the income for the auto-scan");
    CHECK(t.handovers.size() == 1 && t.handovers[0].paths == (Texts{other, t.income}), "the folders to watch");
    CHECK_EQ(t.handovers.at(0).sinceEventId, 101u, "from just before status");

    g_context += "-changes";
    // Two albums of one folder, each with a list of its files.
    const std::string shared = t.in(t.income, "Loose"), quiet = t.in(t.income, "Quiet");
    for (const std::string &folder : {shared, quiet}) {
        for (const std::string id : {"1", "2"}) {
            const std::string name = ".intake.itk_0000000" + std::string(folder == shared ? "d" : "e") + id + ".json";
            t.disk.folders[folder].push_back(name);
            t.disk.files[t.in(folder, name)] = "{\"files\":[{\"path\":\"CD1/" + id + ".flac\"}]}";
        }
    }
    const std::string rows = "[" + t.row("itk_0000000d1", shared) + "," + t.row("itk_0000000d2", shared) + "," +
                             t.row("itk_0000000e1", quiet) + "," + t.row("itk_0000000e2", quiet) + "]";
    t.toStatus(false);
    t.answer(envelope(rows));
    CHECK(t.disk.listed == (Texts{shared, quiet}), "both folders are listed");
    r = t.recordFor(t.in(t.in(shared, "CD1"), "2.flac"));
    CHECK(r && r->id == "itk_0000000d2", "a file finds the album that lists it");
    t.disk.listed.clear();
    t.loader->reloadForChanges({shared}, false);
    t.run();
    t.answer(envelope(rows));
    CHECK(t.disk.listed == Texts{shared}, "after a change only that folder is listed again");
    CHECK(!t.published.back().invalidate, "and no row changes");

    g_context += "-end";
    const size_t before = t.published.size();
    t.toStatus(false);
    t.loader->shutdown();
    CHECK(t.processes->closes == 1 && t.loader->statusLine() == "Stopped", "the calls are ended");
    t.answer(envelope("[]"));
    CHECK_EQ(t.published.size(), before, "nothing is published after the end");
}

TEST(aLoad) {
    testALoad(kPosix);
    testALoad(kWindows);
}

static void testUnreadableSidecar(jl::path::Style style) {
    Load t(style);
    const std::string album = t.in(t.income, "Album");
    t.toStatus();
    t.answer(envelope("[" + t.row("itk_0000000a", album) + "]"));
    t.toStatus(false);
    t.answer(envelope("[]", t.unreadable(album)), 1);
    CHECK(t.recordFor(t.in(album, "01.flac")) != nullptr, "a half-written sidecar keeps its album");
    CHECK(logged("kept the last record of 1 root(s); retrying in 1 s"), "said");
    const size_t calls = t.calls();
    t.after(999);
    CHECK_EQ(t.calls(), calls, "not yet");
    t.after(1);
    CHECK(t.calls() == calls + 1 && t.last() == "status", "one more after 1 s");
    t.answer(envelope("[]", t.unreadable(album)), 1);
    CHECK(logged("already a retry, waiting for the next change"), "a retry has none of its own");
    t.after(60000);
    CHECK_EQ(t.calls(), calls + 1, "so it stays at that");
}

// The retry lists the folder again, although no event named it.
static void testTheRetryLists(jl::path::Style style) {
    Load t(style);
    const std::string folder = t.in(t.income, "Loose");
    t.disk.folders[folder] = {};
    const std::string rows = t.row("itk_0000000a", folder) + "," + t.row("itk_0000000b", folder);
    t.toStatus();
    t.answer(envelope("[" + rows + "]"));
    t.disk.listed.clear();
    t.loader->reloadForChanges({}, false);
    t.run();
    t.answer(envelope("[" + rows + "]", t.unreadable(folder)), 1);
    CHECK(t.disk.listed.empty(), "nothing changed there as far as anybody knows");
    t.after(1000);
    t.answer(envelope("[" + rows + "]"));
    CHECK(t.disk.listed == Texts{folder}, "the retry looks");
}

// What is published again without a load, or by one that failed, still has every row.
static void testTheSameRowsAgain(jl::path::Style style) {
    Load t(style);
    const std::string album = t.in(t.income, "Album"), song = t.in(album, "01.flac");
    const auto tint = [&] {
        const IntakeRecord *r = t.recordFor(song);
        return r ? r->visual.bgTint : 0;
    };
    const std::string context = g_context;
    t.toStatus();
    t.answer(envelope("[" + t.row("itk_0000000a", album) + "]"));
    CHECK_EQ(tint(), IntakePalette().tintNew, "the colour");

    g_context = context + "-palette";
    IntakePalette palette;
    palette.tintPlaced = 0x11223344;
    t.loader->setPalette(palette);
    t.run();
    CHECK(t.published.size() == 2 && t.published.back().reason == PublishReason::Palette && !t.published.back().invalidate,
          "a colour no row has");
    palette.tintNew = 0x55667788;
    t.loader->setPalette(palette);
    t.run();
    CHECK(t.published.size() == 3 && t.published.back().invalidate, "one that a row has");
    CHECK_EQ(tint(), 0x55667788u, "the new colour");

    g_context = context + "-mounts";
    const bool windows = style == kWindows;
    t.mounts = {{windows ? "Z:\\" : "/Volumes/other", windows ? "\\\\nas\\other" : "//user@nas/other", "smbfs"}};
    t.loader->remount();
    t.run();
    CHECK(t.published.size() == 4 && t.published.back().reason == PublishReason::Remount && !t.published.back().invalidate,
          "a share without an album");
    CHECK_EQ(tint(), 0x55667788u, "the row is still found");

    g_context = context + "-gate";
    t.loader->reload(true);
    t.run();
    t.answer(envelope("{\"cli\":\"9.0.0\",\"schema\":2}"));
    CHECK(t.published.back().reason == PublishReason::Inert && t.published.back().view->isInert(), "a CLI it doesn't know");
    t.toStatus();
    const size_t before = t.published.size();
    t.answer(envelope("null", "{\"code\":\"E_BAD_RULES\",\"msg\":\"no rules\",\"path\":null}"), 2);
    CHECK(t.published.size() == before + 1 && t.published.back().reason == PublishReason::GatePassed &&
              t.published.back().invalidate && !t.published.back().view->isInert(),
          "a known one again, but no albums from it");
    CHECK_EQ(tint(), 0x55667788u, "the last ones are shown");
    CHECK(t.loader->status().state == LoaderState::Stale, "as old");
}

TEST(theSameRowsAgain) {
    testTheSameRowsAgain(kPosix);
    testTheSameRowsAgain(kWindows);
}

static void testRestartWatch(jl::path::Style style) {
    Load t(style);
    t.loader->restartWatch();
    t.run();
    CHECK(t.handovers.empty(), "nothing to restart yet");
    t.toStatus();
    t.answer(envelope("[" + t.row("itk_0000000a", t.in(t.income, "Album")) + "]"));
    CHECK(t.handovers.size() == 1 && !t.handovers[0].restart, "the first set is no restart");
    t.loader->reload(false);
    t.loader->restartWatch();
    t.run();
    CHECK(t.handovers.size() == 2 && t.handovers[1].restart && t.handovers[1].paths == t.handovers[0].paths, "the same folders");
    CHECK_EQ(t.handovers.at(1).sinceEventId, 102u, "from the reload's status");
    // While that load runs, the next one's status is still to come.
    t.loader->reload(false);
    t.loader->restartWatch();
    t.run();
    CHECK(t.handovers.size() == 3 && t.handovers[2].restart && t.handovers[2].sinceEventId == kWatchSinceNow, "from now");
}

TEST(restartWatch) {
    testRestartWatch(kPosix);
    testRestartWatch(kWindows);
}

// A placed album is found by its library copy, from its sidecar's list.
static void testTheLibraryIndex(jl::path::Style style) {
    Load t(style);
    const std::string album = t.in(t.income, "Album"), copy = t.in(t.in(t.root, "library"), "Album");
    const std::string rows = "[{\"id\":\"itk_0000000a\",\"status\":\"placed\",\"root_path\":" + quoted(album) +
                             ",\"placed\":{\"verified\":true,\"target_path\":" + quoted(copy) + "}}]";
    t.toStatus();
    t.answer(envelope(rows));
    ViewScratch scratch;
    const std::string row = t.in(t.in(copy, "CD1"), "1.flac");
    CHECK(t.published.back().view->libraryRecordFor(row, scratch) == nullptr, "not without a sidecar");
    CHECK(logged("library index: itk_0000000a left out: no sidecar for itk_0000000a in " + album), "said");
    t.disk.files[t.in(album, ".intake.json")] = "{\"id\":\"itk_0000000a\",\"files\":[{\"path\":\"CD1/1.flac\"}]}";
    t.toStatus(false);
    t.answer(envelope(rows));
    const IntakeRecord *r = t.published.back().view->libraryRecordFor(row, scratch);
    CHECK(r && r->id == "itk_0000000a", "its copy leads to it");
}

TEST(theLibraryIndex) {
    testTheLibraryIndex(kPosix);
    testTheLibraryIndex(kWindows);
}

TEST(anUnreadableSidecar) {
    testTheRetryLists(kPosix);
    testTheRetryLists(kWindows);

    testUnreadableSidecar(kPosix);
    testUnreadableSidecar(kWindows);
}

// Recorded as it is: new settings within the second before a retry leave the
// old timer in the new one's place. It finds other settings and does nothing,
// so the retry that the log promises never comes.
TEST(theRetryLostToNewSettings) {
    Load t(kPosix);
    const std::string album = "/m/income/Album";
    t.toStatus();
    t.answer(envelope("[]", t.unreadable(album)), 1);
    t.after(500);
    t.loader->reconfigure(t.cli("intake2"));
    t.run();
    t.answer(envelope(kVersion));
    t.answer(envelope("[]"));
    g_log.clear();
    t.answer(envelope("[]", t.unreadable(album)), 1);
    CHECK(logged("retrying in 1 s"), "promised");
    const size_t calls = t.calls();
    t.after(60000);
    CHECK_EQ(t.calls(), calls, "but not done");

    g_context = "the next one";
    t.toStatus(false);
    t.answer(envelope("[]", t.unreadable(album)), 1);
    const size_t next = t.calls();
    t.after(1000);
    CHECK_EQ(t.calls(), next + 1, "a later one works again");
}

TEST(newSettings) {
    Load t(kPosix);
    const std::string album = "/m/income/Album";
    t.toStatus();
    t.answer(envelope("[" + t.row("itk_0000000a", album) + "]"));
    t.toStatus(false);
    const size_t running = t.calls() - 1;
    t.loader->reconfigure(t.cli("intake2"));
    t.run();
    CHECK_EQ(t.processes->cancels, 1, "the running call is ended");
    CHECK(t.published.back().reason == PublishReason::Reconfigured && t.published.back().view->rendersNothing(), "the rows are cleared");
    CHECK_EQ(t.calls(), running + 1, "the next load waits for it");
    t.processes->answer(running, 0, envelope("[" + t.row("itk_0000000b", album) + "]"));
    t.run();
    CHECK(t.last() == "version" && t.processes->calls.back().spec.arguments[0] == "/m/intake2", "then the new CLI is asked");
    CHECK(t.recordFor(album + "/1.flac") == nullptr, "what the old one said is dropped");

    g_context = "none";
    t.loader->reconfigure(CliConfig());
    t.run();
    t.answer(envelope(kVersion));
    CHECK(t.finished.back().state == LoaderState::NotConfigured, "no CLI");
    CHECK(t.handovers.back().paths.empty(), "nothing to watch");
}

TEST(aDiskThatTakesTooLong) {
    Load t(kPosix);
    t.disk.onCall = [&] { t.executor->clock().advance(jl::Millis(10000)); };
    const std::string rows = "[" + t.row("itk_0000000a", "/m/income/A") + "," + t.row("itk_0000000b", "/m/income/A") + "," +
                             t.row("itk_0000000c", "/m/income/B") + "," + t.row("itk_0000000d", "/m/income/B") + "]";
    t.disk.folders = {{"/m/income/A", {}}, {"/m/income/B", {}}};
    t.toStatus();
    t.answer(envelope(rows));
    CHECK(t.disk.listed == Texts{"/m/income/A"}, "after 10 s no other folder is listed");
    CHECK(logged("member lists: stopped early (deadline); unanswered roots keep their previous membership"), "said");
    t.disk.onCall = nullptr;
    t.disk.listed.clear();
    t.loader->reloadForChanges({"/m/income/B"}, false);
    t.run();
    t.answer(envelope(rows));
    CHECK(t.disk.listed == (Texts{"/m/income/A", "/m/income/B"}), "the next load lists all of them");
}

// The share slept: nothing else asks again before the first good load.
static void testTheFirstLoadTimesOut(jl::path::Style style) {
    Load t(style);
    const std::string context = g_context, album = t.in(t.income, "Album");
    const auto timesOut = [&](bool abandoned = false) {
        t.processes->timeOut(t.calls() - 1, abandoned);
        t.run();
    };
    const auto errors = [] { return std::ranges::count_if(g_log, [](const std::string &l) { return l.starts_with("inactive: "); }); };
    t.toStatus();
    timesOut();
    CHECK(t.loader->status().state == LoaderState::Inert && t.loader->status().timedOut, "inactive");
    CHECK(logged("no answer yet; trying again in 15 s"), "said");
    size_t calls = t.calls();
    t.after(14999);
    CHECK_EQ(t.calls(), calls, "not yet");
    t.after(1);
    CHECK(t.calls() == calls + 1 && t.last() == "status", "asked again after 15 s");
    CHECK(t.published.back().view->isInert(), "inactive until it answers");
    timesOut();
    t.after(59999);
    CHECK_EQ(t.calls(), calls + 1, "longer the second time");
    t.after(1);
    CHECK_EQ(t.calls(), calls + 2, "60 s");
    for (size_t i = 3; i < 5; i++) {
        timesOut();
        t.after(299999);
        CHECK_EQ(t.calls(), calls + i - 1, "then 5 minutes");
        t.after(1);
        CHECK_EQ(t.calls(), calls + i, "each time");
    }
    CHECK_EQ(errors(), 1, "one Error line for all of them");
    t.answer(envelope("[" + t.row("itk_0000000a", album) + "]"));
    CHECK(t.loader->status().state == LoaderState::Ready && !t.loader->status().timedOut, "awake");
    CHECK(t.recordFor(t.in(album, "01.flac")) != nullptr && t.published.back().invalidate, "the rows show");
    CHECK(t.finished.back().state == LoaderState::Ready && t.finished.back().autoScanIncomes.size() == 1, "the auto-scan hears of it");
    calls = t.calls();
    t.after(900000);
    CHECK_EQ(t.calls(), calls, "no more of them");

    g_context = context + "-later";
    t.toStatus(false);
    timesOut();
    CHECK(t.loader->status().state == LoaderState::Stale && t.loader->status().timedOut, "after a good load the last one stays");
    calls = t.calls();
    t.after(900000);
    CHECK_EQ(t.calls(), calls, "and nothing is retried");
}

static void testWhatEndsTheRetry() {
    const auto timedOut = [](Load &t) {
        t.toStatus();
        t.processes->timeOut(t.calls() - 1);
        t.run();
    };
    {
        Load t(kPosix);
        g_context = "another load";
        timedOut(t);
        t.after(5000);
        t.toStatus(false);
        const size_t calls = t.calls();
        t.after(60000);
        CHECK_EQ(t.calls(), calls, "is the next try itself");
        t.answer(envelope("null", "{\"code\":\"E_BAD_RULES\",\"msg\":\"no rules\",\"path\":null}"), 2);
        t.after(900000);
        CHECK_EQ(t.calls(), calls, "another error is not retried");
    }
    {
        Load t(kPosix);
        g_context = "a load asked for meanwhile";
        t.toStatus();
        t.loader->reload(false);
        t.run();
        t.processes->timeOut(t.calls() - 1);
        t.run();
        const size_t calls = t.calls();
        CHECK(!logged("trying again"), "it runs at once");
        t.after(60000);
        CHECK_EQ(t.calls(), calls, "and alone");
    }
    {
        Load t(kPosix);
        g_context = "new settings";
        timedOut(t);
        t.loader->reconfigure(CliConfig());
        t.run();
        const size_t calls = t.calls();
        t.after(900000);
        CHECK_EQ(t.calls(), calls, "no CLI, no retry");
    }
    {
        Load t(kPosix);
        g_context = "the end";
        timedOut(t);
        t.loader->shutdown();
        const size_t calls = t.calls();
        t.after(900000);
        CHECK_EQ(t.calls(), calls, "no retry");
    }
    {
        Load t(kPosix);
        g_context = "a call that can't be killed";
        t.toStatus();
        t.processes->timeOut(t.calls() - 1, true);
        t.run();
        const size_t calls = t.calls();
        t.after(15000);
        t.after(60000);
        CHECK_EQ(t.calls(), calls, "none starts beside it");
        t.processes->abandonedEnds();
        t.after(300000);
        CHECK_EQ(t.calls(), calls + 1, "but when it has gone");
    }
}

TEST(theFirstLoadTimesOut) {
    testTheFirstLoadTimesOut(kPosix);
    testTheFirstLoadTimesOut(kWindows);
    testWhatEndsTheRetry();
}

static void testMountsAndIncomes(jl::path::Style style) {
    Load t(style);
    const auto incomes = [&](bool exists) {
        return envelope("[{\"name\":\"dump\",\"path\":" + quoted(t.income) + ",\"exists\":" + (exists ? "true" : "false") + "}]");
    };
    const auto shows = [&] {
        const std::vector<IncomeFolder> folders = t.loader->status().incomeFolders;
        return folders.size() == 1 && folders[0].exists;
    };
    t.loader->reload(true);
    t.run();
    t.answer(envelope(kVersion));
    t.answer(incomes(false));
    t.answer(envelope("[]"));
    CHECK(!shows(), "the share is not there yet");
    for (const bool there : {true, false}) {
        t.loader->remount();
        t.loader->reload(false);
        t.run();
        CHECK_EQ(t.last(), "income", "a volume came or went: the income folders are asked again, without version");
        t.answer(incomes(there));
        CHECK_EQ(t.last(), "status", "then the albums");
        t.answer(envelope("[]"));
        CHECK_EQ(shows(), there, "as it is now");
    }
    t.loader->reload(false);
    t.run();
    CHECK_EQ(t.last(), "status", "once for each change");
    t.answer(envelope("[]"));

    // During a load that is past its own income call.
    t.toStatus(false);
    t.loader->remount();
    t.loader->reload(false);
    t.answer(envelope("[]"));
    CHECK_EQ(t.last(), "income", "the load after it asks");
    t.answer(envelope("null", "{\"code\":\"E_NO_RULES\",\"msg\":\"none\",\"path\":null}"), 2);
    CHECK_EQ(t.last(), "status", "a failed one ends nothing");
    t.answer(envelope("[]"));
    t.loader->reload(false);
    t.run();
    CHECK_EQ(t.last(), "income", "but it is asked again");
    t.answer(incomes(true));
    t.answer(envelope("[]"));
    CHECK(shows(), "until it answers");
}

TEST(mountsAndIncomes) {
    testMountsAndIncomes(kPosix);
    testMountsAndIncomes(kWindows);
}
