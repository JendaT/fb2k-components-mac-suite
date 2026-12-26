//
//  IntakeSetupSpecTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeSetupSpec (doc 04 "Setup"): the spec JSON byte for
//  byte, every lexical check of the sheet and of maps-only mode, the disk
//  facts against a synthetic mount table, the defaults, cleanTypedPath, the
//  spec files' names and which are left over, and the names the layout skips.
//

#include "common/Json.h"
#include "intake/IntakeSetupSpec.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using jl::Json;

namespace {

SetupSpec goodSpec() {
    SetupSpec s;
    s.income = {{"fixture-income", "/Users/x/Music/fixture-income", "web"}};
    s.library = "/Volumes/music/fixture-library/music.hq";
    s.journalPath = "/Volumes/music/fixture-library/music.meta/intake-journal.ndjson";
    return s;
}

const std::string kRules = "/Users/x/.config/intake/rules";

bool hasProblem(const std::vector<SetupProblem> &problems, SetupField field, int row, const std::string &text) {
    for (const SetupProblem &p : problems) {
        if (p.field == field && p.row == row && p.text == text) return true;
    }
    return false;
}

std::string onlyText(const std::vector<SetupProblem> &problems) {
    return problems.size() == 1 ? problems[0].text : std::string("<") + std::to_string(problems.size()) + ">";
}

// Null when it is not JSON.
Json parsed(const std::string &text) {
    const auto json = jl::parseJson(text);
    return json ? json.value() : Json();
}

} // anonymous namespace

static void testJson() {
    g_context = "json";
    SetupSpec s = goodSpec();
    // An NFD name (e + combining acute) and a path with a quote and a slash.
    s.income.push_back({"Cafe\xCC\x81 drop", "/Users/x/Music/a \"quoted\" dir", "soulseek"});
    const std::string json = setupSpecJson(s);
    CHECK(json ==
              "{\"income\":[{\"name\":\"fixture-income\",\"path\":\"/Users/x/Music/fixture-income\",\"source_type\":\"web\"},"
              "{\"name\":\"Cafe\xCC\x81 drop\",\"path\":\"/Users/x/Music/a \\\"quoted\\\" dir\",\"source_type\":\"soulseek\"}],"
              "\"library\":\"/Volumes/music/fixture-library/music.hq\",\"hires_library\":null,"
              "\"journal_path\":\"/Volumes/music/fixture-library/music.meta/intake-journal.ndjson\"}",
          "the contract's keys in order, paths byte for byte, hires null, \"/\" not escaped");
    CHECK(json.find("Cafe\xCC\x81") != std::string::npos, "the NFD name is kept as written");

    const Json round = parsed(json);
    CHECK(round.asObject() != nullptr, "valid JSON");
    CHECK(round.find("hires_library") && round.find("hires_library")->isNull(), "hires_library null");
    const Json::Array income = round.find("income") ? *round.find("income")->asArray() : Json::Array();
    CHECK(income.size() == 2 && income[1].stringOr("path") == "/Users/x/Music/a \"quoted\" dir",
          "a quote survives the round trip");
    CHECK(income.size() == 2 && income[1].stringOr("name") == "Cafe\xCC\x81 drop", "and the NFD bytes too");

    s.hiresLibrary = "/Volumes/music/fixture-library/music.uhq";
    CHECK(parsed(setupSpecJson(s)).stringOr("hires_library") == "/Volumes/music/fixture-library/music.uhq", "hires set");

    SetupSpec ctl = goodSpec();
    ctl.income[0].name = std::string("a\x01" "b");
    CHECK(setupSpecJson(ctl).find("a\\u0001b") != std::string::npos, "control characters escaped");
    CHECK(parsed(setupSpecJson(ctl)).asObject() != nullptr, "and still JSON");
    ctl.income[0].name = "\x1f\x10\x0f";
    CHECK(setupSpecJson(ctl).find("\"\\u001f\\u0010\\u000f\"") != std::string::npos, "as four hex digits");

    SetupSpec typed = goodSpec();
    typed.library += "/";
    typed.income[0].path += "/";
    const SetupSpec cleaned = cleanedSetupSpec(typed, kPosix);
    CHECK(cleaned.library == goodSpec().library && cleaned.income[0].path == goodSpec().income[0].path,
          "cleanedSetupSpec drops one trailing slash from every path");
}

