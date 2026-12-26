//
//  IntakeRunFileTests.cpp
//  foo_jl_intake
//
//  The names of a run's files, and the text of its run file (a tag write's
//  too): what is written, read back and refused. IntakeWrittenTextTests and
//  IntakeReplyTests compare it with recorded results.
//

#include "intake/IntakeRunFile.h"
#include "common/tests/Fakes.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

namespace {

std::vector<std::string> v(std::initializer_list<std::string> items) {
    return std::vector<std::string>(items);
}

RunFile sampleRun(std::int64_t pid, ProcessStartTime start, const std::string &stem) {
    RunFile f;
    f.command = CliCommand::Execute;
    f.pid = pid;
    f.start = start;
    f.ids = {"itk_00000010", "itk_0000000b"};
    f.rootPaths = {"/income/dump/Fixture Artist - Approved Album", "/income/dump/Fixture Artist - Resolved Album"};
    f.output = runOutputName(stem);
    return f;
}

bool reads(const std::string &text, RunFile &out, std::string &error) {
    return parseRunFile(text, out, error, kPosix);
}

bool parseFails(const std::string &text, const std::string &errorPart) {
    RunFile f;
    std::string error;
    const bool ok = reads(text, f, error);
    if (ok || error.find(errorPart) == std::string::npos) {
        std::printf("  parse of %s: ok=%d error=%s\n", text.c_str(), ok, error.c_str());
        return false;
    }
    return true;
}

const char *kGoodRun =
    R"({"format":1,"command":"execute","pid":4242,"start_sec":1794791491,"start_usec":628172,)"
    R"("ids":["itk_00000010"],"output":"execute-x.json"})";

std::string withField(const std::string &json, const std::string &key, const std::string &value) {
    // Replaces "key":<old> in kGoodRun-shaped JSON (no nesting in the value).
    const std::string needle = "\"" + key + "\":";
    size_t at = json.find(needle);
    if (at == std::string::npos) return json;
    size_t start = at + needle.size();
    size_t end = start;
    int depth = 0;
    bool inString = false;
    for (; end < json.size(); end++) {
        char c = json[end];
        if (inString) {
            if (c == '"') inString = false;
            continue;
        }
        if (c == '"') inString = true;
        else if (c == '[' || c == '{') depth++;
        else if (c == ']' || c == '}') {
            if (depth == 0) break;
            depth--;
        } else if (c == ',' && depth == 0) break;
    }
    return json.substr(0, start) + value + json.substr(end);
}

const char *kNoFormat =
    R"({"command":"execute","pid":4242,"start_sec":1794791491,"start_usec":628172,"ids":["itk_00000010"],"output":"execute-x.json"})";
const char *kNoStartSec =
    R"({"format":1,"command":"execute","pid":4242,"start_usec":628172,"ids":["itk_00000010"],"output":"execute-x.json"})";
const char *kNoOutput =
    R"({"format":1,"command":"execute","pid":4242,"start_sec":1794791491,"start_usec":628172,"ids":["itk_00000010"]})";

} // namespace

TEST(names) {
    g_context = "names";
    const std::string stem = "tagwrite-20260102-030405-006-2";
    CHECK(isRunStem(stem) && isTagWriteStem(stem), "a tag write");
    CHECK(isRunStem("execute-a") && !isTagWriteStem("execute-a"), "a run");
    CHECK(runFileName(stem) == stem + ".run" && runOutputName(stem) == stem + ".json" && runTempName(stem) == stem + ".tmp",
          "its three files");
    const std::string token(64, 'a');
    CHECK(isRunStem("execute-" + token) && !isRunStem("execute-" + token + "a"), "64 characters at most");
    for (const std::string wrong : {"execute-", "tagwrite-", "execute", "", "Execute-a", "execute-a.b", "execute-a/b",
                                    "execute-a b", "intake-1-2-3", "execute-\xC3\xA9"}) {
        CHECK(!isRunStem(wrong) && !isTagWriteStem(wrong), "not a stem");
    }
}

TEST(parsed) {
    g_context = "parsed";
    const struct {
        const char *name;
        RunFileKind kind;
    } ours[] = {{"execute-a1.run", RunFileKind::Run}, {"execute-a1.json", RunFileKind::Output}, {"execute-a1.tmp", RunFileKind::Temp}};
    for (const auto &f : ours) {
        std::string stem;
        RunFileKind kind = f.kind == RunFileKind::Run ? RunFileKind::Temp : RunFileKind::Run;
        CHECK(parseRunFileName(f.name, stem, kind) && kind == f.kind, "one of ours");
        CHECK_EQ(stem, "execute-a1", "its stem");
    }
    for (const char *other : {"execute-a1", "execute-a1.out", "execute-a1.RUN", "execute-.run", ".run", "", "intake-1-2-3.out",
                              "tagchoices-1.json", "execute-a.b.run"}) {
        std::string stem = "kept";
        RunFileKind kind = RunFileKind::Temp;
        CHECK(!parseRunFileName(other, stem, kind) && stem == "kept" && kind == RunFileKind::Temp, "none of ours");
    }
}

