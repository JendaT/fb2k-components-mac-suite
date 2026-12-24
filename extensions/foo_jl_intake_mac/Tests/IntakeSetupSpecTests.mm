//
//  IntakeSetupSpecTests.mm
//  foo_jl_intake_mac
//
//  Unit tests for IntakeSetupSpec (doc 04 "Setup"): the spec JSON byte for
//  byte, every lexical check of the sheet and of maps-only mode, the disk
//  facts against a synthetic mount table, the defaults, cleanTypedPath, and
//  the spec files (name, O_EXCL, mode 0600, the dead-pid sweep). Files go to
//  temp folders only.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakeCommandArgs.mm src/Core/IntakeSettingsParse.mm src/Core/IntakePath.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeSetupSpec.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <spawn.h>

using namespace intake;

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

id parseJson(const std::string &text) {
    NSData *data = [NSData dataWithBytes:text.data() length:text.size()];
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}

// A pid that existed and has been reaped.
pid_t deadPid() {
    pid_t pid = 0;
    char *argv[] = {(char *)"/usr/bin/true", nullptr};
    char *envp[] = {nullptr};
    if (posix_spawn(&pid, "/usr/bin/true", nullptr, nullptr, argv, envp) != 0) return 0;
    int status = 0;
    waitpid(pid, &status, 0);
    return pid;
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

    NSDictionary *round = parseJson(json);
    CHECK([round isKindOfClass:[NSDictionary class]], "valid JSON");
    CHECK(round[@"hires_library"] == [NSNull null], "hires_library null");
    NSArray *income = round[@"income"];
    CHECK(income.count == 2 && [income[1][@"path"] isEqualToString:@"/Users/x/Music/a \"quoted\" dir"],
          "a quote survives the round trip");
    NSData *nameBytes = [income[1][@"name"] dataUsingEncoding:NSUTF8StringEncoding];
    CHECK(nameBytes.length == strlen("Cafe\xCC\x81 drop") &&
              memcmp(nameBytes.bytes, "Cafe\xCC\x81 drop", nameBytes.length) == 0,
          "and the NFD bytes too");

    s.hiresLibrary = "/Volumes/music/fixture-library/music.uhq";
    NSDictionary *withHires = parseJson(setupSpecJson(s));
    CHECK([withHires[@"hires_library"] isEqualToString:@"/Volumes/music/fixture-library/music.uhq"], "hires set");

    SetupSpec ctl = goodSpec();
    ctl.income[0].name = std::string("a\x01" "b");
    CHECK(setupSpecJson(ctl).find("a\\u0001b") != std::string::npos, "control characters escaped");
    CHECK(parseJson(setupSpecJson(ctl)) != nil, "and still JSON");

    SetupSpec typed = goodSpec();
    typed.library += "/";
    typed.income[0].path += "/";
    const SetupSpec cleaned = cleanedSetupSpec(typed);
    CHECK(cleaned.library == goodSpec().library && cleaned.income[0].path == goodSpec().income[0].path,
          "cleanedSetupSpec drops one trailing slash from every path");
}

