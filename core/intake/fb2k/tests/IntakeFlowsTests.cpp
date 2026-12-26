//
//  IntakeFlowsTests.cpp
//  foo_jl_intake
//
//  The swap to library paths and the tag review flow in foobar2000 on
//  Windows: its playlists, what its lanes find on the disk, the tag write
//  from the lane to the re-read, a write of an earlier session, and quit.
//

#include "intake/IntakeActivityHub.h"
#include "intake/IntakeLog.h"
#include "intake/IntakePath.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "intake/fb2k/IntakeSwap.h"
#include "intake/fb2k/IntakeTagFlow.h"
#include "intake/fb2k/tests/FakeFoobar.h"
#include "intake/tests/ProcessesFake.h"
#include "intake/tests/RunFilesFake.h"
#include "intake/tests/Suite.h"
#include "intake/tests/TagWindowFake.h"

#include <SDK/metadb_info_container_impl.h>

using namespace jl;
using namespace jl::intake;

namespace {

const char *const kOne = "itk_00000001";
const char *const kTwo = "itk_00000002";

IntakeRecord record(const std::string &id, const std::string &path, const std::string &target) {
    IntakeRecord r;
    r.id = id;
    r.rootPath = path;
    normalizePath(path, r.rootKey, kWindows);
    r.status = target.empty() ? IntakeStatus::Proposed : IntakeStatus::Placed;
    r.statusText = intakeStatusName(r.status);
    r.hasPlaced = r.placedVerified = !target.empty();
    r.placedTargetPath = target;
    return r;
}

// "One" is placed on the share, "Two" is not placed yet.
std::shared_ptr<const IntakeView> view(IntakeStatus two = IntakeStatus::Proposed) {
    std::vector<IntakeRecord> records = {record(kOne, "D:\\Income\\One", "Z:\\Library\\One"), record(kTwo, "D:\\Income\\Two", "")};
    records[1].status = two;
    records[1].statusText = intakeStatusName(two);
    return IntakeView::make(IntakeSnapshot::build(records, MemberTable(), {}, kWindows), MountAliases::build(mounts, kWindows), {},
                            nullptr, kWindows);
}

std::vector<std::string> g_log;
bool logged(const std::string &part) {
    return std::ranges::any_of(g_log, [&](const std::string &line) { return line.find(part) != std::string::npos; });
}

Manager &playlists() { return service<Manager, playlist_manager>(); }
TagReader &reader() { return service<TagReader, metadb_io>(); }
Playback &playback() { return service<Playback, playback_control>(); }

GUID id(unsigned n) {
    GUID g = pfc::guid_null;
    g.Data1 = n;
    return g;
}

const std::string kIncome = "file://D:\\Income\\One\\01.flac", kPlaced = "file://Z:\\Library\\One\\01.flac";

TagFlowHost hostOfTheFlow();

// foobar2000 with two playlists, the first with a row twice and a file of the share.
void setUp() {
    host();
    flowHost = hostOfTheFlow;
    service<Database, metadb>();
    playback().playing.clear();
    setLogLevel(LogLevel::Debug);
    setLogBackend([](LogLevel, const char *line) { g_log.push_back(line); });
    g_log.clear();
    mounts = {{"Z:\\", "\\\\nas\\music", "smbfs", false}, {"D:\\", "disk", "NTFS", true}};
    gone.clear();
    disk = {{"D:\\Income\\One\\.intake.json", R"({"id":"itk_00000001","files":[{"path":"01.flac"},{"path":"02.flac"}]})"},
            {"Z:\\Library\\One\\01.flac", ""}};
    Manager &pm = playlists();
    pm.refuses = false;
    pm.undo.clear();
    pm.all = {Playlist{"First", {kIncome, "file://Z:\\Library\\Else\\01.flac", kIncome, "file://D:\\Income\\One\\02.flac"}, {}, id(1)},
              Playlist{"Second", {"file://D:\\Other\\x.flac", kIncome}, {}, id(2)}};
    reader().asked.clear();
}

SwapResult g_result;
int g_swaps = 0;
bool startSwap(std::string &why) {
    const auto shown = view();
    return swapStart(0, swapIncomeRows(0, {kOne}, *shown, nullptr), shown, [](const SwapResult &r) {
        g_result = r;
        g_swaps++;
    }, why);
}

// --- the flow ---

struct Rest {
    std::shared_ptr<ManualExecutor> main{std::shared_ptr<ManualExecutor>(), &executor()};
    std::shared_ptr<ProcessesFake> writes = std::make_shared<ProcessesFake>(main);
    std::shared_ptr<ProcessesFake> reads, lookups;  // of the last session
    std::shared_ptr<TagViewFake::Seen> window;
    int sessions = 0;
    RunFilesFake runs{"C:\\Cache\\"};
    std::uint64_t held = 0, next = 0;
    std::string notStartable;
    bool laneTaken = false;
    std::string errors;  // the tooltips set and cleared, in order
    int refreshes = 0;
    std::string swept;
    struct Watch final : ExitWatch {
        explicit Watch(int &n) : cancels(n) {}
        void cancel() override { cancels++; }
        int &cancels;
    };
    int watchesCancelled = 0;
    Task exited;
    std::shared_ptr<Lane> exitLane;
} g_rest;

ActionEntry item(IntakeAction action, const std::string &root, IntakeStatus status) {
    ActionEntry e;
    e.action = action;
    e.enabled = true;
    ActionRoot r;
    r.id = root;
    r.rootPath = root == kOne ? "D:\\Income\\One" : "D:\\Income\\Two";
    r.status = status;
    e.roots = {r};
    return e;
}

const char *const kReply = R"({"ok":true,"data":{"id":"itk_00000001","mode":"write","release_dir":"Z:\\Library\\One","applied":[{"field":"TITLE","path":"01.flac","before":["a"],"after":["b"]}],"skipped":[],"issues":[]},"errors":[]})";

// The window's fixture as another album.
std::string tagsOf(const char *which, const std::string &from, const std::string &to) {
    std::string out = tagReply(which);
    out.replace(out.find(from), from.size(), to);
    const std::string folder = "\"release_dir\":null";
    if (const size_t at = out.find(folder); at != std::string::npos) out.replace(at, folder.size(), R"("release_dir":"Z:\\Library\\One")");
    return out;
}

// A write an earlier session left.
LeftoverRun leftover(const std::string &stem) {
    LeftoverRun run;
    run.stem = stem;
    run.file.command = CliCommand::TagApply;
    run.file.pid = 77;
    run.file.ids = {kOne};
    run.file.releaseDir = "Z:\\Library\\One";
    run.file.label = "Some Artist";
    run.file.tagForm = TagWriteForm::Write;
    return run;
}

TagFlowHost hostOfTheFlow() {
    TagFlowHost h;
    h.whyNotStartable = [] { return g_rest.notStartable; };
    h.acquireLane = [] { return g_rest.laneTaken || g_rest.held ? 0 : (g_rest.held = ++g_rest.next); };
    h.releaseLane = [](std::uint64_t token) {
        CHECK(token != 0 && token == g_rest.held, "the lane it holds");
        g_rest.held = 0;
    };
    h.clearRootError = [](const std::string &root) { g_rest.errors += "-" + root + ";"; };
    h.setRootTooltip = [](const std::string &root, const std::string &, IntakeStatus baseline) {
        g_rest.errors += "+" + root + " " + intakeStatusName(baseline) + ";";
    };
    h.config = [](CliConfig &config) {
        config.cliPath = "C:\\Intake\\intake.exe";
        config.baseEnvironment = std::vector<std::string>{};
        config.cliVersion = "0.6.0";
        config.cliListsCommands = true;
        return true;
    };
    h.incomeFolders = [] { return std::vector<std::string>{"D:\\Income"}; };
    h.refresh = [] { g_rest.refreshes++; };
    h.outputDirectory = "C:\\Cache";
    h.writes = g_rest.writes;
    h.runFiles = &g_rest.runs;
    h.calendar = std::make_shared<FixedCalendar>();
    h.cli.files = {[](const std::string &) { return false; }, [](const std::string &) { return true; }};
    h.cli.executor = g_rest.main;
    h.watchExit = [](std::int64_t pid, const ProcessStartTime &, std::shared_ptr<Lane> lane, Task onExit) {
        CHECK_EQ(pid, 77, "the process of the run file");
        g_rest.exitLane = std::move(lane);
        g_rest.exited = std::move(onExit);
        return std::make_unique<Rest::Watch>(g_rest.watchesCancelled);
    };
    h.sweepChoices = [](const std::string &directory) {
        g_rest.swept = directory;
        return std::size_t(2);
    };
    h.session = [] {
        TagSessionServices s;
        g_rest.sessions++;
        s.reads = g_rest.reads = std::make_shared<ProcessesFake>(g_rest.main);
        s.lookups = g_rest.lookups = std::make_shared<ProcessesFake>(g_rest.main);
        s.choices.write = [](const std::string &, const std::string &, const std::string &, std::string &) { return true; };
        s.choices.remove = [](const std::string &) {};
        s.makeWindow = [] {
            auto w = TagWindow::create(g_rest.main, [] { return 0.0; });
            g_rest.window = watch(w);
            return w;
        };
        return s;
    };
    return h;
}

} // namespace

