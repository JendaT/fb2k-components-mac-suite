//
//  IntakeReplyFixtureTests.mm
//  foo_jl_intake_mac
//
//  The parsers of the CLI's replies and of the component's own JSON files
//  against results recorded from them (core/intake/tests/fixtures/replies),
//  for those of the Mac component; IntakeReplyTests has the others. Then the
//  output of a detached run, and the texts the component writes: run files,
//  the choices file, the setup spec, with odd texts and numbers too.
//
// TEST_DEPS: src/Core/IntakeAutoScanResult.mm src/Core/IntakeCliChoice.mm
// TEST_DEPS: src/Core/IntakeCliRunner.mm src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakeExecuteTracker.mm
// TEST_DEPS: src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakeSetupModel.mm src/Core/IntakeSetupSpec.mm
// TEST_DEPS: src/Core/IntakeTagReview.mm
// TEST_DEPS: src/Core/IntakeLinkReader.mm src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: src/Core/IntakeJsonNS.mm
//

#import <Foundation/Foundation.h>

#include "IntakeReplyDumps.h"
#include "TestHarness.h"
#include "intake/tests/RecordedCases.h"

using namespace reply_dumps;

static std::string folder() {
    const std::string here = __FILE__;
    return here.substr(0, here.rfind("/extensions/")) + "/core/intake/tests/fixtures/replies/";
}

static void same(const std::string &what, bool ok) {
    CHECK(ok, what.c_str());
}

static const std::vector<Reply> kReplies = {
    {"init", init},
    {"bootstrap", bootstrap},
    {"scan", scan},
    {"tags", tags},
    {"tag-apply", tagApply},
    {"run-execute", runFile},
    {"run-tag-write", runFile},
    {"detached", [](std::string_view text) { return envelope(parseDetachedOutput(text)); }},
};

static void testReplies() {
    for (const Reply &reply : kReplies) {
        g_context = reply.name;
        const std::string path = folder() + reply.name;
        const std::string text = recorded::readFile(path + ".json");
        CHECK(!text.empty(), "its file is there");
        if (text.empty()) continue;
        recorded::compare(path + ".txt", recorded::blocks(text, reply.dump), same);
    }
}

static void testDetached() {
    g_context = "detached";
    const char *texts[] = {
        "", " \n", "null", "[]", "{", "{}", "\xEF\xBB\xBF{\"ok\":true,\"data\":1,\"errors\":[]}",
        " {\"ok\":true,\"data\":[],\"errors\":[]}\n", "{\"ok\":true,\"data\":null,\"errors\":[]}",
        "{\"ok\":true,\"errors\":[]}", "{\"ok\":1,\"data\":null,\"errors\":[]}",
        "{\"ok\":true,\"data\":{\"id\":\"itk_00000001\"},\"errors\":[]} warning",
        "warning\n{\"ok\":true,\"data\":null,\"errors\":[]}",
        "{\"ok\":false,\"data\":null,\"errors\":[]}", "{\"ok\":false,\"data\":[],\"errors\":[{\"code\":\"E_A\"}]}",
        "{\"ok\":true,\"data\":[],\"errors\":[{\"code\":\"E_A\",\"msg\":\"\xC3\xA9 \\ud83d\",\"path\":null}]}",
        "{\"ok\":false,\"data\":[{\"id\":\"a\"},{\"id\":2},3,{\"id\":\"b\"}],\"errors\":[{\"code\":\"E_A\",\"path\":\"\"}]}",
        "{\"ok\":false,\"data\":{},\"errors\":[{\"code\":\"E_A\"},{\"code\":\"E_B\",\"path_exists\":true,\"found\":[]}]}",
    };
    std::string out;
    for (const char *text : texts) {
        out += "# detached [" + escaped(text) + "]\n";
        for (const std::string &line : envelope(parseDetachedOutput(text))) out += line + "\n";
    }
    recorded::compare(folder() + "exit-codes.txt", out, same, "# detached ");
}

static std::string written(const std::string &title, const std::string &text) {
    return "# " + title + "\n" + escaped(text) + "\n";
}

static std::string runFiles() {
    RunFile f;
    std::string out = written("run file: empty", formatRunFile(f));
    f.pid = 4321;
    f.start = {1700000000, 5};
    f.ids = {"itk_00000001", "itk_00000002"};
    f.rootPaths = {"/income/\"One\"\\ \x01\x7F\t\n/", "/income/Caf\xC3\xA9 \xF0\x9F\x98\x80 \xE2\x80\xA8"};
    f.output = "execute-1.json";
    out += written("run file: execute", formatRunFile(f));
    f.command = CliCommand::Resume;
    f.provisional = true;
    f.rootPaths.pop_back();
    f.followUps = {true, false, true};
    out += written("run file: resume, provisional, paths that don't match the ids", formatRunFile(f));
    f.followUps = {true, true, true};
    out += written("run file: with follow-ups", formatRunFile(f));
    f.ids = {"bad \xFF byte"};
    out += written("run file: an id that isn't UTF-8", formatRunFile(f));
    f = RunFile();
    f.command = CliCommand::TagApply;
    f.ids = {"itk_00000001"};
    f.undoId = "u_000000000001";
    f.label = "A / B";
    f.releaseDir = "/library/One";
    for (const TagWriteForm form : {TagWriteForm::Store, TagWriteForm::Write, TagWriteForm::Undo, TagWriteForm::Clear,
                                    TagWriteForm::Recover}) {
        f.tagForm = form;
        out += written(std::string("run file: tag write, ") + tagWriteFormWord(form), formatRunFile(f));
    }
    return out;
}