static void testLexical() {
    g_context = "lexical";
    CHECK(lexicalSetupProblems(goodSpec(), kRules, kPosix).empty(), "a good spec has no problems");

    SetupSpec s = goodSpec();
    s.income.clear();
    CHECK(hasProblem(lexicalSetupProblems(s, kRules, kPosix), SetupField::Income, -1, kSetupNoIncomeText), "no income folder");

    auto rowProblem = [](const std::string &name, const std::string &path = "/Users/x/Music/in") {
        SetupSpec t = goodSpec();
        t.income.push_back({name, path, "web"});
        return problemsFor(lexicalSetupProblems(t, kRules, kPosix), SetupField::Income);
    };
    CHECK(onlyText(rowProblem("")) == kSetupNameEmptyText, "name empty");
    CHECK(rowProblem("")[0].row == 1, "the row of the problem");
    CHECK(rowProblem(std::string(64, 'a')).empty(), "64 characters: fine");
    CHECK(onlyText(rowProblem(std::string(65, 'a'))) == kSetupNameLongText, "65 characters");
    std::string accented;
    for (int i = 0; i < 64; i++) accented += "\xC3\xA9";  // 64 code points, 128 bytes
    CHECK(rowProblem(accented).empty(), "64 code points of two bytes each: fine");
    CHECK(onlyText(rowProblem(accented + "x")) == kSetupNameLongText, "65 code points");
    CHECK(onlyText(rowProblem("a/b")) == kSetupNameCharsText, "a slash");
    CHECK(onlyText(rowProblem("a\tb")) == kSetupNameCharsText, "a tab");
    CHECK(onlyText(rowProblem("a\x7f" "b")) == kSetupNameCharsText, "DEL");
    CHECK(onlyText(rowProblem("a\xC2\x85" "b")) == kSetupNameCharsText, "a C1 control (NEL)");
    CHECK(rowProblem("a\xC2\xA0" "b").empty(), "U+00A0 is no control character");
    CHECK(onlyText(rowProblem("-x")) == kSetupNameDashText, "a leading dash");
    CHECK(rowProblem("x-").empty(), "a dash later is fine");
    CHECK(onlyText(rowProblem("fixture-income")) == "Two folders are named \"fixture-income\".", "a repeat");
    SetupSpec nfd = goodSpec();
    nfd.income = {{"Caf\xC3\xA9", "/Users/x/Music/a", "web"}, {"Cafe\xCC\x81", "/Users/x/Music/b", "web"}};
    std::vector<SetupProblem> dup = lexicalSetupProblems(nfd, kRules, kPosix);
    CHECK(dup.size() == 1 && dup[0].row == 1 && dup[0].text == "Two folders are named \"Cafe\xCC\x81\".",
          "a repeat after NFC, on the second row");
    CHECK(onlyText(rowProblem("in", "Music/in")) == kSetupPathText, "a relative income path");
    CHECK(onlyText(rowProblem("in", "/Users/x/../in")) == kSetupPathText, "an income path with ..");
    CHECK(onlyText(rowProblem("in", "/Users/x/./in")) == kSetupPathText, "an income path with .");
    CHECK(onlyText(rowProblem("in", "/Users//x")) == kSetupPathText, "an income path with //");
    CHECK(rowProblem("in", "/Users/x/Music/in/").empty(), "one trailing slash is dropped, not a problem");
    CHECK(onlyText(rowProblem("in", "/Users/x/Music/in//")) == kSetupPathText, "only one is dropped");
    CHECK(onlyText(rowProblem("", "relative")) == kSetupNameEmptyText, "one problem per row: the name first");
    CHECK(setupProblemLine(rowProblem("-x")[0]) == "Row 2: Names cannot start with \"-\".", "the row's line");

    s = goodSpec();
    s.library = "";
    CHECK(hasProblem(lexicalSetupProblems(s, kRules, kPosix), SetupField::Library, -1, kSetupPathText), "library required");
    s.library = "music.hq";
    CHECK(onlyText(problemsFor(lexicalSetupProblems(s, kRules, kPosix), SetupField::Library)) == kSetupPathText,
          "a relative library");
    s = goodSpec();
    s.hiresLibrary = "";
    CHECK(problemsFor(lexicalSetupProblems(s, kRules, kPosix), SetupField::HiresLibrary).empty(), "hi-res empty: same as library");
    s.hiresLibrary = "/Volumes/music/../uhq";
    CHECK(onlyText(problemsFor(lexicalSetupProblems(s, kRules, kPosix), SetupField::HiresLibrary)) == kSetupPathText,
          "a hi-res library with ..");
    s = goodSpec();
    s.journalPath = "";
    CHECK(onlyText(problemsFor(lexicalSetupProblems(s, kRules, kPosix), SetupField::Journal)) == kSetupPathText,
          "journal required");
    CHECK(setupProblemLine(problemsFor(lexicalSetupProblems(s, kRules, kPosix), SetupField::Journal)[0]) == kSetupPathText,
          "a field's line has no row");

    g_context = "lexical-rules";
    auto rulesProblems = [](const SetupSpec &spec, const std::string &rules) {
        return problemsFor(lexicalSetupProblems(spec, rules, kPosix), SetupField::Rules);
    };
    CHECK(onlyText(rulesProblems(goodSpec(), "")) == kSetupPathText, "no rules folder");
    CHECK(onlyText(rulesProblems(goodSpec(), "/")) == kSetupPathText, "the root folder");
    CHECK(onlyText(rulesProblems(goodSpec(), "rules")) == kSetupPathText, "relative");
    CHECK(onlyText(rulesProblems(goodSpec(), "/Users/x/./rules")) == kSetupPathText, "with .");
    CHECK(rulesProblems(goodSpec(), kRules + "/").empty(), "one trailing slash is fine");
    CHECK(onlyText(rulesProblems(goodSpec(), "/Users/x/Music/fixture-income")) == kSetupRulesInsideText,
          "the rules folder is an income folder");
    CHECK(onlyText(rulesProblems(goodSpec(), "/Users/x/Music/fixture-income/rules")) == kSetupRulesInsideText,
          "inside an income folder");
    CHECK(onlyText(rulesProblems(goodSpec(), "/Volumes/music/fixture-library/music.hq/.rules")) ==
              kSetupRulesInsideText,
          "inside the library");
    SetupSpec withHires = goodSpec();
    withHires.hiresLibrary = "/Volumes/music/fixture-library/music.uhq";
    CHECK(onlyText(rulesProblems(withHires, "/Volumes/music/fixture-library/music.uhq")) == kSetupRulesInsideText,
          "the hi-res library");
    CHECK(rulesProblems(goodSpec(), "/Volumes/music/fixture-library/music.meta/rules").empty(),
          "next to the library is fine");
    CHECK(rulesProblems(goodSpec(), "/Users/x/Music/fixture-income2").empty(), "a shared name prefix is not inside");
    SetupSpec nfdIncome = goodSpec();
    nfdIncome.income[0].path = "/Users/x/Music/Cafe\xCC\x81";
    CHECK(onlyText(rulesProblems(nfdIncome, "/Users/x/Music/Caf\xC3\xA9/rules")) == kSetupRulesInsideText,
          "compared as NFC match keys");
    CHECK(onlyText(rulesProblems(goodSpec(), "/Users/x/Music/fixture-income/")) == kSetupRulesInsideText,
          "after cleanTypedPath");

    g_context = "lexical-trees";
    const std::vector<std::string> incomes = {"/Users/x/Music/fixture-income", "/Volumes/music/drop"};
    CHECK(lexicalTreeProblems({"/Volumes/music/fixture-library/music.hq"}, incomes, kRules, kPosix).empty(), "a good tree");
    CHECK(lexicalTreeProblems({"/Volumes/music/fixture-library/music.hq", ""}, incomes, kRules, kPosix).empty(),
          "hi-res empty: same as library");
    CHECK(onlyText(lexicalTreeProblems({""}, incomes, kRules, kPosix)) == kSetupPathText, "library required");
    CHECK(onlyText(lexicalTreeProblems({"/"}, incomes, kRules, kPosix)) == kSetupPathText, "not the root folder");
    std::vector<SetupProblem> t = lexicalTreeProblems({"/Volumes/music"}, incomes, kRules, kPosix);
    CHECK(t.size() == 1 && t[0].field == SetupField::Library && t[0].text == kSetupTreeIncomeText,
          "a library folder that holds an income folder");
    t = lexicalTreeProblems({"/Volumes/music/fixture-library/music.hq", "/Users/x/Music/fixture-income"}, incomes, kRules, kPosix);
    CHECK(t.size() == 1 && t[0].field == SetupField::HiresLibrary && t[0].text == kSetupTreeIncomeText,
          "a hi-res folder that is an income folder");
    t = lexicalTreeProblems({"/Users/x"}, {}, kRules, kPosix);
    CHECK(t.size() == 1 && t[0].text ==
                               "The rules folder /Users/x/.config/intake/rules is inside this library folder. Move the "
                               "rules first.",
          "the saved rules folder inside a library folder");
    CHECK(lexicalTreeProblems({"/Users/x/.config/intake/rules/sub"}, {}, kRules, kPosix).empty(),
          "a tree inside the rules folder is not this check");
}

