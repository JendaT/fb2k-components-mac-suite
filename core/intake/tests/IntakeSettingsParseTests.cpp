//
//  IntakeSettingsParseTests.cpp
//  foo_jl_intake
//
//  The preferences page's checks (PLAN.md B5): the folder list with line
//  numbers and problems (and parseWatchFolders and parseShareLinks, B11,
//  built on it), the texts of the path checks, the bun search directories and
//  candidates, and the environment lookup. The stored switches:
//  confirm_reject, confirm_gc and auto_scan (B12).
//

#include "intake/IntakeSettingsParse.h"
#include "intake/tests/Suite.h"

#include <string>
#include <vector>

using namespace jl::intake;

static void testTrimmed() {
    g_context = "trimmed";
    CHECK(trimmedSetting("  /a b/c \t\r\n") == "/a b/c", "outer whitespace only; inner spaces kept");
    CHECK(trimmedSetting(" \n\t").empty() && trimmedSetting("").empty(), "blank");
}

static void testFolderLines() {
    g_context = "folder-lines";
    const std::vector<FolderLine> lines =
        parseFolderLines("/fixture/a\r\n  /fixture/b \t\n\nrelative/c\r/fixture/a\n~/d\n/\n/./\n/fixture/e", kPosix);
    CHECK_EQ(lines.size(), 8, "every non-blank line");
    if (lines.size() == 8) {
        CHECK(lines[0].line == 1 && lines[0].text == "/fixture/a" && lines[0].problem == FolderLineProblem::None,
              "line 1, ended by \\r\\n");
        CHECK(lines[1].line == 2 && lines[1].text == "/fixture/b" && lines[1].problem == FolderLineProblem::None,
              "line 2: trimmed of spaces and tabs");
        CHECK(lines[2].line == 4 && lines[2].problem == FolderLineProblem::NotAbsolute,
              "line 4 (line 3 blank): relative");
        CHECK(lines[3].line == 5 && lines[3].problem == FolderLineProblem::Duplicate,
              "line 5 (after a lone \\r): a duplicate");
        CHECK(lines[4].line == 6 && lines[4].text == "~/d" && lines[4].problem == FolderLineProblem::NotAbsolute,
              "~ is not expanded: not absolute");
        CHECK(lines[5].line == 7 && lines[5].problem == FolderLineProblem::Root, "/ is the root");
        CHECK(lines[6].line == 8 && lines[6].problem == FolderLineProblem::Root, "/./ is the root too");
        CHECK(lines[7].line == 9 && lines[7].problem == FolderLineProblem::None, "the last line, no newline");
    }
    CHECK(parseFolderLines("", kPosix).empty() && parseFolderLines("\n \r\n\t", kPosix).empty(), "blank text: no lines");
    CHECK(parseFolderLines("/x\n", kPosix).size() == 1, "a trailing newline adds no line");
    CHECK(std::string(folderLineProblemText(FolderLineProblem::None)).empty() &&
              !std::string(folderLineProblemText(FolderLineProblem::NotAbsolute)).empty() &&
              !std::string(folderLineProblemText(FolderLineProblem::Root)).empty() &&
              !std::string(folderLineProblemText(FolderLineProblem::Duplicate)).empty(),
          "problem texts");
}

static void testWatchFolders() {
    g_context = "watch-folders";
    WatchFolderList l = parseWatchFolders("/fixture/a\n  /fixture/b  \r\n\n\trelative/c\r/fixture/a\n~/d\n/fixture/e", kPosix);
    CHECK(l.folders.size() == 3 && l.folders[0] == "/fixture/a" && l.folders[1] == "/fixture/b" &&
              l.folders[2] == "/fixture/e",
          "absolute lines, in order, a duplicate once");
    CHECK(l.ignored.size() == 2 && l.ignored[0] == "relative/c" && l.ignored[1] == "~/d", "relative lines ignored");
    WatchFolderList root = parseWatchFolders("/\n/fixture/x", kPosix);
    CHECK(root.folders.size() == 2 && root.folders[0] == "/" && root.ignored.empty(),
          "/ stays in the list (watchCandidates leaves it out), as before the refactor");
}