TEST(stems) {
    g_context = "stems";
    const jl::WallTime at = jl::fromUtc({{2026, 1, 2}, 3, 4, 5}) + std::chrono::microseconds(6999);
    CHECK_EQ(newRunStem(at, jl::FixedCalendar()), "execute-20260102-030405-006", "each part at its width, the rest of the millisecond cut");
    CHECK_EQ(newRunStem(at, jl::FixedCalendar(std::chrono::hours(-4)), kTagWriteRunPrefix), "tagwrite-20260101-230405-006",
             "the local day and hour");
    CHECK(isRunStem(newRunStem(at, jl::FixedCalendar())), "one of ours");
}

// The folder of a tag write is absolute as the system writes paths.
TEST(folderStyles) {
    g_context = "folder-styles";
    RunFile f;
    f.command = CliCommand::TagApply;
    f.output = "tagwrite-a.json";
    f.provisional = true;
    const struct {
        const char *folder;
        bool posix, windows;
    } cases[] = {{"/library/A", true, false}, {"D:\\Music\\A", false, true}, {"D:/Music/A", false, true},
                 {"\\\\nas\\music\\Caf\xC3\xA9", false, true}, {"//nas/music/A", true, true}, {"D:A", false, false},
                 {"\\Music", false, false}, {"Music", false, false}};
    for (const auto &c : cases) {
        f.releaseDir = c.folder;
        const std::string text = formatRunFile(f);
        for (const auto style : {kPosix, kWindows}) {
            const bool takes = style == kPosix ? c.posix : c.windows;
            RunFile back;
            std::string error;
            CHECK(parseRunFile(text, back, error, style) == takes, c.folder);
            CHECK(takes ? back.releaseDir == c.folder : error == "release_dir is not an absolute path", c.folder);
        }
    }
    RunFile run = sampleRun(4242, {1, 2}, "execute-a");
    run.rootPaths = {"D:\\Income\\A", "\\\\nas\\income\\B"};
    RunFile back;
    std::string error;
    CHECK(parseRunFile(formatRunFile(run), back, error, kWindows) && back.rootPaths == run.rootPaths,
          "root paths stay as the CLI wrote them");
}

TEST(fileNames) {
    g_context = "names";
    std::string stem;
    RunFileKind kind;
    CHECK(parseRunFileName("execute-20261116-101500-123.run", stem, kind) && kind == RunFileKind::Run &&
              stem == "execute-20261116-101500-123",
          "a run file");
    CHECK(parseRunFileName("execute-20261116-101500-123.json", stem, kind) && kind == RunFileKind::Output,
          "an output file");
    CHECK(parseRunFileName("execute-a-2.tmp", stem, kind) && kind == RunFileKind::Temp && stem == "execute-a-2",
          "a temp file");
    CHECK(!parseRunFileName("execute-.run", stem, kind), "an empty token is not ours");
    CHECK(!parseRunFileName("execute-a_b.run", stem, kind), "only [A-Za-z0-9-] in the token");
    CHECK(!parseRunFileName("execute-x.run.bak", stem, kind), "another extension is not ours");
    CHECK(!parseRunFileName("intake-123-1-1.out", stem, kind), "the runner's files are not ours");
    CHECK(!parseRunFileName("execute-" + std::string(65, 'a') + ".run", stem, kind), "a token over 64 is not ours");
    CHECK(parseRunFileName("execute-" + std::string(64, 'a') + ".run", stem, kind), "64 is the limit");
    CHECK(runFileName("execute-x") == "execute-x.run" && runOutputName("execute-x") == "execute-x.json" &&
              runTempName("execute-x") == "execute-x.tmp",
          "the three names of a stem");

}