static void testDiskFacts() {
    g_context = "disk";
    const std::vector<MountEntry> none;
    std::vector<std::string> asked;
    const auto missing = [&](const std::string &path) {
        asked.push_back(path);
        return DiskKind::Missing;
    };
    const auto kind = [](DiskKind k) { return [k](const std::string &) { return k; }; };
    CHECK(diskFactFor("/Users/x/a", none, kind(DiskKind::Folder), kPosix).kind == DiskKind::Folder, "a folder");
    CHECK(diskFactFor("/Users/x/a", none, kind(DiskKind::Other), kPosix).kind == DiskKind::Other, "a file");
    DiskFact fact = diskFactFor("/Volumes/fixture-share-not-here/music/fixture-library", none, missing, kPosix);
    CHECK(fact.unmountedVolume == "fixture-share-not-here" && fact.kind == DiskKind::Missing, "an unmounted share");
    CHECK(diskProblemText(SetupField::Library, fact) == "The volume fixture-share-not-here is not mounted.",
          "its text");
    CHECK(asked.empty(), "and nobody looks at the disk");
    CHECK(unmountedVolumeOf("/volumes/Share/x", none, kPosix) == "Share", "/Volumes in any case");
    CHECK(unmountedVolumeOf("/System/Volumes/Data/Volumes/Share/x", none, kPosix) == "Share", "the Data volume's spelling");
    MountEntry share;
    share.mountPoint = "/Volumes/Share";
    CHECK(unmountedVolumeOf("/Volumes/Share/x", {share}, kPosix).empty(), "a mounted share");
    CHECK(unmountedVolumeOf("/Volumes/Share", {share}, kPosix).empty(), "the mount point itself");
    CHECK(unmountedVolumeOf("/Volumes/Share-1/x", {share}, kPosix) == "Share-1", "another name is another volume");
    CHECK(unmountedVolumeOf("/Users/x/Volumes/Share", none, kPosix).empty(), "only at the top");
    CHECK(unmountedVolumeOf("/Volumes", none, kPosix).empty(), "/Volumes itself is no volume");
    DiskFact mounted = diskFactFor("/Volumes/Share/fixture-library", {share}, missing, kPosix);
    CHECK(mounted.unmountedVolume.empty() && mounted.kind == DiskKind::Missing, "mounted: looked at (and missing here)");
    CHECK(asked == std::vector<std::string>({"/Volumes/Share/fixture-library"}), "once");

    DiskFact folder;
    folder.kind = DiskKind::Folder;
    DiskFact other;
    other.kind = DiskKind::Other;
    DiskFact nothing;
    CHECK(diskProblemText(SetupField::Income, folder).empty() && diskProblemText(SetupField::Library, folder).empty() &&
              diskProblemText(SetupField::HiresLibrary, folder).empty(),
          "folders are fine for income and library");
    CHECK(diskProblemText(SetupField::Income, nothing) == "Not found, or not a folder." &&
              diskProblemText(SetupField::Library, other) == "Not found, or not a folder.",
          "anything else is not");
    CHECK(diskProblemText(SetupField::Journal, folder) == "This is a folder; the journal is a file.",
          "a journal that is a folder");
    CHECK(diskProblemText(SetupField::Journal, nothing).empty() && diskProblemText(SetupField::Journal, other).empty(),
          "a missing journal is made at the first placement");
}