TEST(beforeTheFirstView) {
    g_context = "before the first view";
    setUp();
    playlists().all[1].tracks = {kPlaced};
    tagFlowFinishLeftover(leftover("tagwrite-0"), parseDetachedOutput(kReply));
    executor().runAll();
    CHECK(reader().asked.empty() && logged("the re-read waits for the first load"), "it waits");
    providerPublish(view(), false, false);
    tagFlowViewPublished(view());
    executor().runAll();
    CHECK(reader().asked.ends_with(" " + kPlaced), "then reads");
    reader().asked.clear();
    tagFlowViewPublished(view());
    executor().runAll();
    CHECK(reader().asked.empty(), "once");
}

TEST(rowsOfAlbums) {
    g_context = "rows of albums";
    setUp();
    size_t unchecked = 9;
    const auto rows = swapIncomeRows(0, {kOne}, *view(), nullptr, &unchecked);
    CHECK(rows.size() == 2 && unchecked == 0, "each track once");
    CHECK(rows.size() == 2 && rows[0].path == kIncome && rows[0].native == "D:\\Income\\One\\01.flac" && rows[0].rootId == kOne, "a row");
    metadb_handle_list chosen;
    chosen.add_item(handle(kIncome));
    chosen.add_item(metadb_handle_ptr());
    chosen.add_item(handle(std::string("file://D:\\Other\\x.flac")));
    chosen.add_item(handle(kIncome));
    CHECK_EQ(swapRowsFromHandles(chosen, {kOne}, *view(), nullptr).size(), 1u, "of a selection");
    CHECK(swapIncomeRows(0, {kTwo}, *view(), nullptr).empty() && swapIncomeRows(SIZE_MAX, {kOne}, *view(), nullptr).empty(), "none");

    const IncomeRowCensus c = incomeRowCensus({kOne}, *view(), playlistRefFor(1));
    CHECK(c.rows.size() == 2 && c.rows[0].entries == 3 && c.rows[1].entries == 1 && c.searched == 2, "every playlist's entries");
    CHECK(c.rows[0].rootId == kOne && c.rows[0].native == "D:\\Income\\One\\01.flac", "the album and the path");
    CHECK(c.total == 4 && c.inFirst == 1 && c.unchecked == 0, "their numbers");
    CHECK(c.playlists.size() == 2 && findPlaylist(c.playlists[0]) == 1 && findPlaylist(c.playlists[1]) == 0, "the asked one first");

    const PlaylistRef second = playlistRefFor(1);
    std::swap(playlists().all[0], playlists().all[1]);
    CHECK_EQ(findPlaylist(second), 0u, "found again by its id");
    playlists().all.erase(playlists().all.begin());
    CHECK(findPlaylist(second) == SIZE_MAX && findPlaylist(playlistRefFor(7)) == SIZE_MAX, "or gone");
    playlists().withIds = false;
    CHECK_EQ(findPlaylist(playlistRefFor(0)), 0u, "by its place where playlists have no id");
    playlists().withIds = true;
}

