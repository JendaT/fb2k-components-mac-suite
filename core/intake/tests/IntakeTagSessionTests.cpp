//
//  IntakeTagSessionTests.cpp
//  foo_jl_intake_mac
//
//  The tag review session with a CLI whose calls the test ends itself and a
//  window without controls. The Mac's suite of the same name runs the whole
//  flow against the mock CLI; these are the rules that say which call comes
//  when, what a reply may still change, and what is off meanwhile.
//
#include "ProcessesFake.h"
#include "Suite.h"
#include "TagWindowFake.h"

#include "intake/IntakeTagSession.h"

using namespace jl;
using namespace jl::intake;

namespace {

const char *const kId = "itk_00000001";

std::string changed(std::string text, const std::string &from, const std::string &to) {
    CHECK(text.find(from) != std::string::npos, "the text to replace");
    return text.replace(text.find(from), from.size(), to);
}

// The same album, placed: a library album without issues.
std::string placedReply() {
    return changed(changed(tagReply("library"), "\"itk_00000002\"", "\"itk_00000001\""),
                   "\"recovery_pending\",\"write_in_progress\"", "");
}

std::string reply() { return tagReply("income"); }

std::string refused(const std::string &code) {
    return "{\"ok\":false,\"data\":null,\"errors\":[{\"code\":\"" + code + "\",\"msg\":\"why\"}]}";
}

struct Rig {
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<ProcessesFake> reads = std::make_shared<ProcessesFake>(executor);
    std::shared_ptr<ProcessesFake> lookups = std::make_shared<ProcessesFake>(executor);
    std::shared_ptr<TagViewFake::Seen> view;
    std::shared_ptr<TagSession> session;
    std::map<std::string, std::string> files;  // the choices files there are
    std::string noConfig, noFile, laneBusy;    // why not
    bool playing = false;
    char separator = '/';
    int stops = 0, closes = 0;
    std::vector<TagWriteJob> jobs;
    std::function<bool(const TagWriteOutcome &)> ended;  // of the last write
    std::vector<std::string> rootErrors;

    explicit Rig(path::Style style = kPosix) {
        const bool windows = style == kWindows;
        if (windows) separator = '\\';
        TagSessionServices s;
        s.executor = executor;
        s.lane = executor->makeLane("tags", Priority::UserInitiated);
        s.reads = reads;
        s.lookups = lookups;
        s.cli.files = {[](const std::string &) { return false; }, [](const std::string &) { return true; }};
        s.cli.executor = executor;
        s.cli.style = style;
        s.now = [this] { return std::chrono::duration<double>(executor->clock().awake()).count(); };
        s.choices.write = [this](const std::string &dir, const std::string &name, const std::string &json, std::string &why) {
            why = noFile;
            if (noFile.empty()) files[dir + separator + name] = json;
            return noFile.empty();
        };
        s.choices.remove = [this](const std::string &file) { CHECK(files.erase(file) == 1, "removes one that is there"); };
        s.choices.processId = 7;
        s.makeWindow = [this] {
            auto w = TagWindow::create(executor, [] { return 0.0; });
            view = watch(w);
            return w;
        };
        TagSessionHost h;
        h.config = [this, windows](CliConfig &config, std::string &why) {
            config.cliPath = windows ? "C:\\Intake\\intake.exe" : "/opt/intake";
            config.baseEnvironment = std::vector<std::string>{};
            config.cliVersion = "0.6.0";
            config.cliListsCommands = true;
            why = noConfig;
            return noConfig.empty();
        };
        h.idListed = [](const std::string &) { return true; };
        h.outputDirectory = windows ? "C:\\Cache" : "/cache";
        h.startWrite = [this](const TagWriteJob &job, std::function<bool(const TagWriteOutcome &)> done) {
            if (!laneBusy.empty()) return laneBusy;
            jobs.push_back(job);
            ended = std::move(done);
            return std::string();
        };
        h.playing = [this](const TagWriteJob &) { return playing; };
        h.stopPlayback = [this] { stops++; };
        h.rootError = [this](const std::string &id, const std::string &text) { rootErrors.push_back(id + ": " + text); };
        session = TagSession::create(std::move(s), std::move(h));
        session->onClosed = [this](TagSession &) { closes++; };
    }