static void testDefaults() {
    g_context = "defaults";
    CHECK(defaultIncomeName("/Users/x/Music/fixture-income", kPosix) == "fixture-income", "the last component");
    CHECK(defaultIncomeName("/Users/x/Music/fixture-income/", kPosix) == "fixture-income", "after a trailing slash");
    CHECK(defaultIncomeName("/", kPosix) == "", "the root folder has no name");
    CHECK(defaultJournalPath("/Volumes/music/fixture-library/music.hq", kPosix) ==
              "/Volumes/music/fixture-library/music.meta/intake-journal.ndjson",
          "next to the library");
    CHECK(defaultJournalPath("/Volumes/music", kPosix) == "/Volumes/music/music.meta/intake-journal.ndjson",
          "a library at a share's root: inside it");
    CHECK(defaultJournalPath("/volumes/music", kPosix) == "/volumes/music/music.meta/intake-journal.ndjson",
          "/Volumes in any case");
    CHECK(defaultJournalPath("/x", kPosix) == "/x/music.meta/intake-journal.ndjson", "a library at /x: inside it");
    CHECK(defaultJournalPath("/x/y", kPosix) == "/x/music.meta/intake-journal.ndjson", "/x/y: next to it");
    CHECK(defaultJournalPath("/x/y/", kPosix) == "/x/music.meta/intake-journal.ndjson", "after cleanTypedPath");
    CHECK(defaultJournalPath("", kPosix).empty() && defaultJournalPath("/", kPosix).empty() && defaultJournalPath("lib", kPosix).empty() &&
              defaultJournalPath("/x/../y", kPosix).empty(),
          "no default for an unusable library");
    CHECK(defaultRulesDir("/Users/x", kPosix) == "/Users/x/.config/intake/rules", "the rules folder");
    CHECK(defaultRulesDir("", kPosix).empty(), "no home, no default");

    CHECK(cleanTypedPath("/a/b/", kPosix) == "/a/b", "one trailing slash dropped");
    CHECK(cleanTypedPath("/a/b//", kPosix) == "/a/b/", "only one");
    CHECK(cleanTypedPath("/", kPosix) == "/", "not from / itself");
    CHECK(cleanTypedPath(" /a ", kPosix) == " /a ", "nothing else: spaces stay");
    CHECK(cleanTypedPath("", kPosix) == "", "empty stays empty");

    SetupSpec s = goodSpec();
    CHECK(setupTrees(s, kPosix) == std::vector<std::string>({s.library}), "one tree without a hi-res library");
    s.hiresLibrary = s.library + "/";
    CHECK(setupTrees(s, kPosix).size() == 1, "a hi-res library equal to the library adds no tree");
    s.hiresLibrary = "/Volumes/music/fixture-library/music.uhq";
    CHECK(setupTrees(s, kPosix) == std::vector<std::string>({goodSpec().library, s.hiresLibrary}), "two trees");
    CHECK(setupSourceTypes() == std::vector<std::string>({"web", "soulseek", "manual"}) &&
              SetupIncome().sourceType == "web",
          "the types, new rows get web");
}