TEST(swap) {
    g_context = "swap";
    setUp();
    std::string why;
    CHECK(startSwap(why) && swapRunning(), "starts");
    CHECK(!startSwap(why) && why == "another swap is still running", "one at a time");
    CHECK_EQ(activityHub().model().runningCount(), 1u, "in the status bar");
    // The playlists change before the lane is done.
    std::swap(playlists().all[0], playlists().all[1]);
    Strings &rows = playlists().all[1].tracks;
    rows.insert(rows.begin(), "file://D:\\Other\\new.flac");
    executor().runAll();
    CHECK(rows == Strings({"file://D:\\Other\\new.flac", kPlaced, "file://Z:\\Library\\Else\\01.flac", kPlaced, "file://D:\\Income\\One\\02.flac"}),
          "both rows, where they are now");
    CHECK_EQ(playlists().all[0].tracks[1], kIncome, "no other playlist");
    CHECK(playlists().undo == "First" && g_swaps == 1 && !swapRunning(), "one undo step, one answer");
    CHECK_EQ(g_result.line, "swap: 2 row(s) swapped to library paths, 1 skipped (1 library file missing)", "the line");
    CHECK(reader().asked.ends_with(" " + kPlaced) && std::ranges::count(reader().asked, ' ') == 1, "its tags are read, once");
    CHECK(activityHub().model().runningCount() == 0, "the status bar");

    g_context = "refused";
    setUp();
    playlists().all[0].lock = playlist_lock::filter_replace;
    CHECK(startSwap(why), "starts");
    executor().runAll();
    CHECK(g_result.tally.skippedFor(SwapSkip::PlaylistLocked) == 1 && g_result.tally.swapped == 0 && playlists().undo.empty(), "a locked playlist");
    setUp();
    CHECK(startSwap(why), "starts");
    playlists().all.erase(playlists().all.begin());
    executor().runAll();
    CHECK_EQ(g_result.tally.skippedFor(SwapSkip::PlaylistGone), 1u, "one that was closed");
    setUp();
    CHECK(startSwap(why), "starts");
    playlists().refuses = true;
    executor().runAll();
    CHECK_EQ(g_result.tally.skippedFor(SwapSkip::ReplaceRefused), 2u, "foobar2000 refuses");
    setUp();
    CHECK(startSwap(why), "starts");
    playlists().all[0].tracks = {"file://D:\\Other\\x.flac"};
    executor().runAll();
    CHECK_EQ(g_result.tally.skippedFor(SwapSkip::RowGone), 1u, "a row that left");
    CHECK(!swapStart(0, {}, view(), nullptr, why) && !swapStart(9, swapIncomeRows(0, {kOne}, *view(), nullptr), view(), nullptr, why), "nothing to do");
}