static void testLexical() {
    g_context = "lexical";
    CHECK(lexicalSetupProblems(goodSpec(), kRules).empty(), "a good spec has no problems");

    SetupSpec s = goodSpec();
    s.income.clear();
    CHECK(hasProblem(lexicalSetupProblems(s, kRules), SetupField::Income, -1, kSetupNoIncomeText), "no income folder");

    auto rowProblem = [](const std::string &name, const std::string &path = "/Users/x/Music/in") {
        SetupSpec t = goodSpec();
        t.income.push_back({name, path, "web"});
        return problemsFor(lexicalSetupProblems(t, kRules), SetupField::Income);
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
    std::vector<SetupProblem> dup = lexicalSetupProblems(nfd, kRules);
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
    CHECK(hasProblem(lexicalSetupProblems(s, kRules), SetupField::Library, -1, kSetupPathText), "library required");
    s.library = "music.hq";
    CHECK(onlyText(problemsFor(lexicalSetupProblems(s, kRules), SetupField::Library)) == kSetupPathText,
          "a relative library");
    s = goodSpec();
    s.hiresLibrary = "";
    CHECK(problemsFor(lexicalSetupProblems(s, kRules), SetupField::HiresLibrary).empty(), "hi-res empty: same as library");
    s.hiresLibrary = "/Volumes/music/../uhq";
    CHECK(onlyText(problemsFor(lexicalSetupProblems(s, kRules), SetupField::HiresLibrary)) == kSetupPathText,
          "a hi-res library with ..");
    s = goodSpec();
    s.journalPath = "";
    CHECK(onlyText(problemsFor(lexicalSetupProblems(s, kRules), SetupField::Journal)) == kSetupPathText,
          "journal required");
    CHECK(setupProblemLine(problemsFor(lexicalSetupProblems(s, kRules), SetupField::Journal)[0]) == kSetupPathText,
          "a field's line has no row");

    g_context = "lexical-rules";
    auto rulesProblems = [](const SetupSpec &spec, const std::string &rules) {
        return problemsFor(lexicalSetupProblems(spec, rules), SetupField::Rules);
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
    CHECK(lexicalTreeProblems({"/Volumes/music/fixture-library/music.hq"}, incomes, kRules).empty(), "a good tree");
    CHECK(lexicalTreeProblems({"/Volumes/music/fixture-library/music.hq", ""}, incomes, kRules).empty(),
          "hi-res empty: same as library");
    CHECK(onlyText(lexicalTreeProblems({""}, incomes, kRules)) == kSetupPathText, "library required");
    CHECK(onlyText(lexicalTreeProblems({"/"}, incomes, kRules)) == kSetupPathText, "not the root folder");
    std::vector<SetupProblem> t = lexicalTreeProblems({"/Volumes/music"}, incomes, kRules);
    CHECK(t.size() == 1 && t[0].field == SetupField::Library && t[0].text == kSetupTreeIncomeText,
          "a library folder that holds an income folder");
    t = lexicalTreeProblems({"/Volumes/music/fixture-library/music.hq", "/Users/x/Music/fixture-income"}, incomes, kRules);
    CHECK(t.size() == 1 && t[0].field == SetupField::HiresLibrary && t[0].text == kSetupTreeIncomeText,
          "a hi-res folder that is an income folder");
    t = lexicalTreeProblems({"/Users/x"}, {}, kRules);
    CHECK(t.size() == 1 && t[0].text ==
                               "The rules folder /Users/x/.config/intake/rules is inside this library folder. Move the "
                               "rules first.",
          "the saved rules folder inside a library folder");
    CHECK(lexicalTreeProblems({"/Users/x/.config/intake/rules/sub"}, {}, kRules).empty(),
          "a tree inside the rules folder is not this check");
}

static void testDiskFacts() {
    g_context = "disk";
    const std::string dir = mock::newDir("disk");
    const std::string file = dir + "/journal.ndjson";
    mock::writeFile(file, "x");
    const std::vector<MountEntry> none;
    CHECK(diskFactFor(dir, none).kind == DiskKind::Folder && diskFactFor(dir, none).unmountedVolume.empty(), "a folder");
    CHECK(diskFactFor(file, none).kind == DiskKind::Other, "a file");
    CHECK(diskFactFor(dir + "/missing", none).kind == DiskKind::Missing, "missing");
    CHECK(diskFactFor(file + "/below", none).kind == DiskKind::Missing, "below a file: missing (ENOTDIR)");

    // An entry that exists in /Volumes (the boot volume's link, usually):
    // without it in the mount table nothing is stat'ed.
    std::string present;
    for (const std::string &name : mock::listDir("/Volumes")) {
        if (!name.empty() && name[0] != '.') {
            present = name;
            break;
        }
    }
    if (!present.empty()) {
        DiskFact fact = diskFactFor("/Volumes/" + present, none);
        CHECK(fact.unmountedVolume == present && fact.kind == DiskKind::Missing,
              "a volume missing from the mount table: not stat'ed, though the entry exists");
    }
    DiskFact fact = diskFactFor("/Volumes/fixture-share-not-here/music/fixture-library", none);
    CHECK(fact.unmountedVolume == "fixture-share-not-here" && fact.kind == DiskKind::Missing, "an unmounted share");
    CHECK(diskProblemText(SetupField::Library, fact) == "The volume fixture-share-not-here is not mounted.",
          "its text");
    CHECK(unmountedVolumeOf("/volumes/Share/x", none) == "Share", "/Volumes in any case");
    CHECK(unmountedVolumeOf("/System/Volumes/Data/Volumes/Share/x", none) == "Share", "the Data volume's spelling");
    MountEntry share;
    share.mountPoint = "/Volumes/Share";
    CHECK(unmountedVolumeOf("/Volumes/Share/x", {share}).empty(), "a mounted share");
    CHECK(unmountedVolumeOf("/Volumes/Share", {share}).empty(), "the mount point itself");
    CHECK(unmountedVolumeOf("/Volumes/Share-1/x", {share}) == "Share-1", "another name is another volume");
    CHECK(unmountedVolumeOf("/Users/x/Volumes/Share", none).empty(), "only at the top");
    CHECK(unmountedVolumeOf("/Volumes", none).empty(), "/Volumes itself is no volume");
    DiskFact mounted = diskFactFor("/Volumes/Share/fixture-library", {share});
    CHECK(mounted.unmountedVolume.empty() && mounted.kind == DiskKind::Missing, "mounted: stat'ed (and missing here)");

    DiskFact folder;
    folder.kind = DiskKind::Folder;
    DiskFact other;
    other.kind = DiskKind::Other;
    DiskFact missing;
    CHECK(diskProblemText(SetupField::Income, folder).empty() && diskProblemText(SetupField::Library, folder).empty() &&
              diskProblemText(SetupField::HiresLibrary, folder).empty(),
          "folders are fine for income and library");
    CHECK(diskProblemText(SetupField::Income, missing) == "Not found, or not a folder." &&
              diskProblemText(SetupField::Library, other) == "Not found, or not a folder.",
          "anything else is not");
    CHECK(diskProblemText(SetupField::Journal, folder) == "This is a folder; the journal is a file.",
          "a journal that is a folder");
    CHECK(diskProblemText(SetupField::Journal, missing).empty() && diskProblemText(SetupField::Journal, other).empty(),
          "a missing journal is made at the first placement");
}

static void testDefaults() {
    g_context = "defaults";
    CHECK(defaultIncomeName("/Users/x/Music/fixture-income") == "fixture-income", "the last component");
    CHECK(defaultIncomeName("/Users/x/Music/fixture-income/") == "fixture-income", "after a trailing slash");
    CHECK(defaultIncomeName("/") == "", "the root folder has no name");
    CHECK(defaultJournalPath("/Volumes/music/fixture-library/music.hq") ==
              "/Volumes/music/fixture-library/music.meta/intake-journal.ndjson",
          "next to the library");
    CHECK(defaultJournalPath("/Volumes/music") == "/Volumes/music/music.meta/intake-journal.ndjson",
          "a library at a share's root: inside it");
    CHECK(defaultJournalPath("/volumes/music") == "/volumes/music/music.meta/intake-journal.ndjson",
          "/Volumes in any case");
    CHECK(defaultJournalPath("/x") == "/x/music.meta/intake-journal.ndjson", "a library at /x: inside it");
    CHECK(defaultJournalPath("/x/y") == "/x/music.meta/intake-journal.ndjson", "/x/y: next to it");
    CHECK(defaultJournalPath("/x/y/") == "/x/music.meta/intake-journal.ndjson", "after cleanTypedPath");
    CHECK(defaultJournalPath("").empty() && defaultJournalPath("/").empty() && defaultJournalPath("lib").empty() &&
              defaultJournalPath("/x/../y").empty(),
          "no default for an unusable library");
    CHECK(defaultRulesDir("/Users/x") == "/Users/x/.config/intake/rules", "the rules folder");
    CHECK(defaultRulesDir("").empty(), "no home, no default");

    CHECK(cleanTypedPath("/a/b/") == "/a/b", "one trailing slash dropped");
    CHECK(cleanTypedPath("/a/b//") == "/a/b/", "only one");
    CHECK(cleanTypedPath("/") == "/", "not from / itself");
    CHECK(cleanTypedPath(" /a ") == " /a ", "nothing else: spaces stay");
    CHECK(cleanTypedPath("") == "", "empty stays empty");

    SetupSpec s = goodSpec();
    CHECK(setupTrees(s) == std::vector<std::string>({s.library}), "one tree without a hi-res library");
    s.hiresLibrary = s.library + "/";
    CHECK(setupTrees(s).size() == 1, "a hi-res library equal to the library adds no tree");
    s.hiresLibrary = "/Volumes/music/fixture-library/music.uhq";
    CHECK(setupTrees(s) == std::vector<std::string>({goodSpec().library, s.hiresLibrary}), "two trees");
    CHECK(setupSourceTypes() == std::vector<std::string>({"web", "soulseek", "manual"}) &&
              SetupIncome().sourceType == "web",
          "the types, new rows get web");
}

static void testSpecFiles() {
    g_context = "spec-files";
    const pid_t self = getpid();
    CHECK(setupSpecFileName(4242, 7) == "setupspec-4242-7.json", "the name");
    CHECK(isSetupSpecFileName(setupSpecFileName(self, 1)), "a name it makes is one");
    CHECK(setupSpecFilePid("setupspec-4242-7.json") == 4242, "its pid");
    CHECK(setupSpecFilePid("setupspec-99999999999-7.json") == 0, "a pid too large");
    CHECK(setupSpecFilePid("intake-4242-1-1.out") == 0, "not a spec file");

    const std::string base = mock::newDir("spec");
    const std::string dir = base + "/cache";  // made by the first write
    std::string error;
    const std::string name = setupSpecFileName(self, 1);
    CHECK(writeSetupSpecFile(dir, name, "{\"a\":1}", error) && error.empty(), "written");
    struct stat st;
    CHECK(stat(dir.c_str(), &st) == 0 && (st.st_mode & 0777) == 0700, "the folder is made 0700");
    CHECK(stat((dir + "/" + name).c_str(), &st) == 0 && (st.st_mode & 0777) == 0600, "the file is 0600");
    CHECK(mock::readFile(dir + "/" + name) == "{\"a\":1}", "its content");
    CHECK(!writeSetupSpecFile(dir, name, "{\"b\":2}", error) && !error.empty(), "O_EXCL: never over a file");
    CHECK(mock::readFile(dir + "/" + name) == "{\"a\":1}", "the first content stays");
    CHECK(!writeSetupSpecFile(dir, "spec.json", "{}", error), "only setup spec file names");
    CHECK(!writeSetupSpecFile("", setupSpecFileName(self, 2), "{}", error), "no folder");
    symlink((dir + "/target").c_str(), (dir + "/" + setupSpecFileName(self, 3)).c_str());
    CHECK(!writeSetupSpecFile(dir, setupSpecFileName(self, 3), "{}", error) && !mock::fileExists(dir + "/target"),
          "never through a symlink");
    unlink((dir + "/" + setupSpecFileName(self, 3)).c_str());

    const pid_t dead = deadPid();
    CHECK(dead > 0 && mock::pidGone(dead), "a dead pid for the sweep");
    const std::string deadName = setupSpecFileName(dead, 99);
    mock::writeFile(dir + "/" + deadName, "{}", 0600);
    mock::writeFile(dir + "/" + setupSpecFileName(1, 5), "{}", 0600);  // launchd: alive (EPERM)
    mock::writeFile(dir + "/" + deadName + ".bak", "{}", 0600);
    mock::writeFile(dir + "/intake-" + std::to_string(dead) + "-1-1.out", "", 0600);
    mkdir((dir + "/" + setupSpecFileName(dead, 100)).c_str(), 0700);
    CHECK_EQ(sweepSetupSpecFiles(dir), 1, "one file swept");
    CHECK(!mock::fileExists(dir + "/" + deadName), "the dead pid's file is gone");
    CHECK(mock::fileExists(dir + "/" + name), "this process's file stays");
    CHECK(mock::fileExists(dir + "/" + setupSpecFileName(1, 5)), "a live pid's file stays");
    CHECK(mock::fileExists(dir + "/" + deadName + ".bak") &&
              mock::fileExists(dir + "/intake-" + std::to_string(dead) + "-1-1.out"),
          "other names stay");
    CHECK(mock::fileExists(dir + "/" + setupSpecFileName(dead, 100)), "a folder with the name stays");
    CHECK_EQ(sweepSetupSpecFiles(base + "/missing"), 0, "a missing folder: nothing");

    CHECK(removeSetupSpecFile(dir, name) && !mock::fileExists(dir + "/" + name), "removed");
    CHECK(!removeSetupSpecFile(dir, name), "twice: nothing");
    CHECK(!removeSetupSpecFile(dir, deadName + ".bak") && mock::fileExists(dir + "/" + deadName + ".bak"),
          "only spec file names are removed");
}

static void testTopLevelListing() {
    g_context = "listing";
    const std::string root = mock::newDir("listing");
    for (const char *name : {"[Ambient]", "[Jazz]", ".hidden", "@eaDir", "#recycle", "#snapshot", "Artist"}) {
        mkdir((root + "/" + name).c_str(), 0700);
    }
    mock::writeFile(root + "/notes.txt", "x");
    symlink((root + "/[Jazz]").c_str(), (root + "/link").c_str());
    TopLevelListing listing = listTopLevelFolders(root);
    CHECK(listing.ok && listing.error.empty(), "read");
    CHECK(listing.names == std::vector<std::string>({"Artist", "[Ambient]", "[Jazz]"}),
          "folders only, sorted, skipping hidden and NAS names, files and symlinks");
    listing = listTopLevelFolders(root + "/missing");
    CHECK(!listing.ok && !listing.error.empty() && listing.names.empty(), "a missing root");
}

int main(void) {
    @autoreleasepool {
        testJson();
        testLexical();
        testDiskFacts();
        testDefaults();
        testSpecFiles();
        testTopLevelListing();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