TEST(roundTrip) {
    g_context = "run-file";
    ProcessStartTime start{1794791491, 628172};
    RunFile f = sampleRun(4242, start, "execute-20261116-101500-123");
    const std::string text = formatRunFile(f);
    CHECK(!text.empty() && text.back() == '\n', "one JSON object and a newline");
    RunFile back;
    std::string error;
    CHECK(reads(text, back, error), "it parses back");
    CHECK(back.command == CliCommand::Execute && back.pid == 4242 && back.start == start, "command, pid, start");
    CHECK(back.ids == f.ids && back.rootPaths == f.rootPaths, "ids and root paths, aligned");
    CHECK(back.output == "execute-20261116-101500-123.json", "the output name");

    f.command = CliCommand::Resume;
    f.rootPaths.clear();
    CHECK(reads(formatRunFile(f), back, error) && back.command == CliCommand::Resume && back.rootPaths.empty(),
          "resume, without root paths");
    f.rootPaths = {"/odd \"quoted\" path/\\ and \xC3\xA9"};
    f.ids = {"itk_00000011"};
    CHECK(reads(formatRunFile(f), back, error) && back.rootPaths == f.rootPaths,
          "a root path with quotes, a backslash and UTF-8 survives");
}

TEST(malformed) {
    g_context = "run-file-malformed";
    RunFile f;
    std::string error;
    CHECK(reads(kGoodRun, f, error) && f.pid == 4242 && f.ids == v({"itk_00000010"}), "the base case parses");
    CHECK(parseFails("", "not a JSON object"), "empty");
    CHECK(parseFails("{\"format\":1", "not a JSON object"), "truncated");
    CHECK(parseFails("[1,2]", "not a JSON object"), "an array");
    CHECK(parseFails(withField(kGoodRun, "format", "2"), "format"), "format 2");
    CHECK(parseFails(kNoFormat, "format"), "no format");
    CHECK(parseFails(withField(kGoodRun, "command", "\"gc\""), "command"), "another command");
    CHECK(parseFails(withField(kGoodRun, "pid", "1"), "pid"), "pid 1 (launchd)");
    CHECK(parseFails(withField(kGoodRun, "pid", "0"), "pid"), "pid 0");
    CHECK(parseFails(withField(kGoodRun, "pid", "-5"), "pid"), "a negative pid");
    CHECK(parseFails(withField(kGoodRun, "pid", "\"4242\""), "pid"), "a pid as a string");
    CHECK(parseFails(withField(kGoodRun, "pid", "4242.5"), "pid"), "a fractional pid");
    CHECK(parseFails(withField(kGoodRun, "pid", "true"), "pid"), "a boolean pid");
    CHECK(parseFails(withField(kGoodRun, "pid", "99999999999"), "pid"), "a pid past int32");
    CHECK(parseFails(withField(kGoodRun, "start_sec", "0"), "start_sec"), "start_sec 0 (unknown)");
    CHECK(parseFails(kNoStartSec, "start_sec"), "no start_sec");
    CHECK(parseFails(withField(kGoodRun, "start_usec", "1000000"), "start_usec"), "start_usec past a second");
    CHECK(parseFails(withField(kGoodRun, "ids", "[]"), "ids"), "no ids");
    CHECK(parseFails(withField(kGoodRun, "ids", "\"itk_00000010\""), "ids"), "ids not an array");
    CHECK(parseFails(withField(kGoodRun, "ids", "[\"itk_00000010\",\"/income/dump\"]"), "sidecar id"),
          "a path among the ids");
    CHECK(parseFails(withField(kGoodRun, "output", "\"../x.json\""), "output"), "an output outside the folder");
    CHECK(parseFails(withField(kGoodRun, "output", "\"execute-x.run\""), "output"), "an output that is a run file");
    CHECK(parseFails(withField(kGoodRun, "output", "\"notes.json\""), "output"), "an output not of our form");
    CHECK(parseFails(kNoOutput, "output"), "no output");

    CHECK(reads(withField(kGoodRun, "ids", "[\"itk_00000010\",\"itk_00000010\",\"itk_0000000b\"]"), f, error) &&
              f.ids == v({"itk_00000010", "itk_0000000b"}),
          "repeated ids are kept once");
    std::string mismatched = std::string(kGoodRun);
    mismatched.insert(mismatched.size() - 1, R"(,"root_paths":["/a","/b"])");
    CHECK(reads(mismatched, f, error) && f.rootPaths.empty(),
          "root_paths of another length are ignored (optional)");
    std::string extra = std::string(kGoodRun);
    extra.insert(extra.size() - 1, R"(,"future":{"x":1})");
    CHECK(reads(extra, f, error), "unknown keys are ignored");
}