// Swap as Delete and an execute run's follow-up do it: by playlists counted before.
TEST(swapByPlaylist) {
    g_context = "swap by playlist";
    setUp();
    const IncomeSwapHost swap = incomeSwapHost();
    CHECK(findPlaylist(swap.activePlaylist()) == SIZE_MAX, "no playlist is active");
    playlists().activeOne = 1;
    const PlaylistRef second = swap.activePlaylist();
    playlists().activeOne = pfc_infinite;
    CHECK(findPlaylist(second) == 1 && swap.census({kOne}, *view(), second).inFirst == 1, "the active one, counted first");

    int ended = 0;
    std::string why;
    const auto start = [&](const PlaylistRef &playlist, const char *root) { return swap.swap(playlist, {root}, view(), [&] { ended++; }, why); };
    CHECK(start(second, kTwo) == SwapStart::NoRows && start(PlaylistRef(), kOne) == SwapStart::NoRows, "nothing to swap");
    std::swap(playlists().all[0], playlists().all[1]);
    CHECK(start(second, kOne) == SwapStart::Started && ended == 0, "starts, where the playlist is now");
    CHECK(start(second, kOne) == SwapStart::Refused && !why.empty(), "one at a time");
    executor().runAll();
    CHECK(ended == 1 && playlists().all[0].tracks[1] == kPlaced && playlists().all[1].tracks[0] == kIncome, "its rows alone");
    playlists().all.erase(playlists().all.begin());
    CHECK(start(second, kOne) == SwapStart::NoRows, "a playlist that was closed");
}