static void testLexicalFolderLines() {
    g_context = "folder-lines-lexical";
    // B5 review: the page flags what the watch set will skip or merge
    // (watchCandidates cleans every line with lexicalAbsolutePath).
    const std::vector<FolderLine> lines =
        parseFolderLines("/fixture/..\n/fixture/a/../..\n/fixture/a\n/fixture/a/\n/fixture/./a\n/fixture/b/../a2", kPosix);
    CHECK_EQ(lines.size(), 6, "six lines");
    if (lines.size() == 6) {
        CHECK(lines[0].problem == FolderLineProblem::Root && lines[1].problem == FolderLineProblem::Root,
              "\"..\" back to / is the root");
        CHECK(lines[2].problem == FolderLineProblem::None, "the first spelling");
        CHECK(lines[3].problem == FolderLineProblem::Duplicate && lines[4].problem == FolderLineProblem::Duplicate,
              "a trailing slash or \".\" names the same folder");
        CHECK(lines[5].problem == FolderLineProblem::None, "another folder");
    }
    WatchFolderList l = parseWatchFolders("/fixture/a\n/fixture/a/\n/fixture/..", kPosix);
    CHECK(l.folders.size() == 2 && l.folders[0] == "/fixture/a" && l.folders[1] == "/fixture/..",
          "a lexical duplicate is dropped; a root line is kept (watchCandidates skips it)");
}

// B11: share_links. Root lines are dropped (a link at "/" would take every
// path), and each link is stored lexically clean, the spelling of
// file://<link>/<rel> items (no trailing slash).
static void testShareLinks() {
    g_context = "share-links";
    ShareLinkList l = parseShareLinks(
        "/Users/x/Music/NAS/music/\n  /Users/x/./link2 \r\n\nrelative/c\r/Users/x/Music/NAS/music\n~/d\n/\n/x/..\n"
        "/Users//x/link3", kPosix);
    CHECK(l.links.size() == 3 && l.links[0] == "/Users/x/Music/NAS/music" && l.links[1] == "/Users/x/link2" &&
              l.links[2] == "/Users/x/link3",
          "absolute lines, trimmed and lexically cleaned (trailing slash, ., //), in order");
    CHECK(l.ignored.size() == 2 && l.ignored[0] == "relative/c" && l.ignored[1] == "~/d",
          "relative lines and ~ are reported as ignored");
    CHECK(std::find(l.links.begin(), l.links.end(), "/") == l.links.end() && l.links.size() == 3,
          "root lines (/ and /x/..) are dropped, not ignored");
    ShareLinkList none = parseShareLinks("", kPosix);
    CHECK(none.links.empty() && none.ignored.empty(), "the default (empty): no links");
    CHECK(parseShareLinks(" \n\t\n", kPosix).links.empty(), "blank lines only");
    const std::string nfd = "/Users/x/Mu\xCC\x81sica/NAS";
    ShareLinkList bytes = parseShareLinks(nfd + "\n/Users/x/M\xC3\xBAsica/NAS", kPosix);
    CHECK(bytes.links.size() == 2 && bytes.links[0] == nfd, "bytes kept (no NFC): NFD and NFC lines are two lines");
}

// B9: confirm_gc (and confirm_reject, B6) as stored ints.
static void testConfirmSettings() {
    g_context = "confirm";
    CHECK(kConfirmSettingDefault == 1 && confirmSetting(kConfirmSettingDefault), "the default (missing key) is on");
    CHECK(!confirmSetting(0), "0 is off");
    CHECK(confirmSetting(1), "1 is on");
    CHECK(confirmSetting(2) && confirmSetting(-1), "any other value is on, like confirm_reject");
}

// B12: auto_scan as a stored int.
static void testAutoScanSetting() {
    g_context = "auto-scan";
    CHECK(kAutoScanSettingDefault == 1 && autoScanSetting(kAutoScanSettingDefault), "the default (missing key) is on");
    CHECK(!autoScanSetting(0), "0 is off");
    CHECK(autoScanSetting(1), "1 is on");
    CHECK(autoScanSetting(2) && autoScanSetting(-1), "any other value is on, like the confirmations");
}

static void testCliPath() {
    g_context = "cli-path";
    CHECK(isScriptCliPath("/x/cli.ts") && isScriptCliPath(".ts") && !isScriptCliPath("/x/cli.tsx") &&
              !isScriptCliPath("/x/ts") && !isScriptCliPath(""),
          ".ts suffix only");
    CHECK(std::string(pathCheckText(PathCheck::NotExecutable)) == "not executable" &&
              std::string(pathCheckText(PathCheck::Ok)) == "ok",
          "texts");
}