// The Execute sheet's follow-ups (swap_after, delete_after): written
// together when recorded, read back; an older build's file (neither key),
// one key alone or a key of another type gives no follow-ups and still
// parses; delete counts only with swap.
TEST(followUps) {
    g_context = "run-file-follow-ups";
    ProcessStartTime start{1794791491, 628172};
    RunFile f = sampleRun(4242, start, "execute-f");
    std::string text = formatRunFile(f);
    CHECK(text.find("swap_after") == std::string::npos && text.find("delete_after") == std::string::npos,
          "not recorded (resume, tests): no keys written");
    RunFile back;
    std::string error;
    CHECK(reads(text, back, error) && !back.followUps.recorded, "and none read back");

    f.followUps = RunFollowUps{true, true, false};
    text = formatRunFile(f);
    CHECK(text.find("\"swap_after\":true") != std::string::npos &&
              text.find("\"delete_after\":false") != std::string::npos,
          "swap only: both keys, JSON booleans");
    CHECK(reads(text, back, error) && back.followUps.recorded && back.followUps.swap &&
              !back.followUps.deleteLocal,
          "swap only reads back");
    f.followUps = RunFollowUps{true, true, true};
    CHECK(reads(formatRunFile(f), back, error) && back.followUps.recorded && back.followUps.swap &&
              back.followUps.deleteLocal,
          "swap, then delete reads back");
    f.followUps = RunFollowUps{true, false, true};
    text = formatRunFile(f);
    CHECK(text.find("\"delete_after\":false") != std::string::npos, "delete without swap is written as off");
    CHECK(reads(text, back, error) && back.followUps.recorded && !back.followUps.swap &&
              !back.followUps.deleteLocal,
          "recorded, nothing to do");

    CHECK(reads(kGoodRun, back, error) && !back.followUps.recorded, "an older build's file: no follow-ups");
    auto with = [](const std::string &extra) {
        std::string json = kGoodRun;
        json.insert(json.size() - 1, extra);
        return json;
    };
    CHECK(reads(with(R"(,"swap_after":true)"), back, error) && !back.followUps.recorded,
          "swap_after alone: no follow-ups, still parses");
    CHECK(reads(with(R"(,"delete_after":true)"), back, error) && !back.followUps.recorded,
          "delete_after alone: no follow-ups");
    CHECK(reads(with(R"(,"swap_after":1,"delete_after":0)"), back, error) && !back.followUps.recorded,
          "numbers are not booleans: no follow-ups, still parses");
    CHECK(reads(with(R"(,"swap_after":"true","delete_after":"false")"), back, error) &&
              !back.followUps.recorded,
          "strings are not booleans");
    CHECK(reads(with(R"(,"swap_after":null,"delete_after":null)"), back, error) && !back.followUps.recorded,
          "null is not a choice");
    CHECK(reads(with(R"(,"swap_after":false,"delete_after":true)"), back, error) && back.followUps.recorded &&
              !back.followUps.swap && !back.followUps.deleteLocal,
          "a hand-written delete without swap reads as off");

    // The provisional file carries them, and so does its rewrite with the
    // pid (startRunOnQueue copies the provisional one).
    RunFile p;
    p.provisional = true;
    p.ids = {"itk_00000010"};
    p.output = runOutputName("execute-pf");
    p.followUps = RunFollowUps{true, true, true};
    CHECK(reads(formatRunFile(p), back, error) && back.provisional && back.followUps.deleteLocal,
          "a provisional run file keeps them");
    RunFile full = p;
    full.provisional = false;
    full.pid = 4242;
    full.start = start;
    CHECK(reads(formatRunFile(full), back, error) && !back.provisional && back.followUps.recorded &&
              back.followUps.swap && back.followUps.deleteLocal,
          "the full rewrite keeps them");
}

// A run file written before the spawn has no pid.
TEST(provisional) {
    g_context = "provisional";
    RunFile p;
    p.command = CliCommand::Execute;
    p.provisional = true;
    p.ids = {"itk_00000010"};
    p.rootPaths = {"/income/dump/Fixture Artist - Approved Album"};
    p.output = runOutputName("execute-p");
    const std::string text = formatRunFile(p);
    CHECK(text.find("\"pid\"") == std::string::npos && text.find("start_sec") == std::string::npos &&
              text.find("start_usec") == std::string::npos,
          "no pid and no start time on disk");
    RunFile back;
    std::string error;
    CHECK(reads(text, back, error) && back.provisional && back.pid == 0 && back.ids == p.ids &&
              back.rootPaths == p.rootPaths,
          "it parses back as provisional, with ids and root paths");
    CHECK(reads(kGoodRun, back, error) && !back.provisional, "a full run file is not provisional");
    CHECK(parseFails(R"({"format":1,"command":"execute","start_sec":1794791491,"start_usec":1,"ids":["itk_00000010"],"output":"execute-x.json"})",
                     "pid"),
          "a start time without a pid is malformed");
    CHECK(parseFails(R"({"format":1,"command":"execute","pid":4242,"ids":["itk_00000010"],"output":"execute-x.json"})",
                     "start_sec"),
          "a pid without a start time is malformed");
    CHECK(parseFails(R"({"format":1,"command":"execute","pid":null,"start_sec":null,"start_usec":null,"ids":["itk_00000010"],"output":"execute-x.json"})",
                     "pid"),
          "null is not absent");
}