TEST(placedFiles) {
    g_context = "placed files";
    setUp();
    std::vector<PlacedFilesReply> replies;
    swapReadPlacedFiles({record(kOne, "D:\\Income\\One", "Z:\\Library\\One")}, [&](std::vector<PlacedFilesReply> r) { replies = std::move(r); });
    CHECK(replies.empty(), "not at once");
    executor().runAll();
    CHECK(replies.size() == 1 && replies[0].ok && replies[0].files.files.size() == 2, "the sidecar's files");
}

TEST(tagWrite) {
    g_context = "tag write";
    setUp();
    providerPublish(view(), false, false);
    tagFlowInit("C:\\Cache");
    executor().runAll();
    CHECK(g_rest.swept == "C:\\Cache" && logged("removed 2 leftover choices file(s)"), "old choices files go");

    const ActionEntry edit = item(IntakeAction::EditLibraryTags, kOne, IntakeStatus::Placed);
    CHECK_EQ(tagFlowOpen(edit), "opened itk_00000001", "opens");
    executor().runAll();
    CHECK(g_rest.reads->calls.size() == 1 && g_rest.window->fronts == 1, "reads");
    CHECK_EQ(tagFlowOpen(edit), "the window is open already", "the same album again");
    CHECK(g_rest.window->fronts == 2 && g_rest.sessions == 1, "to the front");
    CHECK_EQ(tagFlowOpen(item(IntakeAction::ReviewTags, kTwo, IntakeStatus::Proposed)), "not run: the tag window is busy with another album", "another while it reads");

    g_rest.refreshes = 0;
    g_rest.errors.clear();
    const auto window = g_rest.window->window.lock();
    g_rest.reads->answer(0, 0, tagsOf("library", kTwo, kOne));
    executor().runAll();
    g_rest.notStartable = "scanning";
    window->events.undo("u_000000000001");
    CHECK(g_rest.writes->calls.empty() && g_rest.held == 0 && window->notice() && window->notice()->text.find("scanning") != std::string::npos, "refused, with a line");
    g_rest.notStartable.clear();
    window->events.undo("u_000000000001");
    executor().runAll();
    CHECK(g_rest.held != 0 && g_rest.writes->calls.size() == 1 && g_rest.runs.files.size() == 1, "the lane, the run file, the call");
    CHECK(g_rest.writes->passes(0, "tag-apply") && logged("tag-apply: "), "a tag-apply");
    CHECK_EQ(activityHub().model().runningCount(), 1u, "in the status bar");
    g_rest.writes->spawn(0, 4321);
    executor().runAll();
    CHECK_EQ(tagFlowStuckPid(), 0, "not stuck");
    executor().advance(std::chrono::minutes(30));
    executor().runAll();
    CHECK(tagFlowStuckPid() == 4321, "after 30 min it is");
    g_rest.writes->answer(0, 0, kReply);
    executor().runAll();
    CHECK(g_rest.held == 0 && g_rest.runs.files.empty() && tagFlowStuckPid() == 0, "all given back");
    CHECK(g_rest.refreshes == 1 && g_rest.errors.find("-itk_00000001;") == 0, "the status again, and no tooltip");
    CHECK(reader().asked.ends_with(" " + kPlaced) && std::ranges::count(reader().asked, ' ') == 1, "the written file is read again");

    // One that plays is asked about, and stopped.
    playback().playing = "file://Z:\\Library\\One\\01.wav";
    window->events.undo("u_000000000001");
    CHECK(g_rest.window->prompts.size() == 1 && playback().stops == 0 && g_rest.held == 0, "Cancel: nothing");
    g_rest.window->answer = 0;
    window->events.undo("u_000000000001");
    executor().runAll();
    CHECK(playback().stops == 1 && playback().playing.empty(), "stopped");
    CHECK(g_rest.writes->calls.size() == 2, "a second write");
    g_rest.writes->end(1, jl::intake::ProcessResult());
    executor().runAll();
    CHECK(g_rest.held == 0 && g_rest.runs.files.empty(), "that failed to start");
    window->closeWithoutAsking();
}