static void testSpecFileNames() {
    g_context = "spec-files";
    CHECK(setupSpecFileName(4242, 7) == "setupspec-4242-7.json", "the name");
    CHECK(isSetupSpecFileName(setupSpecFileName(1, 1)), "a name it makes is one");
    CHECK(setupSpecFilePid("setupspec-4242-7.json") == 4242, "its pid");
    CHECK(setupSpecFilePid("setupspec-99999999999-7.json") == 0, "a pid too large");
    CHECK(setupSpecFilePid("intake-4242-1-1.out") == 0, "not a spec file");
    CHECK(setupSpecFilePid("setupspec-2147483647-7.json") == 2147483647 && setupSpecFilePid("setupspec-2147483648-7.json") == 0,
          "the largest pid");

    std::vector<std::int64_t> asked;
    const auto alive = [&](std::int64_t pid) {
        asked.push_back(pid);
        return pid == 1;
    };
    CHECK(isLeftoverSetupSpecFile("setupspec-4242-7.json", 77, alive), "a dead pid's file is left over");
    CHECK(!isLeftoverSetupSpecFile("setupspec-1-5.json", 77, alive), "a live pid's file is not");
    CHECK(asked == std::vector<std::int64_t>({4242, 1}), "by its pid");
    CHECK(!isLeftoverSetupSpecFile("setupspec-4242-7.json", 4242, alive), "nor this process's own");
    CHECK(!isLeftoverSetupSpecFile("setupspec-4242-7.json.bak", 77, alive) &&
              !isLeftoverSetupSpecFile("intake-4242-1-1.out", 77, alive),
          "nor any other name");
    CHECK_EQ(asked.size(), 2, "and nobody asks about those");
}