    void open(const char *status = "proposed") {
        TagSessionTarget t;
        t.id = kId;
        t.label = "Some Artist – One";
        t.status = status;
        session->open(t);
        executor->runAll();
    }
    void answer(ProcessesFake &on, const std::string &json, int code = 0) {
        on.answer(on.calls.size() - 1, code, json);
        executor->runAll();
    }
    // Opened, both replies in.
    void opened() {
        open();
        answer(*reads, reply());
        answer(*lookups, reply());
    }
    void press(TagRequest r) {
        session->window().press(r);
        executor->runAll();
    }
    bool endWrite(const std::string &json, int code = 0) {
        const bool taken = ended(tagWriteOutcome(jobs.back().form, parseEnvelope(json, code), jobs.back().label));
        executor->runAll();
        return taken;
    }
    void pickArtist() {
        TagWindow &w = session->window();
        CHECK(w.pick(*w.rowAt(tagRowKey("", "ALBUMARTIST")), TagColumn::Mb), "a pick");
    }
    std::string line() const { return session->window().notice() ? session->window().notice()->text : ""; }
    TagRequest button() const {
        return session->window().notice() ? session->window().notice()->buttonRequest : TagRequest::None;
    }
    TagControlStates controls() const { return session->window().controls(); }
};

const char *const kStored = "{\"ok\":true,\"data\":{\"id\":\"itk_00000001\",\"release_dir\":null,\"mode\":\"store\","
                            "\"applied\":[],\"skipped\":[],\"issues\":[]},\"errors\":[]}";

} // namespace

TEST(opening) {
    g_context = "opening";
    Rig rig;
    rig.open();
    CHECK_EQ(rig.session->window().header().title, "Review tags: Some Artist – One", "the title before the reply");
    CHECK_EQ(rig.view->fronts, 1, "in front");
    CHECK(rig.reads->calls.size() == 1 && rig.reads->word(0) == "tags" && rig.reads->passes(0, "--offline"), "tags --offline");
    CHECK(rig.reads->calls[0].spec.limits.budgetSeconds == 300, "killed after 5 min");
    CHECK(rig.session->busy() && !rig.session->window().progress().stoppable, "reading, no Stop");
    CHECK_EQ(rig.controls().allBetter.tip, "Reading the files", "what waits for it");
    rig.executor->advance(std::chrono::seconds(59));
    CHECK(rig.session->window().progress().note.empty(), "nothing yet at 59 s");
    rig.executor->advance(std::chrono::seconds(1));
    CHECK_EQ(rig.session->window().progress().note, kTagSlowReadNote, "the line at 60 s");
    rig.answer(*rig.reads, reply());
    CHECK(rig.session->window().hasRelease() && rig.lookups->calls.size() == 1, "the reply, then the lookup");
    CHECK(rig.lookups->word(0) == "tags" && !rig.lookups->passes(0, "--offline"), "which is not offline");
    CHECK(rig.session->window().progress().stoppable && rig.session->window().progress().note.empty(), "with Stop");
    CHECK_EQ(rig.controls().allBetter.tip, "Waiting for the MusicBrainz and Discogs lookup", "Pick all better waits");
    rig.pickArtist();
    rig.answer(*rig.lookups, reply());
    CHECK(rig.session->window().model().pick("", "ALBUMARTIST") != nullptr, "a pick made meanwhile stays");
    CHECK(!rig.session->readRunning() && !rig.session->window().progress().shown && rig.controls().allBetter.enabled, "idle");
    CHECK(rig.session->busy(), "but busy with a pick");
}