TEST(leftovers) {
    g_context = "leftovers";
    setUp();
    g_rest.errors.clear();
    playlists().all[0].tracks.clear();
    playlists().all[1].tracks = {kPlaced, "file://Z:\\Library\\Else\\01.flac"};
    LeftoverRun run = leftover("tagwrite-1");
    tagFlowAdopt(run);
    CHECK(g_rest.held != 0 && activityHub().model().runningCount() == 1, "adopted: the lane");
    tagFlowAdopt(leftover("tagwrite-2"));
    CHECK(logged("a second running tag write was found (tagwrite-2)"), "never two");
    g_rest.runs.put("tagwrite-1.json", kReply);
    g_rest.runs.put("tagwrite-1.run", "x");
    g_rest.exitLane->post(g_rest.exited);
    executor().runAll();
    CHECK(g_rest.held == 0 && g_rest.runs.files.empty() && g_rest.watchesCancelled == 1, "ended by itself");
    CHECK_EQ(g_rest.errors, "-itk_00000001;-itk_00000001;", "like an own one");

    CHECK(reader().asked.ends_with(" " + kPlaced) && std::ranges::count(reader().asked, ' ') == 1, "the written file is read again");

    // Ended while foobar2000 was off.
    reader().asked.clear();
    tagFlowFinishLeftover(run, parseDetachedOutput(kReply));
    CHECK(reader().asked.ends_with(" " + kPlaced), "that one's too");
    executor().runAll();
    CHECK(logged("a tag write from an earlier session has ended (pid 77, Some Artist)"), "said");
    CHECK(activityHub().model().runningCount() == 0 && g_rest.held == 0, "nothing runs");

    // In no playlist: read when they use its drive, else it would be a new track to foobar2000.
    for (const std::string &other : {"file://Z:\\Library\\Else\\01.flac", "file://D:\\Other\\x.flac"}) {
        reader().asked.clear();
        playlists().all[1].tracks = {other};
        tagFlowFinishLeftover(run, parseDetachedOutput(kReply));
        CHECK_EQ(reader().asked.ends_with(" " + kPlaced), other.starts_with("file://Z:"), "by the drives in use");
    }
    executor().runAll();
}