static void testTopLevelNames() {
    g_context = "listing";
    for (const char *name : {"", ".hidden", "@eaDir", "#recycle", "#snapshot"}) {
        CHECK(isTopLevelNameSkipped(name), "hidden and NAS names are skipped");
    }
    for (const char *name : {"Artist", "[Jazz]", "@eadir", "#recycle 2", "a.b"}) {
        CHECK(!isTopLevelNameSkipped(name), "no others");
    }
}

static void testDrivePathsWithPosix() {
    g_context = "drive";
    for (const std::string path : {"D:\\Music", "D:/Music", "\\\\nas\\music"}) {
        SetupSpec s = goodSpec();
        s.income[0].path = s.library = s.hiresLibrary = s.journalPath = path;
        const std::vector<SetupProblem> problems = lexicalSetupProblems(s, path, kPosix);
        for (SetupField field : {SetupField::Income, SetupField::Library, SetupField::HiresLibrary, SetupField::Journal,
                                 SetupField::Rules}) {
            CHECK(onlyText(problemsFor(problems, field)) == kSetupPathText, "each field asks for a full path");
        }
        CHECK(defaultJournalPath(path, kPosix).empty(), "no journal proposed");
    }
}

static void testWindowsPaths() {
    g_context = "windows";
    CHECK_EQ(cleanTypedPath("D:/Music/", kWindows), "D:\\Music", "one separator at the end goes, and / is written as \\");
    CHECK_EQ(cleanTypedPath("D:\\", kWindows), "D:\\", "a whole drive keeps its own");
    CHECK_EQ(cleanTypedPath("\\\\nas\\music\\", kWindows), "\\\\nas\\music", "a whole share has none");
    CHECK_EQ(cleanTypedPath("Music/x/", kWindows), "Music/x/", "nothing changes in a path that is refused");

    CHECK_EQ(defaultIncomeName("D:\\In\\web\\", kWindows), "web", "the last name");
    CHECK_EQ(defaultIncomeName("\\\\nas\\income", kWindows), "income", "a share's name");
    CHECK_EQ(defaultIncomeName("E:\\", kWindows), "", "a drive has none");

    CHECK_EQ(defaultJournalPath("D:/Music", kWindows), "D:\\music.meta\\intake-journal.ndjson", "beside the library");
    CHECK_EQ(defaultJournalPath("D:\\", kWindows), "D:\\music.meta\\intake-journal.ndjson", "a whole drive: in it");
    CHECK_EQ(defaultJournalPath("\\\\nas\\music", kWindows), "\\\\nas\\music\\music.meta\\intake-journal.ndjson",
             "a whole share: in it");
    CHECK_EQ(defaultJournalPath("\\\\nas\\music\\hq", kWindows), "\\\\nas\\music\\music.meta\\intake-journal.ndjson",
             "a folder of a share: beside it");
    CHECK_EQ(defaultJournalPath("/music", kWindows), "", "no drive: none");
    CHECK_EQ(defaultRulesDir("C:\\Users\\Test", kWindows), "C:\\Users\\Test\\.config\\intake\\rules", "in the profile");

    SetupSpec s;
    s.income = {{"web", "D:/Income/web", "web"}, {"nas", "\\\\nas\\income", "web"}};
    s.library = "D:\\Music";
    s.journalPath = "D:\\music.meta\\intake-journal.ndjson";
    const std::string rules = "C:\\Users\\Test\\.config\\intake\\rules";
    CHECK(lexicalSetupProblems(s, rules, kWindows).empty(), "drive and share paths are fine");
    CHECK(setupSpecJson(cleanedSetupSpec(s, kWindows)).find("\"path\":\"D:\\\\Income\\\\web\"") != std::string::npos,
          "the spec has them with \\");
    CHECK(problemsFor(lexicalSetupProblems(s, "d:/Music/rules", kWindows), SetupField::Rules)[0].text ==
              kSetupRulesInsideText,
          "rules in the library, whatever the case of the drive");
    for (const std::string path : {"/Volumes/music", "C:Music", "\\Music", "Music", "D:\\a\\..\\b", "D:\\a\\\\b"}) {
        SetupSpec bad = s;
        bad.income.resize(1);
        bad.income[0].path = bad.library = bad.hiresLibrary = bad.journalPath = path;
        const std::vector<SetupProblem> problems = lexicalSetupProblems(bad, path, kWindows);
        for (SetupField field : {SetupField::Income, SetupField::Library, SetupField::HiresLibrary, SetupField::Journal,
                                 SetupField::Rules}) {
            CHECK(onlyText(problemsFor(problems, field)) == kSetupPathTextWindows, "each field asks for a full path");
        }
    }

    const std::vector<SetupProblem> holds = lexicalTreeProblems({"D:\\", ""}, {"D:\\Income"}, rules, kWindows);
    CHECK(onlyText(holds) == kSetupTreeIncomeText, "a whole drive holds the income folder");
    CHECK_EQ(onlyText(lexicalTreeProblems({"C:\\", ""}, {}, rules, kWindows)),
             "The rules folder " + rules + " is inside this library folder. Move the rules first.", "or the rules");

    int asked = 0;
    const DiskFact fact = diskFactFor("D:\\Music", {}, [&](const std::string &) { asked++; return DiskKind::Folder; }, kWindows);
    CHECK(fact.kind == DiskKind::Folder && asked == 1 && fact.unmountedVolume.empty(), "the disk is asked once");
}

TEST(suite) {
    testJson();
    testLexical();
    testDiskFacts();
    testDefaults();
    testSpecFileNames();
    testTopLevelNames();
    testDrivePathsWithPosix();
    testWindowsPaths();
}