static void testBun() {
    g_context = "bun";
    std::vector<std::string> dirs = defaultBunSearchDirs({"PATH=/x", "HOME=/Users/fixture/"}, kPosix);
    CHECK(dirs.size() == 3 && dirs[0] == "/Users/fixture/.bun/bin" && dirs[1] == "/opt/homebrew/bin" &&
              dirs[2] == "/usr/local/bin",
          "~/.bun/bin from HOME (trailing slash dropped), then Homebrew, then /usr/local");
    CHECK(defaultBunSearchDirs({"HOME=relative"}, kPosix).size() == 2 && defaultBunSearchDirs({}, kPosix).size() == 2,
          "no usable HOME: two directories");

    const std::vector<std::string> candidates =
        bunCandidates({"/a/bin/", "relative", "", "/", "/a/bin", std::string("/n\0ul", 5), "/b//"}, kPosix);
    CHECK(candidates.size() == 3 && candidates[0] == "/a/bin/bun" && candidates[1] == "/bun" &&
              candidates[2] == "/b/bun",
          "absolute directories only, trailing slashes dropped, each once");

    CHECK(environmentValue({"PATHX=/no", "PATH=/a:/b", "PATH=/second"}, "PATH", kPosix) == std::optional<std::string>("/a:/b"),
          "the first exact NAME= entry");
    CHECK(!environmentValue({"PATH"}, "PATH", kPosix) && !environmentValue({}, "HOME", kPosix), "absent");
    CHECK(environmentValue({"EMPTY="}, "EMPTY", kPosix) == std::optional<std::string>(""), "an empty value is present");
}

TEST(suite) {
    testTrimmed();
    testFolderLines();
    testWatchFolders();
    testCliPath();
    testBun();
    testLexicalFolderLines();
    testConfirmSettings();
    testAutoScanSetting();
    testShareLinks();
}

TEST(windows) {
    using namespace jl::intake;
    g_context = "windows";
    CHECK_EQ(lexicalAbsolutePath("d:/a/./b//..\\c\\", kWindows), "d:\\a\\c", "both separators");
    CHECK_EQ(lexicalAbsolutePath("//nas/music/", kWindows), "\\\\nas\\music", "a whole share");
    CHECK_EQ(lexicalAbsolutePath("D:\\a\\..", kWindows), "D:\\", "a whole drive");
    for (const std::string path : {"", "/a", "D:a", "\\a", "a\\b"}) {
        CHECK_EQ(lexicalAbsolutePath(path, kWindows), "", "no drive or share");
        CHECK(!isRootFolder(path, kWindows), "never the root folder");
    }
    CHECK(isRootFolder("/", kPosix) && !isRootFolder("/", kWindows) && !isRootFolder("/a", kPosix), "only / is, on Unix");

    const std::vector<FolderLine> lines = parseFolderLines("D:\\Music\r\nD:/Music/\r\n/music\r\nE:\\", kWindows);
    CHECK(lines.size() == 4 && lines[0].problem == FolderLineProblem::None &&
              lines[1].problem == FolderLineProblem::Duplicate && lines[2].problem == FolderLineProblem::NotAbsolute &&
              lines[3].problem == FolderLineProblem::None,
          "a folder, the same again, no drive, a whole drive");
    CHECK(parseWatchFolders("D:\\Music\n/music", kWindows).folders == std::vector<std::string>{"D:\\Music"}, "watched");
    CHECK(parseShareLinks("D:/Links/NAS/", kWindows).links == std::vector<std::string>{"D:\\Links\\NAS"}, "linked");

    CHECK(defaultBunSearchDirs({"USERPROFILE=C:\\Users\\Test", "HOME=C:\\x"}, kWindows) ==
              std::vector<std::string>{"C:\\Users\\Test\\.bun\\bin"},
          "where bun's installer puts it");
    CHECK(defaultBunSearchDirs({}, kWindows).empty(), "no profile: nowhere");
    CHECK(bunCandidates({"C:\\bun\\", "C:/bun", "/bun", "", "D:\\"}, kWindows) ==
              (std::vector<std::string>{"C:\\bun\\bun.exe", "D:\\bun.exe"}),
          "bun.exe, each once");
    CHECK(environmentValue({"Path=a;b"}, "PATH", kWindows) == std::optional<std::string>("a;b") &&
              !environmentValue({"Path=a;b"}, "PATH", kPosix),
          "names of variables in any case");
}
