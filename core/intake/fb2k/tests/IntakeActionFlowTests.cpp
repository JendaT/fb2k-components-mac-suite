//
//  IntakeActionFlowTests.cpp
//  foo_jl_intake
//
//  The intake context menu in foobar2000 on Windows: from the rows a host
//  hands over to the calls, the questions, the playlists and the settings, and
//  quit. What each item does is in core/intake/tests.
//

#include "intake/IntakeActivityHub.h"
#include "intake/IntakeLog.h"
#include "intake/fb2k/IntakeActionFlow.h"
#include "intake/fb2k/IntakeDecoratorProvider.h"
#include "intake/fb2k/IntakeStatusProvider.h"
#include "intake/fb2k/IntakeSwap.h"
#include "intake/fb2k/tests/FakeSession.h"

namespace {

const std::string kTrack = "file://D:\\Income\\One\\01.flac", kOther = "file://D:\\Other\\x.flac", kPlaced = "file://Z:\\Library\\One\\01.flac";

struct Questions {
    std::shared_ptr<RejectForm> reject;
    std::shared_ptr<CollectionPicker> picker;
    std::shared_ptr<ExecuteForm> execute;
    std::shared_ptr<DeleteForm> remove;
    Answered answered;
    std::function<void(DeleteAnswer)> removeAnswered;
} g_asked;
std::shared_ptr<ProcessesFake> g_calls, g_reads;
std::string g_setup;

ActionFlowHost makeActions() {
    ActionFlowHost h;
    h.calls = g_calls = std::make_shared<ProcessesFake>(g_rest.main);
    h.reads = g_reads = std::make_shared<ProcessesFake>(g_rest.main);
    h.lane = g_rest.main->makeLane("calls", Priority::UserInitiated);
    h.cli.files = {[](const std::string &) { return true; }, [](const std::string &) { return true; }};
    h.cli.executor = g_rest.main;
    h.outputDirectory = "C:\\Cache";
    h.calendar = std::make_shared<Utc>();
    h.runFiles = &g_rest.runs;
    h.live = [](std::int64_t, const ProcessStartTime &) { return false; };
    h.writer = [](const std::string &, std::int64_t &, ProcessStartTime &) { return false; };
    h.watchExit = [](std::int64_t, const ProcessStartTime &, std::shared_ptr<Lane>, Task) { return std::unique_ptr<ExitWatch>(); };
    h.askReject = [](std::shared_ptr<RejectForm> form, Answered answered) {
        g_asked.reject = form;
        g_asked.answered = answered;
    };
    h.collectionQuestion = [] {
        return [](std::shared_ptr<CollectionPicker> picker, Answered answered) {
            g_asked.picker = picker;
            g_asked.answered = answered;
        };
    };
    h.executeQuestion = [] {
        return [](std::shared_ptr<ExecuteForm> form, Answered answered) {
            g_asked.execute = form;
            g_asked.answered = answered;
        };
    };
    h.deleteQuestion = [] {
        return [](std::shared_ptr<DeleteForm> form, std::function<void(DeleteAnswer)> answered) {
            g_asked.remove = form;
            g_asked.removeAnswered = answered;
        };
    };
    h.autoScan = []() -> AutoScanDriver & { return *g_rest.autoScan; };
    h.startSetup = [](const std::string &directory) { g_setup += "starts in " + directory + ";"; };
    h.stopSetup = [] { g_setup += "ends;"; };
    return h;
}

metadb_handle_list tracks(const Strings &paths) {
    metadb_handle_list out;
    for (const std::string &path : paths) out.add_item(path.empty() ? metadb_handle_ptr() : handle(path));
    return out;
}

Strings g_rows;
pfc::list_t<jl_context_action> g_menu;
std::string menuOf(const Strings &rows) {
    g_rows = rows;
    registered<jl_row_decorator_provider>().context_actions(tracks(rows), g_menu);
    std::string titles;
    for (t_size i = 0; i < g_menu.get_count(); i++) titles += "[" + std::string(g_menu[i].title.c_str()) + (g_menu[i].enabled ? "]" : " -]");
    return titles;
}
void choose(const std::string &title) {
    for (t_size i = 0; i < g_menu.get_count(); i++) {
        if (!std::string(g_menu[i].title.c_str()).starts_with(title)) continue;
        registered<jl_row_decorator_provider>().execute_context_action(g_menu[i].action_id, tracks(g_rows));
        return executor().runAll();
    }
    CHECK_EQ(std::string(), title, "no such item");
}
void click(const Strings &rows, const std::string &title) {
    menuOf(rows);
    choose(title);
}
void isNow(const std::string &status, const std::string &more = "") {
    g_rest.status = status;
    g_rest.more = more;
    serviceRefreshAfterCommand();
    load();
}
// The call that runs answers, then intake says what the album is.
void ends(const std::string &data, const std::string &status, const std::string &more = "") {
    CHECK(!g_calls->calls.empty() && !g_calls->calls.back().ended, "a call runs");
    if (g_calls->calls.empty() || g_calls->calls.back().ended) return;
    g_rest.status = status;
    g_rest.more = more;
    g_calls->answer(g_calls->calls.size() - 1, 0, R"({"ok":true,"data":)" + data + R"(,"errors":[]})");
    load();
}
bool runs(const std::string &word) { return !g_calls->calls.empty() && !g_calls->calls.back().ended && g_calls->word(g_calls->calls.size() - 1) == word; }

} // namespace