TEST(stopping) {
    g_context = "stopping";
    Rig rig;
    rig.open();
    rig.answer(*rig.reads, reply());
    rig.press(TagRequest::Stop);
    CHECK(rig.lookups->cancels > 0 && rig.reads->cancels == 0, "the lookup only");
    CHECK(rig.line() == kTagStoppedNote && !rig.session->readRunning(), "Stopped, at once");
    rig.answer(*rig.lookups, changed(reply(), "\"One (2026)\"", "\"Late\""));
    CHECK(rig.session->window().model().release().album[0].candidates[0].value == TagValue({"One (2026)"}), "a late reply is dropped");

    Rig early;
    TagSessionTarget t;
    t.id = kId;
    early.session->open(t);
    early.session->window().closeWithoutAsking();
    early.executor->runAll();
    CHECK(early.reads->calls.empty() && early.closes == 1 && early.reads->closes > 0 && early.lookups->closes > 0,
          "closed before the lane came to it: never starts");
}

TEST(refusals) {
    g_context = "refusals";
    Rig rig;
    rig.noConfig = "no CLI here";
    rig.open();
    CHECK(rig.reads->calls.empty() && !rig.session->busy(), "no call");
    CHECK_EQ(rig.line(), "Intake can't run a command now: no CLI here", "and why");
    rig.noConfig.clear();
    rig.press(TagRequest::ReadAgain);
    rig.answer(*rig.reads, "garbage");
    CHECK(!rig.line().empty() && rig.lookups->calls.empty(), "no reply in the output: a line, no lookup");
    rig.press(TagRequest::ReadAgain);
    rig.answer(*rig.reads, "{\"ok\":true,\"data\":[],\"errors\":[]}");
    CHECK(rig.line().find("Intake's reply could not be read: ") == 0, "a reply that isn't one");
}

TEST(anotherRelease) {
    g_context = "another release";
    Rig rig;
    rig.opened();
    TagWindow &w = rig.session->window();
    const std::string other = "bbbbbbbb-0000-4000-8000-000000000001";
    w.chooseRelease(TagSource::Mb, other);
    rig.executor->runAll();
    CHECK(rig.lookups->calls.size() == 2 && rig.lookups->passes(1, "--mb") && rig.lookups->passes(1, other), "a lookup with --mb");
    CHECK_EQ(rig.reads->calls.size(), 1u, "the lookup alone");
    rig.answer(*rig.lookups, reply());
    rig.press(TagRequest::AllBetter);
    CHECK(rig.reads->calls.size() == 2 && rig.reads->passes(1, "--all-better") && rig.reads->passes(1, other), "Pick all better too");
    CHECK_EQ(rig.controls().apply.tip, "Waiting for intake's answer", "Apply waits");
    rig.answer(*rig.reads, refused("E_NO_CHANGES"), 2);
    CHECK(rig.line() == "No better values to pick" && !w.notice()->error, "a note");
    w.events.switchSource(TagSource::Discogs, "not an id");
    rig.executor->runAll();
    CHECK_EQ(rig.lookups->calls.size(), 2u, "what is no id is ignored");
}

static void previewsIn(path::Style style) {
    Rig rig(style);
    rig.opened();
    rig.pickArtist();
    rig.press(TagRequest::Preview);
    CHECK(rig.files.size() == 1 && rig.reads->calls.size() == 2 && rig.reads->passes(1, "--dry-run"), "a dry run");
    CHECK(rig.reads->passes(1, rig.files.begin()->first) && isTagChoicesFileName(path::fileName(rig.files.begin()->first, style)),
          "with its choices file");
    rig.answer(*rig.reads, kStored);
    CHECK(rig.files.empty() && rig.view->prompts.size() == 1, "the file goes, the preview comes");
    rig.noFile = "disk full";
    rig.press(TagRequest::Preview);
    CHECK(rig.line() == "The picks could not be written to a file: disk full" && rig.reads->calls.size() == 2, "no file");
    rig.noFile.clear();
    rig.press(TagRequest::Preview);
    rig.session->window().closeWithoutAsking();
    CHECK(rig.files.empty(), "Close removes the file of one that runs");
}

