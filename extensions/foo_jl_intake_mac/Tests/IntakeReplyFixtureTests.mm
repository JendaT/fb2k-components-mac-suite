//
//  IntakeReplyFixtureTests.mm
//  foo_jl_intake_mac
//
//  The parsers of the CLI's replies and of the component's own JSON files
//  against results recorded from them (core/intake/tests/fixtures/replies),
//  for those of the Mac component; IntakeReplyTests has the others. Then the
//  output of a detached run, and the texts the component writes: run files,
//  the choices file, the setup spec.
//
// TEST_DEPS: src/Core/IntakeActionTable.mm src/Core/IntakeActivity.mm src/Core/IntakeAutoScan.mm
// TEST_DEPS: src/Core/IntakeAutoScanResult.mm src/Core/IntakeCapabilities.mm src/Core/IntakeCliChoice.mm
// TEST_DEPS: src/Core/IntakeCliRunner.mm src/Core/IntakeCollections.mm src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakeDecorationMap.mm src/Core/IntakeDoctor.mm src/Core/IntakeEnvelope.mm
// TEST_DEPS: src/Core/IntakeErrorMap.mm src/Core/IntakeExecutePlan.mm src/Core/IntakeExecuteTracker.mm
// TEST_DEPS: src/Core/IntakeFields.mm src/Core/IntakeGcPlan.mm src/Core/IntakeGroupBadge.mm src/Core/IntakeIncome.mm
// TEST_DEPS: src/Core/IntakeMutationResult.mm
// TEST_DEPS: src/Core/IntakeProcess.mm src/Core/IntakeReviewRule.mm
// TEST_DEPS: src/Core/IntakeSetupModel.mm src/Core/IntakeSetupSpec.mm src/Core/IntakeSidecarMembers.mm
// TEST_DEPS: src/Core/IntakeStatusModel.mm src/Core/IntakeSwapPlanner.mm src/Core/IntakeTagReview.mm
// TEST_DEPS: src/Core/IntakeVersionGate.mm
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

int main() {
    @autoreleasepool {
        testReplies();
        testDetached();
        testWritten();
    }
    CHECK(!recorded::recording(), "a run that records checks nothing");
    TEST_MAIN_END();
}