TEST(theMenu) {
    host();
    flowHost = [] {
        TagFlowHost h;
        h.runFiles = &g_rest.runs;
        h.outputDirectory = "C:\\Cache";
        h.sweepChoices = [](const std::string &) { return std::size_t(0); };
        return h;
    };
    Manager &playlists = service<Manager, playlist_manager>();
    playlists.all = {Playlist{"First", {kTrack, kOther, kTrack}}, Playlist{"Second", {kTrack}}};
    playlists.activeOne = 0;
    service<Database, metadb>();
    service<TagReader, metadb_io>();
    mounts = {{"D:\\", "disk", "NTFS", true}, {"Z:\\", "\\\\nas\\music", "smbfs", false}};
    disk = {{"D:\\Income\\One\\.intake.json", R"({"id":"itk_00000001","files":[{"path":"01.flac"}]})"}, {"Z:\\Library\\One\\01.flac", ""}};
    ownActionHost = makeActions;
    ownSessionHost = [] {
        SessionHost h = makeHost();
        h.errors = &actionErrors();
        h.startRunScan = [] { actionMenu().start(); };
        h.stopActions = [] { actionMenu().shutdown(); };
        return h;
    };
    FakeStore &store = *host().store;
    store.strings["foo_jl_intake.cli_path"] = "C:\\Intake\\intake.exe";
    store.ints["foo_jl_intake.log_level"] = 2;
    g_rest.status = "resolved";
    g_rest.commands = R"(,"reject")";

    g_context = "the start";
    initquit &session = registered<initquit>();
    session.on_init();
    CHECK_EQ(g_setup, "starts in C:\\Cache;", "the setup sheet's part");
    menuOf({kTrack});
    load();
    pass(Millis(1));

    g_context = "a call";
    CHECK_EQ(menuOf({kTrack, "", kOther}), "[Propose][Assign to other collection…][Approve -][Reject…][Execute placement… -][Swap to library paths -][Delete local copy… -][Refresh intake status]", "the album's items");
    const uint32_t old = g_menu[0].action_id;
    choose("Propose");
    CHECK(runs("propose") && g_calls->passes(g_calls->calls.size() - 1, "itk_00000001"), "runs");
    CHECK_EQ(g_calls->calls.back().spec.arguments.at(0), "C:\\Intake\\intake.exe", "the CLI of the settings");
    CHECK_EQ(menuOf({kTrack}), "[Propose -][Assign to other collection… -][Approve -][Reject… -][Execute placement… -][Swap to library paths -][Delete local copy… -][Refresh intake status]", "one at a time");
    CHECK_EQ(activityHub().model().runningCount(), 1u, "in the status bar");
    ends(R"([{"id":"itk_00000001","status":"proposed"}])", "resolved");
    const size_t calls = g_calls->calls.size();
    registered<jl_row_decorator_provider>().execute_context_action(old, tracks({kTrack}));
    executor().runAll();
    CHECK(g_calls->calls.size() == calls && inConsole("not from the latest intake menu"), "an older menu's item");

    g_context = "an error";
    click({kTrack}, "Propose");
    g_calls->answer(g_calls->calls.size() - 1, 1, R"({"ok":false,"data":[],"errors":[{"code":"E_BAD_STATUS","msg":"no","id":"itk_00000001"}]})");
    load();
    const auto view = providerCurrentView();
    CHECK(view && !view->snapshot().recordForId("itk_00000001")->lastError.empty(), "is the row's tooltip");

    g_context = "Reject";
    click({kTrack}, "Reject");
    CHECK(g_asked.reject != nullptr, "asks");
    g_asked.answered(false);
    executor().runAll();
    CHECK_EQ(g_calls->calls.size(), calls + 1, "cancelled");
    store.ints["foo_jl_intake.confirm_reject"] = 0;
    g_rest.settings();
    load();
    click({kTrack}, "Reject");
    CHECK(runs("reject"), "without a question");
    ends("[]", "resolved");

    g_context = "the picker";
    click({kTrack}, "Assign to other collection");
    CHECK(!g_reads->calls.empty() && g_reads->word(0) == "collections", "the collections are read by the other runner");
    g_reads->answer(0, 0, R"({"ok":true,"data":[{"collection":"[Dub]"},{"collection":"[Ambient]"}],"errors":[]})");
    executor().runAll();
    CHECK(g_asked.picker != nullptr, "asks");
    if (g_asked.picker) {
        g_asked.picker->type("[Dub]");
        g_asked.answered(true);
        executor().runAll();
    }
    CHECK(runs("assign") && store.strings["foo_jl_intake.recent_collections"].find("[Dub]") != std::string::npos, "assigned, and remembered");
    ends("[]", "resolved");
    if (runs("propose")) ends("[]", "resolved");

    g_context = "Execute";
    isNow("approved", R"(,"proposal":{"target_collection":"[Dub]","target_path":"Z:\\Library\\One"})");
    click({kTrack}, "Execute");
    CHECK(runs("execute") && g_calls->passes(g_calls->calls.size() - 1, "--dry-run"), "a dry run");
    ends(R"([{"id":"itk_00000001","target_path":"Z:\\Library\\One","files":[{"path":"01.flac"}]}])", "approved", g_rest.more);
    CHECK(g_asked.execute && g_asked.execute->boxes().swapOn && !g_asked.execute->boxes().deleteOn, "asks, with the swap ticked");
    const std::string kIsPlaced = R"(,"placed":{"verified":true,"target_path":"Z:\\Library\\One"})";
    if (g_asked.execute) {
        g_asked.execute->tickSwap(false);
        g_asked.answered(true);
        executor().runAll();
        CHECK(runs("execute") && !g_calls->passes(g_calls->calls.size() - 1, "--dry-run") && g_rest.runs.files.size() == 1, "the run and its file");
        CHECK(store.ints["foo_jl_intake.execute_swap_after"] == 0, "the tick is remembered");
        CHECK(playlists.all[0].tracks[0] == kTrack, "no swap yet");
        g_calls->spawn(g_calls->calls.size() - 1);
        executor().runAll();
        ends(R"([{"id":"itk_00000001","status":"placed"}])", "placed", kIsPlaced);
        CHECK(g_rest.runs.files.empty(), "its files go");
    }

    g_context = "Swap";
    isNow("placed", kIsPlaced);
    click({kTrack, kOther}, "Swap");
    CHECK(playlists.all[0].tracks == Strings({kPlaced, kOther, kPlaced}) && playlists.all[1].tracks[0] == kTrack, "in the active playlist alone");

    g_context = "Delete";
    const size_t before = g_calls->calls.size();
    click({kPlaced}, "Delete");
    if (runs("gc")) ends("[]", "placed", kIsPlaced);  // its own list
    CHECK(g_asked.remove && g_asked.remove->message().find("D:\\Income\\One\\01.flac") != std::string::npos, "asks, from a row of the library too");
    CHECK(g_asked.remove && g_asked.remove->offersSwap(), "and about the row in the other playlist");
    if (g_asked.remove) {
        g_asked.removeAnswered(DeleteAnswer::SwapThenDelete);
        executor().runAll();
        CHECK(playlists.all[1].tracks[0] == kPlaced, "swapped");
        CHECK(g_calls->calls.size() > before && runs("gc") && !g_calls->passes(g_calls->calls.size() - 1, "--dry-run"), "then deleted");
        ends("[]", "gc_done", kIsPlaced);
    }

    g_context = "Refresh";
    const size_t loads = g_rest.loads->calls.size();
    click({kTrack}, "Refresh");
    CHECK_EQ(g_rest.loads->word(loads), "version", "the CLI's version too");
    load();

    g_context = "quit";
    menuOf({kTrack});
    session.on_quit();
    CHECK(g_setup.ends_with(";ends;") && g_reads->closes == 1 && g_calls->closes == 0 && g_calls->cancels == 0, "the reads end, the calls that write don't");
    const size_t last = g_calls->calls.size();
    registered<jl_row_decorator_provider>().execute_context_action(g_menu[0].action_id, tracks({kTrack}));
    executor().runAll();
    CHECK(g_calls->calls.size() == last && menuOf({kTrack}).empty(), "no menu, and no click");
    std::string why;
    CHECK(!swapStart(0, swapIncomeRows(0, {"itk_00000001"}, *providerCurrentView(), nullptr), providerCurrentView(), nullptr, why), "no swap");
}