static std::string setupSpecs() {
    SetupSpec spec;
    std::string out = written("setup spec: empty", setupSpecJson(spec));
    spec.income = {{"dump", "/income/dump", "web"}, {"Caf\xC3\xA9 \"x\"", "/income/a\\b/\x01", "soulseek"}};
    spec.library = "/library";
    spec.journalPath = "/journal.jsonl";
    out += written("setup spec: one library", setupSpecJson(spec));
    spec.hiresLibrary = "/hires \xF0\x9F\x98\x80";
    out += written("setup spec: two libraries", setupSpecJson(spec));
    spec.library = "bad \xFF byte";
    out += written("setup spec: a path that isn't UTF-8", setupSpecJson(spec));
    return out;
}

static std::string choices() {
    std::string out;
    const auto add = [&](const std::string &title, const TagReviewModel &model) {
        const TagChoicesFile file = model.choicesFile();
        out += "# choices: " + title + "\nok=" + (file.ok ? "true" : "false") + " error=" + file.error +
               " changes=" + std::to_string(file.changes) + " leftOut=" + std::to_string(file.leftOut) + "\n" +
               escaped(file.json) + "\n";
    };
    std::string reply = recorded::readFile(folder() + "tags.json");
    const auto open = [&](const std::string &text) {
        TagReviewModel model;
        model.open(parseTagsReply(parseJsonValue(text), {"itk_00000001", ""}).release);
        return model;
    };
    add("nothing opened", TagReviewModel());
    TagReviewModel model = open(reply);
    add("an interrupted write", model);
    const size_t line = reply.find("\"recovery_pending\"");
    reply.erase(line, reply.find("\"write_in_progress\"") - line);
    model = open(reply);
    add("as stored", model);
    out += "pick=" + std::to_string((int)model.pickCandidate("01.wav", "TITLE", TagSource::Discogs)) + "\n";
    add("a track's candidate", model);
    out += "pick=" + std::to_string((int)model.pickTyped("01.wav", "TITLE", "Caf\xC3\xA9 / \"x\" \\ \x01; Two")) + "\n";
    add("a typed title", model);
    out += "pick=" + std::to_string((int)model.pickTyped("", "ALBUM", "")) + "\n";
    add("an emptied album", model);
    out += "pick=" + std::to_string((int)model.pickCurrent("", "ALBUM")) + "\n";
    add("the album as it was", model);
    model.clearPicks();
    add("no picks", model);
    return out;
}

static void testWritten() {
    g_context = "written";
    recorded::compare(folder() + "written.txt", runFiles() + setupSpecs() + choices(), same);
}

// Texts and numbers at the edge of what a reader takes and a writer writes.
static const std::vector<std::string> &oddTexts() {
    using namespace std::string_literals;
    static const std::vector<std::string> texts = {
        "", " ", "plain", "a/b", "\"q\" \\ \b\f\n\r\t \x01\x1F\x7F", "a\0b"s, "\0"s,
        "\xEF\xBB\xBF", "\xEF\xBB\xBFx", "\xEF\xBB\xBF\xEF\xBB\xBFx", "x\xEF\xBB\xBF",
        "\xA9", "\xA9 2026", "a\xA9\xA9", "\xC3\xA9 \xA9", "\xEF\xBB\xBF\xA9",
        "\xFF", "a\xC3", "\xA9\xFF", "\xED\xA0\xBD", "\xF4\x90\x80\x80", "\xC0\x80",
        "Caf\xC3\xA9", "Cafe\xCC\x81", "\xF0\x9F\x98\x80", "\xE2\x80\xA8\xE2\x80\xA9", "\xC2\x85", "\xEF\xBF\xBE",
        "\xEF\xBF\xBD", "\xE1\x84\x80\xE1\x85\xA1", "\xE1\x85\x9F\xE1\x85\xA0"};
    return texts;
}

