//
//  IntakeReplyFixtureTests.mm
//  foo_jl_intake_mac
//
//  The parsers of the CLI's replies and of the component's own JSON files
//  against results recorded from them (core/intake/tests/fixtures/replies):
//  a whole reply, and that reply with each value left out or replaced by one
//  of another type (RecordedCases.h). Then the JSON texts at the edge of what
//  parseJsonValue takes, envelopes with each exit code, and the texts the
//  component writes: run files, the choices file, the setup spec.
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

#include "../src/Core/IntakePathNS.h"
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

static void testReplies() {
    for (const Reply &reply : replies()) {
        g_context = reply.name;
        const std::string path = folder() + reply.name;
        const std::string text = recorded::readFile(path + ".json");
        CHECK(!text.empty(), "its file is there");
        if (text.empty()) continue;
        recorded::compare(path + ".txt", recorded::blocks(text, reply.dump), same);
    }
}

// UTF-16 units of UTF-8 text.
static size_t units(const std::string &text) {
    size_t count = 0;
    for (const char c : text) {
        const auto byte = static_cast<unsigned char>(c);
        if (byte < 0x80 || byte >= 0xC0) count += byte >= 0xF0 ? 2 : 1;
    }
    return count;
}

// One line for each value: its place, its type, and what a reader gets.
static void value(Dump &d, const std::string &name, const Json &v) {
    if (v.isNull()) {
        d.put(name + " null", true);
    } else if (const std::string *text = v.asString()) {
        d.put(name + " text", *text);
        d.put(name + " units", units(*text));
    } else if (const std::optional<bool> flag = v.asBool()) {
        d.put(name + " bool", *flag);
    } else if (v.isNumber()) {
        long long integer = 0;
        const bool isInteger = isJsonInteger(v, &integer);
        d.put(name + " isInteger", isInteger);
        if (isInteger) d.put(name + " integer", integer);
        d.put(name + " number", *v.asDouble());
    } else if (const Json::Array *list = v.asArray()) {
        d.put(name + " array", list->size());
        if (list->size() > 8) return;
        for (size_t i = 0; i < list->size(); i++) value(d, name + "/" + std::to_string(i), (*list)[i]);
    } else {
        std::vector<Json::Member> members = *v.asObject();
        d.put(name + " object", members.size());
        std::sort(members.begin(), members.end(), [](const auto &a, const auto &b) { return a.key < b.key; });
        for (const Json::Member &m : members) value(d, name + "/" + escaped(m.key), m.value);
    }
}

static std::string nested(const char *open, const char *inside, const char *close, int depth) {
    std::string out;
    for (int i = 0; i < depth; i++) out += open;
    out += inside;
    for (int i = 0; i < depth; i++) out += close;
    return out;
}

static std::string block(const std::string &title, const Lines &lines) {
    std::string out = "# " + title + "\n";
    for (const std::string &line : lines) out += line + "\n";
    return out;
}