// Tag writes: the tagwrite- stem and its run file.
TEST(tagWrites) {
    g_context = "tagwrite-runs";
    std::string stem;
    RunFileKind kind;
    CHECK(parseRunFileName("tagwrite-20261209-101500-123.run", stem, kind) && kind == RunFileKind::Run &&
              stem == "tagwrite-20261209-101500-123" && isTagWriteStem(stem) && isRunStem(stem),
          "a tagwrite run file");
    CHECK(!isTagWriteStem("execute-x") && isRunStem("execute-x"), "execute stems are not tag stems");
    CHECK(!parseRunFileName("tagwrite-.json", stem, kind), "an empty token is not ours");
    CHECK(!parseRunFileName("tagchoices-3.json", stem, kind), "the choices file is not a run file");
    for (TagWriteForm form : {TagWriteForm::Store, TagWriteForm::Write, TagWriteForm::Undo, TagWriteForm::Clear,
                              TagWriteForm::Recover}) {
        TagWriteForm back = TagWriteForm::Store;
        CHECK(parseTagWriteFormWord(tagWriteFormWord(form), back) && back == form, tagWriteFormWord(form));
    }
    TagWriteForm ignored;
    CHECK(!parseTagWriteFormWord("all-better", ignored), "no other form word");

    RunFile f;
    f.command = CliCommand::TagApply;
    f.tagForm = TagWriteForm::Undo;
    f.pid = 4242;
    f.start = ProcessStartTime{1794791491, 5};
    f.ids = {"itk_00000012"};
    f.undoId = "u_000000120001";
    f.label = "Fixture Artist â Fixture Album";
    f.output = runOutputName("tagwrite-a");
    const std::string text = formatRunFile(f);
    CHECK(text.find("\"command\":\"tag-apply\"") != std::string::npos && text.find("\"form\":\"undo\"") != std::string::npos,
          "command and form written");
    RunFile back;
    std::string error;
    CHECK(reads(text, back, error) && back.command == CliCommand::TagApply && back.tagForm == TagWriteForm::Undo &&
              back.ids == f.ids && back.undoId == f.undoId && back.label == f.label && back.releaseDir.empty(),
          "a tag run file parses back");

    f.tagForm = TagWriteForm::Write;
    f.ids.clear();
    f.releaseDir = "/Volumes/music/fixture-library/Fixture Artist/Fixture Album";
    CHECK(reads(formatRunFile(f), back, error) && back.ids.empty() && back.releaseDir == f.releaseDir &&
              back.undoId.empty(),
          "by release dir, no undo id outside the undo form");
    f.releaseDir.clear();
    CHECK(!reads(formatRunFile(f), back, error) && error.find("ids") != std::string::npos,
          "neither an id nor a release dir");
    f.ids = {"itk_00000012", "itk_00000013"};
    CHECK(!reads(formatRunFile(f), back, error), "two ids: one release only");
    f.ids = {"itk_00000012"};
    f.output = runOutputName("execute-a");
    CHECK(!reads(formatRunFile(f), back, error) && error.find("execute-") != std::string::npos,
          "a tag-apply run naming an execute- output");
    RunFile ex = sampleRun(4242, ProcessStartTime{1794791491, 5}, "tagwrite-b");
    CHECK(!reads(formatRunFile(ex), back, error) && error.find("tagwrite-") != std::string::npos,
          "an execute run naming a tagwrite- output");
    const char *kTag = R"({"format":1,"command":"tag-apply","form":"write","pid":4242,"start_sec":1794791491,)"
                       R"("start_usec":5,"ids":["itk_00000012"],"output":"tagwrite-x.json"})";
    CHECK(reads(kTag, back, error), "the base tag run parses");
    CHECK(parseFails(withField(kTag, "form", "\"all-better\""), "form"), "an unknown form");
    CHECK(parseFails(withField(kTag, "form", "3"), "form"), "a form that is not a string");
    std::string relative = std::string(kTag);
    relative.insert(relative.size() - 1, R"(,"release_dir":"music/x")");
    CHECK(parseFails(relative, "release_dir"), "a relative release dir");
}