static std::string oddChoices() {
    std::string out;
    const auto add = [&](const std::string &title, const TagChoicesFile &file) {
        out += written("choices: " + title + " ok=" + (file.ok ? "true" : "false") + " error=" + file.error, file.json);
    };
    const auto row = [](const std::string &path, const std::string &field, const TagValue &value) {
        TagFieldRow r;
        r.path = path;
        r.field = field;
        r.current = {{value, {"01.wav", "02.wav"}}};
        return r;
    };
    TagRelease release;
    release.filesFrom = TagFilesFrom::Library;
    release.filesFromRaw = "library";
    release.tracks.resize(1);
    release.tracks[0].path = "01.wav";
    for (const std::string &text : oddTexts()) {
        TagRelease one = release;
        one.mb.releaseId = one.discogs.releaseId = text;
        one.album = {row("", "ALBUM", {text, "other"})};
        one.album[0].current.push_back({{}, {text}});
        one.tracks[0].fields = {row("01.wav", "TITLE", {text}), row("01.wav", "ARTIST", {})};
        TagReviewModel model;
        model.open(one);
        model.pickTyped("", "ALBUM", text);
        model.pickTyped("01.wav", "TITLE", text + text);
        model.pickTyped("01.wav", "ARTIST", text + "; " + text + "; ");
        add("<" + escaped(text) + ">", model.choicesFile());
        // As the name of a file, of a field and of the files.
        one.filesFromRaw = text;
        one.tracks[0].path = text.empty() ? "02.wav" : text;
        one.tracks[0].fields = {row(one.tracks[0].path, "X" + text, {})};
        one.tracks[0].fields[0].current.clear();
        model.open(one);
        model.pickTyped(one.tracks[0].path, "X" + text, "x");
        add("named <" + escaped(text) + ">", model.choicesFile());
    }
    return out;
}

static std::string oddSetup() {
    std::string out;
    const std::vector<std::string> &texts = oddTexts();
    for (const std::string &text : texts) {
        SetupSpec spec;
        spec.income = {{text, "/in/" + text, "web"}, {text, text + "/", "web"}};
        for (const std::string &other : texts) {
            if (other != text) spec.income.push_back({other, "/in", "web"});
        }
        spec.library = "/library/" + text + "/";
        spec.journalPath = text;
        out += "# setup spec: problems of <" + escaped(text) + ">\n";
        for (const SetupProblem &p : lexicalSetupProblems(spec, "/library/" + text + "/rules")) {
            out += std::to_string((int)p.field) + " " + escaped(setupProblemLine(p)) + "\n";
        }
        spec.income.resize(1);
        out += written("setup spec: <" + escaped(text) + ">", setupSpecJson(cleanedSetupSpec(spec)));
        out += "# setup spec: defaults of <" + escaped(text) + ">\n" + escaped(defaultIncomeName("/a/" + text)) + "\n" +
               escaped(defaultJournalPath("/a/" + text + "/b")) + "\n" + escaped(defaultRulesDir(text)) + "\n";
    }
    return out;
}

static std::string oddNumbers() {
    std::string out;
    for (const char *n : {"0", "-0", "0.0", "7", "-7", "7.0", "7.9", "-7.9", "1e10", "-1e10", "1e300", "-1e300", "2147483647",
                          "2147483648", "-2147483649", "4294967297", "9223372036854775807", "9223372036854775808",
                          "-9223372036854775809", "18446744073709551615", "18446744073709551616", "0.125", "0.135", "0.1",
                          "123456789012", "1.5e-7", "100000000000000000000000"}) {
        const std::string number = n;
        const std::string reply =
            R"([{"id":"itk_00000001","files_from":"library","sources":[{"key":"mb","release_id":)" + number + R"(,"distance":)" + number +
            R"(,"search":true,"alternatives":[{"release_id":)" + number + R"(,"date":)" + number + R"(,"distance":)" + number +
            R"(,"track_count":)" + number + R"(}]}],"album":[],"tracks":[{"path":"a","disc":)" + number + R"(,"track":)" + number +
            R"(}],"undo":[{"undo_id":"u","tag_changes":)" + number + "}]}]";
        out += "# tags: " + number + "\n";
        for (const std::string &line : tags(reply)) {
            for (const char *part : {"mb.releaseId", "mb.distance", "mb.alternatives.0", "tracks.0", "undo.0"}) {
                if (line.starts_with(part) && !line.ends_with("=\"\"")) out += line + "\n";
            }
        }
        const TagRelease r = parseTagsReply(parseJsonValue(reply), {}).release;
        out += "line=" + tagSourceLine(r, TagSource::Mb) + "\n";
        for (const TagTrack &t : r.tracks) out += "track=" + tagTrackLabel(t) + "\n";
        for (const TagUndoRecord &u : r.undo) out += "undo=" + tagUndoLabel(u) + "\n";
        out += "# bootstrap: " + number + "\n";
        for (const std::string &line : bootstrap(R"({"out":"/r","collections":)" + number + R"(,"artists":)" + number +
                                                 R"(,"labels":1,"releases":1,"unparsed":1,"read_errors":)" + number + "}")) {
            if (!line.ends_with("=0") && !line.ends_with("=1")) out += line + "\n";
        }
    }
    return out;
}

static void testOdd() {
    g_context = "odd";
    recorded::compare(folder() + "odd.txt", oddChoices() + oddSetup() + oddNumbers(), same);
}

int main() {
    @autoreleasepool {
        testReplies();
        testDetached();
        testWritten();
        testOdd();
    }
    CHECK(!recorded::recording(), "a run that records checks nothing");
    TEST_MAIN_END();
}