TEST(previews) {
    g_context = "previews";
    previewsIn(kPosix);
    g_context = "previews on Windows";
    previewsIn(kWindows);
}

TEST(writing) {
    g_context = "writing";
    Rig rig;
    rig.open();
    rig.answer(*rig.reads, reply());
    rig.pickArtist();
    rig.session->window().setRemember(true);
    rig.press(TagRequest::Apply);
    CHECK_EQ(rig.jobs.size(), 1u, "asked of the host");
    const TagWriteJob &job = rig.jobs[0];
    CHECK(job.call == TagCall::Apply && job.form == TagWriteForm::Store && job.id == kId &&
              job.label == "Some Artist – One" && job.request.rememberArtist,
          "a store");
    CHECK(job.trackPaths.size() == 3 && job.writePaths == job.trackPaths, "an album pick touches every file");
    CHECK(rig.files.count(job.choicesPath) == 1 && job.request.choicesFile == job.choicesPath, "its choices file");
    CHECK(rig.session->writeRunning() && !rig.session->readRunning() && rig.lookups->cancels > 1, "the lookup is dropped");
    CHECK(rig.controls().apply.tip == "A tag write is running" && !rig.session->window().picksAllowed(), "everything is off");
    CHECK(!rig.session->window().progress().stoppable, "no Stop");
    rig.session->window().events.undo("u_000000000001");
    CHECK_EQ(rig.jobs.size(), 1u, "never two writes");
    CHECK(rig.session->window().mayClose(), "its picks are being written: closing asks nothing");

    Rig again;
    again.open();
    again.answer(*again.reads, reply());
    again.pickArtist();
    again.press(TagRequest::Apply);
    CHECK(again.endWrite(kStored), "taken by the window");
    CHECK(!again.session->writeRunning() && again.reads->calls.size() == 2 && again.reads->passes(1, "--offline"), "read again");
    const size_t lookups = again.lookups->calls.size();
    const std::string said = again.line();
    again.answer(*again.reads, reply());
    CHECK_EQ(again.lookups->calls.size(), lookups + 1, "and looked up again, once");
    CHECK(!said.empty() && again.line() == said, "what the write did stays in view");

    // E_LOCKED reads nothing again, so the dropped lookup runs again by itself.
    Rig locked;
    locked.open();
    locked.answer(*locked.reads, reply());
    locked.press(TagRequest::Clear);
    CHECK(locked.jobs.at(0).call == TagCall::Clear && locked.jobs[0].choicesPath.empty() && locked.files.empty(), "Clear has no file");
    locked.endWrite(refused("E_LOCKED"), 2);
    CHECK(locked.reads->calls.size() == 1 && locked.lookups->calls.size() == 2, "the lookup again");

    Rig busy;
    busy.opened();
    busy.pickArtist();
    busy.laneBusy = "Another intake command is running";
    busy.press(TagRequest::Apply);
    CHECK(busy.line() == busy.laneBusy && busy.files.empty() && !busy.session->writeRunning(), "refused: the file goes");

    Rig moved;
    moved.opened();
    moved.pickArtist();
    moved.session->statusChanged("approved");
    moved.press(TagRequest::Apply);
    CHECK(moved.jobs.empty() && moved.line() == kTagStatusMovedNote && moved.reads->calls.size() == 2,
          "the status moved: read again instead");
}