static void testSyntax() {
    g_context = "syntax";
    using namespace std::string_literals;
    const std::vector<std::string> texts = {
        "", " ", "null", "true", " true ", "True", "nul", "\"x\"", "'x'", "1", "{}", "[]", "[1,2]", "[1 2]",
        // Members: the first of two keys, commas, comments, text after the value
        "{\"a\":1,\"a\":2}", "{\"a\":1,\"A\":2}", "{\"\":1}", "{\"a\" : 1 }", "{a:1}", "{1:1}", "{\"a\"}", "{\"a\":}",
        "[1,]", "[,1]", "[1,,2]", "[,]", "{\"a\":1,}", "{,}", "{,\"a\":1}", "[1] x", "[1][2]", "{}{}", "1 2", "[1]\n\t\r ",
        "[1]\f", "[1]\v", "\f[1]", "[1", "{\"a\":1", "\"x", "[1}", "/* c */[1]", "[1]// c", "[1 /* c */]", "# c\n[1]",
        "{\"caf\xC3\xA9\":1,\"cafe\xCC\x81\":2}", "{\"cafe\xCC\x81\":2,\"caf\xC3\xA9\":1}",
        // Marks and bytes
        "\xEF\xBB\xBF[1]", "\xEF\xBB\xBF", " \xEF\xBB\xBF[1]", "[1]\0"s, "\0[1]"s, "[\0" "1]"s, "\"a\0b\""s, "[1]\0[2]"s,
        "\xFF\xFE[\0" "1\0]\0"s, "[\0" "1\0]\0"s, "\0[\0" "1\0]"s,
        "\"\xFF\"", "\"a\xC3\"", "\"\xC0\x80\"", "\"\xED\xA0\xBD\"", "\"\xF4\x90\x80\x80\"", "\"\xF0\x9F\x98\x80\"",
        "\"\xEF\xBF\xBE\"", "\"\xEF\xBB\xBFx\"", "[1]\xFF", "\"a\tb\"", "\"a\nb\"", "\"a\x01" "b\"", "\"a\x7F" "b\"",
        "\"cafe\xCC\x81\"", "\"\xE2\x80\xA8\"",
        // Escapes
        "\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"", "\"\\a\"", "\"\\'\"", "\"\\", "\"\\u0041\"", "\"\\U0041\"", "\"\\u00e9\"",
        "\"\\u00E9\"", "\"\\u004\"", "\"\\u00g1\"", "\"\\u0000\"", "\"a\\u0000b\"", "\"\\ud83d\\ude00\"", "\"\\ud83d\"",
        "\"\\ude00\"", "\"\\ude00\\ud83d\"", "\"\\ud83dx\"", "\"\\ud83d\\n\"", "\"\\ud83d\\ud83d\\ude00\"", "\"\\ud83d\\u0041\"",
        "\"\\ufffe\"", "\"\\uffff\"", "{\"\\ud83d\":1}", "{\"\\u0061\":1,\"a\":2}", "{\"a\\u0000\":1,\"a\":2}",
        "[\"\\ud83d\", x]",
        // Numbers
        "0", "-0", "-0.0", "0.0", "1.0", "1.", ".5", "+1", "-", "--1", "01", "-01", "00", "0x10", "1e3", "1E+3", "1e-3",
        "1e", "1e+", "1.5e2", "10.00", "1_0", "1,5", "NaN", "Infinity", "-Infinity", "inf", "nan",
        "2147483647", "2147483648", "4294967296", "9007199254740993", "9223372036854775807", "9223372036854775808",
        "-9223372036854775808", "-9223372036854775809", "18446744073709551615", "18446744073709551616",
        "100000000000000000000000000000000000000000", "1e19", "1e308", "1e309", "1e400", "-1e400", "1e-400", "5e-324",
        "0.1", "0.30000000000000004", "3.141592653589793238462643383279", "123456789.123456789", "1e22", "1e23",
        "0.000001", "1234567890123456789012", "9007199254740993.0", "9223372036854775807.0", "1.7976931348623157e308",
    };
    std::string out;
    for (const std::string &text : texts) {
        // By itself and in an array: a text that is one string or number is refused.
        for (const std::string &whole : {text, "[" + text + "]"}) {
            Dump d;
            const Json v = parseJsonValue(whole);
            if (v.isNull()) d.put("", "refused");
            else value(d, "", v);
            out += block("<" + escaped(whole) + ">", d.lines);
        }
    }
    const struct {
        const char *title;
        std::string text;
    } deep[] = {{"512 arrays", nested("[", "", "]", 512)},
                {"513 arrays", nested("[", "", "]", 513)},
                {"1000 arrays", nested("[", "", "]", 1000)},
                {"512 objects", nested("{\"a\":", "1", "}", 512)},
                {"1000 objects", nested("{\"a\":", "1", "}", 1000)},
                {"100000 arrays", nested("[", "", "]", 100000)},
                {"a number of 400 digits", std::string(400, '1')},
                {"a fraction of 400 digits", "0." + std::string(400, '3')}};
    for (const auto &each : deep) {
        Dump d;
        d.put("taken", !parseJsonValue(each.text).isNull());
        out += block(each.title, d.lines);
    }
    // Two numbers are read otherwise than NSJSONSerialization read them for the record (see IntakeJson.h).
    const struct {
        std::string now, recorded;
    } known[] = {{"[100000000000000000000000000000000000000000]>\n array=1\n/0 isInteger=false\n/0 number=1e+41\n",
                  "[100000000000000000000000000000000000000000]>\n array=1\n/0 isInteger=false\n"
                  "/0 number=9.9999999999999981e+40\n"},
                 {"<[-1e400]>\n=\"refused\"\n", "<[-1e400]>\n array=1\n/0 isInteger=false\n/0 number=-inf\n"}};
    for (const auto &each : known) {
        const size_t at = out.find(each.now);
        CHECK(at != std::string::npos, "a known difference");
        if (at != std::string::npos) out.replace(at, each.now.size(), each.recorded);
    }
    recorded::compare(folder() + "json-syntax.txt", out, same);
}

static void testExitCodes() {
    g_context = "exit codes";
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
        for (const int code : {0, 1, 2, 3, -1, 255}) {
            out += block("exit " + std::to_string(code) + " [" + escaped(text) + "]", envelope(parseEnvelope(text, code)));
        }
        out += block("detached [" + escaped(text) + "]", envelope(parseDetachedOutput(text)));
    }
    recorded::compare(folder() + "exit-codes.txt", out, same);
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
        testSyntax();
        testExitCodes();
        testWritten();
    }
    CHECK(!recorded::recording(), "a run that records checks nothing");
    TEST_MAIN_END();
}