TEST(accentedFolders) {
    g_context = "accented folders";
    setUp();
    playlists().all[0].tracks.clear();
    playlists().all[1].tracks = {"file://Z:\\Library\\Else\\01.flac"};
    const std::string decomposed = "Cafe\u0301", precomposed = "Caf\u00E9";
    const auto file = [](const std::string &folder) { return "file://Z:\\Library\\" + folder + "\\01.flac"; };
    // What is read again when the CLI spells the folder so.
    const auto read = [](const std::string &folder) {
        std::string json = kReply;
        json.replace(json.find("One"), 3, folder);
        reader().asked.clear();
        tagFlowFinishLeftover(leftover("tagwrite-4"), parseDetachedOutput(json));
        const size_t flags = reader().asked.find(' ');
        return flags == std::string::npos ? std::string() : reader().asked.substr(flags + 1);
    };
    CHECK_EQ(read(decomposed), file(decomposed), "the CLI's own bytes");
    CHECK_EQ(read(precomposed), file(precomposed), "in either form");
    const auto disk = handleImpl(make_playable_location(file(decomposed).c_str(), 0));
    disk->info = new service_impl_t<metadb_info_container_const_impl>();
    CHECK_EQ(read(precomposed), file(decomposed), "the form foobar2000 knows instead");
    CHECK_EQ(read(decomposed), file(decomposed), "once");
    const auto twin = handleImpl(make_playable_location(file(precomposed).c_str(), 0));
    twin->info = disk->info;
    CHECK_EQ(read(precomposed), file(decomposed) + " " + file(precomposed), "both when it knows both");
    disk->info.release();
    twin->info.release();
    executor().runAll();
}

TEST(findRecord) {
    g_context = "find record";
    setUp();
    ActionEntry e;
    e.action = IntakeAction::FindIntakeRecord;
    CHECK_EQ(tagFlowOpen(e), "not run: the item is disabled", "off");
    e.enabled = true;
    CHECK_EQ(tagFlowOpen(e), "not run: no folder", "nothing to look for");
    e.folder = "D:\\Income\\One";
    CHECK(tagFlowOpen(e).find("not run: ") == 0, "not in an income folder");
    e.folder = "Z:\\Library\\One";
    CHECK_EQ(tagFlowOpen(e), "looking up Z:\\Library\\One", "a library album");
    executor().runAll();
    const auto window = g_rest.window->window.lock();
    CHECK_EQ(window->header().title, "Find intake record: One", "by its name");
    CHECK(g_rest.reads->passes(0, "--release-dir") && g_rest.reads->passes(0, "Z:\\Library\\One"), "the call");
    window->closeWithoutAsking();
    executor().runAll();
}

TEST(statusOfTheWindow) {
    g_context = "status";
    setUp();
    CHECK_EQ(tagFlowOpen(item(IntakeAction::ReviewTags, kTwo, IntakeStatus::Proposed)), "opened itk_00000002", "opens");
    executor().runAll();
    const auto window = g_rest.window->window.lock();
    g_rest.reads->answer(0, 0, tagsOf("income", kOne, kTwo));
    executor().runAll();
    CHECK(window->hasRelease() && window->controls().allBetter.enabled == false, "the album, the lookup still runs");
    tagFlowViewPublished(view(IntakeStatus::Placing));
    CHECK(window->controls().apply.tip.find("placing") == std::string::npos, "not at once");
    executor().runAll();
    CHECK(!window->controls().apply.enabled && window->controls().apply.tip.find("placing") != std::string::npos, "the window learns it");
}

TEST(theEnd) {
    g_context = "the end";
    setUp();
    const auto window = g_rest.window->window.lock();
    const int swaps = g_swaps;
    std::string why;
    CHECK(startSwap(why), "a swap runs");
    tagFlowAdopt(leftover("tagwrite-3"));
    const int cancelled = g_rest.watchesCancelled;
    tagFlowShutdown();
    swapShutdown();
    CHECK(window->closed() && g_rest.reads->closes > 0 && g_rest.watchesCancelled == cancelled + 1, "closed, the write goes on");
    executor().runAll();
    CHECK(g_swaps == swaps && playlists().all[0].tracks[0] == kIncome, "a late swap changes nothing");
    CHECK(!startSwap(why) && why == "intake is not running", "no other");
    CHECK_EQ(tagFlowOpen(item(IntakeAction::ReviewTags, kTwo, IntakeStatus::Proposed)), "not run: intake is not running", "nor a window");
    setLogBackend(nullptr);
}