TEST(playback) {
    g_context = "playback";
    Rig income;
    income.opened();
    income.pickArtist();
    income.playing = true;
    income.press(TagRequest::Apply);
    CHECK(income.jobs.size() == 1 && income.view->prompts.empty(), "a store writes no file: not asked");

    Rig rig;
    rig.open("placed");
    const std::string library = placedReply();
    rig.answer(*rig.reads, library);
    rig.answer(*rig.lookups, library);
    rig.playing = true;
    TagWindow &w = rig.session->window();
    w.beginTyping(*w.rowAt(tagRowKey("01.wav", "TITLE")));
    w.endTyping(true, "", "Typed");
    rig.press(TagRequest::Apply);
    CHECK(rig.jobs.empty() && rig.stops == 0 && rig.view->prompts.size() == 1, "Cancel: nothing");
    CHECK_EQ(rig.view->prompts[0].message, "Stop playback and write tags?", "the question");
    rig.view->answer = 0;
    rig.press(TagRequest::Apply);
    CHECK(rig.stops == 1 && rig.jobs.size() == 1 && rig.jobs[0].form == TagWriteForm::Write, "stopped, then written");
    CHECK(rig.jobs[0].writePaths == std::vector<std::string>({"01.wav"}), "the file it changes");

    // Asked twice, and both prompts answered.
    Rig twice;
    twice.open("placed");
    twice.answer(*twice.reads, library);
    twice.answer(*twice.lookups, library);
    twice.playing = true;
    twice.view->answer = -1;
    for (int i = 0; i < 3; i++) twice.session->window().events.undo("u_000000000001");
    CHECK(twice.view->open.size() == 3 && twice.jobs.empty(), "each asks");
    twice.view->open[0](-1000);
    CHECK(twice.stops == 0 && twice.jobs.empty(), "a dismissed one writes nothing");
    twice.view->open[1](0);
    twice.view->open[2](0);
    CHECK_EQ(twice.jobs.size(), 1u, "one write");
}

TEST(placedMeanwhile) {
    g_context = "placed meanwhile";
    Rig rig;
    rig.opened();
    rig.pickArtist();
    rig.press(TagRequest::Apply);
    rig.endWrite(refused("E_BAD_STATUS"), 2);
    CHECK(rig.line().empty() && rig.reads->calls.size() == 2, "read again first");
    rig.answer(*rig.reads, placedReply());
    CHECK(rig.button() == TagRequest::Reopen && rig.rootErrors.empty(), "placed since: Reopen, no tooltip");
    CHECK_EQ(rig.controls().apply.tip, "This album was placed: reopen the comparison first", "Apply waits for it");
    rig.answer(*rig.lookups, refused("E_NETWORK"), 1);
    CHECK(rig.button() == TagRequest::Reopen, "the next line keeps the way out");
    rig.press(TagRequest::Reopen);
    CHECK(!rig.session->window().notice(), "Reopen clears it");
    rig.answer(*rig.reads, reply());
    CHECK(rig.controls().apply.tip != "This album was placed: reopen the comparison first", "read: Apply is back");

    // Being placed: a tooltip on the root, off until the status leaves it.
    Rig placing;
    placing.opened();
    placing.pickArtist();
    placing.press(TagRequest::Apply);
    placing.endWrite(refused("E_BAD_STATUS"), 2);
    placing.answer(*placing.reads, refused("E_BAD_STATUS"), 2);
    CHECK(placing.rootErrors.size() == 1 && placing.rootErrors[0].find("itk_00000001: tag-apply: ") == 0, "the tooltip");
    CHECK_EQ(placing.controls().apply.tip, "Intake is placing this album now; read it again later", "Apply off");
    const std::string line = placing.line();
    placing.session->statusChanged("proposed");
    placing.executor->runAll();
    CHECK(placing.reads->calls.size() == 3 && placing.line() == line, "another status: read again without a click");
    placing.answer(*placing.reads, reply());
    CHECK(placing.line().empty() && placing.controls().apply.tip != "Intake is placing this album now; read it again later",
          "the line and the block go");

    // Closed before the re-read tells what it meant.
    Rig closed;
    closed.opened();
    closed.pickArtist();
    closed.press(TagRequest::Apply);
    closed.endWrite(refused("E_BAD_STATUS"), 2);
    closed.session->window().closeWithoutAsking();
    CHECK_EQ(closed.rootErrors.size(), 1u, "the tooltip then");
    Rig quit;
    quit.opened();
    quit.pickArtist();
    quit.press(TagRequest::Apply);
    quit.endWrite(refused("E_BAD_STATUS"), 2);
    quit.session->closeForQuit();
    CHECK(quit.rootErrors.empty() && quit.closes == 1 && quit.reads->closes > 0, "none at quit");
}

TEST(statuses) {
    g_context = "statuses";
    Rig rig;
    rig.open();
    rig.answer(*rig.reads, reply());
    rig.session->statusChanged("placing");
    CHECK(!rig.session->readRunning() && !rig.controls().apply.enabled, "placing: the lookup is dropped, Apply off");
    CHECK(rig.session->window().header().statusChange.find("from proposed to placing") != std::string::npos, "the header says so");
    rig.session->anotherAlbumAsked();
    CHECK(rig.line() == kTagAnotherAlbumNote && rig.button() == TagRequest::Reopen && rig.view->fronts == 2,
          "another album: the note, in front, with a way out");
    rig.session->statusChanged("placed");
    rig.executor->runAll();
    CHECK_EQ(rig.reads->calls.size(), 2u, "it left: read again");
    rig.session->statusChanged("placing");
    rig.session->statusChanged("placed");
    rig.executor->runAll();
    CHECK_EQ(rig.reads->calls.size(), 2u, "not while that runs");
}

TEST(aFolder) {
    g_context = "a folder";
    Rig rig;
    TagSessionTarget t;
    t.releaseDir = "/library/One";
    rig.session->open(t);
    rig.executor->runAll();
    CHECK(rig.reads->passes(0, "--release-dir") && rig.reads->passes(0, "/library/One"), "by its folder");
    CHECK_EQ(rig.session->window().header().title, "Find intake record: /library/One", "the title");
    rig.answer(*rig.reads, refused("E_NOT_FOUND_OFFLINE"), 2);
    CHECK(rig.button() == TagRequest::LookUpByAudio && rig.lookups->calls.empty(), "offers the audio lookup");
    rig.press(TagRequest::LookUpByAudio);
    CHECK(rig.lookups->calls.size() == 1 && !rig.lookups->passes(0, "--offline"), "which runs with Stop");
    rig.answer(*rig.lookups, placedReply());
    CHECK(rig.session->address().byAudio && rig.session->window().header().note == kTagByAudioNote, "by audio from now on");
    CHECK_EQ(rig.lookups->calls.size(), 1u, "no second lookup");
    CHECK(rig.session->shows(t), "still this folder's");
    TagSessionTarget byId;
    byId.id = kId;
    CHECK(rig.session->shows(byId), "and the id's");
    rig.press(TagRequest::ReadAgain);
    CHECK(rig.reads->calls.size() == 2 && !rig.reads->passes(1, "--offline"), "each read is a full one");
    rig.answer(*rig.reads, placedReply());

    // The first write puts the folder's path into the journal.
    TagWindow &w = rig.session->window();
    w.beginTyping(*w.rowAt(tagRowKey("01.wav", "TITLE")));
    w.endTyping(true, "", "Typed");
    rig.press(TagRequest::Apply);
    CHECK(rig.jobs.size() == 1 && rig.jobs[0].request.releaseDir == "/library/One", "the write goes by the folder");
    rig.endWrite(changed(changed(kStored, "null", "\"/library/One\""), "\"store\"", "\"write\""));
    CHECK(!rig.session->address().byAudio && w.header().note.empty(), "from then on by the id");
    CHECK(rig.reads->calls.size() == 3 && rig.reads->passes(2, "--offline") && rig.reads->passes(2, kId) &&
              !rig.reads->passes(2, "--release-dir"),
          "the read after it too");
}

TEST(theLastReference) {
    // UAT 2026-12-16: foobar2000 crashed at quit, since onClosed drops the flow's reference, the only one.
    g_context = "the last reference";
    Rig rig;
    rig.open();
    const std::weak_ptr<TagSession> weak = rig.session;
    rig.session->onClosed = [&](TagSession &) { rig.session.reset(); };
    TagSession *session = rig.session.get();
    session->closeForQuit();
    CHECK(weak.expired() && rig.reads->closes == 2 && rig.lookups->closes == 2, "alive until the lanes are closed");
    rig.executor->runAll();
}
