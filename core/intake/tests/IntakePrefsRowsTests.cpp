//
//  IntakePrefsRowsTests.cpp
//  foo_jl_intake
//
//  The preferences page as data: the cards with their rows, keys and first
//  values, and what differs on Windows; the hints for each answer of the
//  disk; the lists' notes and marks, in bytes of the text and with every kind
//  of line end; card 1's requirements and card 2's setup section; the status
//  values, with an error beside a neutral state; the income rows; the open
//  panels; and what is asked of the disk, in both spellings of a path.
//
//  The Mac's page as a whole is in fixtures/prefs-page.txt.
//

#include "intake/IntakePrefsRows.h"
#include "intake/IntakePrefsLayout.h"
#include "intake/IntakeSettings.h"
#include "intake/IntakeTint.h"
#include "intake/tests/Suite.h"

#include <map>
#include <set>

using namespace jl::intake;
using Kind = PrefsItem::Kind;
using Texts = std::vector<std::string>;

namespace {

PrefsWords words(std::string all, PrefsTone tone = PrefsTone::Secondary) {
    return PrefsWords(std::move(all), tone);
}

void testPage() {
    g_context = "page";
    for (const auto style : {kPosix, kWindows}) {
        const PrefsPage page = prefsPage(1, style);
        CHECK_EQ(page.cards.size(), static_cast<std::size_t>(prefs_layout::kCardCount), "the cards");
        Texts titles, keys;
        std::vector<std::vector<Kind>> kinds;
        for (const PrefsCard &card : page.cards) {
            titles.push_back(card.title);
            kinds.emplace_back();
            for (const PrefsItem &i : card.items) {
                kinds.back().push_back(i.kind);
                if (!i.row.key.empty()) keys.push_back(i.row.key);
            }
        }
        CHECK(titles == Texts({"Command-line tool", "Rules", "Status", "Watched folders", "Share links", "Row colours",
                               "Behaviour", "Income folders"}),
              "their titles");
        CHECK(kinds[prefs_layout::kToolCard] ==
                  std::vector<Kind>({Kind::Toggle, Kind::Requirements, Kind::Disclosure, Kind::Path, Kind::Path}),
              "card 1");
        CHECK(kinds[prefs_layout::kRulesCard] == std::vector<Kind>({Kind::Path, Kind::RulesSetup}), "card 2");
        CHECK(kinds[prefs_layout::kStatusCard] ==
                  std::vector<Kind>({Kind::Value, Kind::Value, Kind::Value, Kind::Value, Kind::Buttons, Kind::Note}),
              "card 3");
        CHECK(kinds[prefs_layout::kColoursCard] == std::vector<Kind>({Kind::Tint, Kind::Tint, Kind::Tint, Kind::Tint,
                                                                      Kind::Tint, Kind::Tint, Kind::Buttons,
                                                                      Kind::Note}),
              "card 6");
        CHECK(kinds[prefs_layout::kIncomeCard] == std::vector<Kind>({Kind::Toggle, Kind::Table, Kind::Note}), "card 8");
        CHECK(keys == Texts({"foo_jl_intake.use_bundled_cli", "foo_jl_intake.cli_path", "foo_jl_intake.bun_path",
                             "foo_jl_intake.rules_dir", "foo_jl_intake.watch_folders", "foo_jl_intake.share_links",
                             "foo_jl_intake.confirm_gc", "foo_jl_intake.confirm_reject", "foo_jl_intake.log_level",
                             "foo_jl_intake.auto_scan"}),
              "the keys");
        CHECK(page.find(PrefsPart::CliPath)->inside && page.find(PrefsPart::BunPath)->inside &&
                  !page.find(PrefsPart::RulesFolder)->inside,
              "the user's own CLI is behind the disclosure");
        CHECK(page.find(PrefsPart::None) != nullptr && prefsPage(1, style).cards[0].items[0].part == PrefsPart::UseBundled,
              "the first control");
        CHECK(PrefsPage().find(PrefsPart::Tint) == nullptr, "no such part");
    }
}

void testFirstValues() {
    g_context = "first values";
    const auto store = jl::makeMemorySettings();
    const PrefsPage page = prefsPage(2, kPosix);
    const auto value = [&](PrefsPart part) { return jl::storedSetting(page.find(part)->row, *store); };
    CHECK_FLOAT_EQ(value(PrefsPart::UseBundled), 0, "the bundled CLI is off");
    CHECK_FLOAT_EQ(value(PrefsPart::ConfirmGc), 1, "Delete asks");
    CHECK_FLOAT_EQ(value(PrefsPart::ConfirmReject), 1, "Reject asks");
    CHECK_FLOAT_EQ(value(PrefsPart::AutoScan), 1, "scans by itself");
    CHECK_FLOAT_EQ(value(PrefsPart::LogLevel), 2, "the build's log level");
    for (const auto &[stored, shown] : std::map<int, int>{{-3, 0}, {0, 0}, {1, 1}, {2, 2}, {7, 2}}) {
        store->setInt("foo_jl_intake.log_level", stored);
        CHECK_FLOAT_EQ(value(PrefsPart::LogLevel), shown, "a level past an end shows as that end");
    }
}

// Every text is the same on both systems but where it names one.
void testOnWindows() {
    g_context = "on Windows";
    const auto all = [](const PrefsPage &page) {
        Texts out = {page.title, page.intro};
        for (const PrefsCard &card : page.cards) {
            for (const PrefsItem &i : card.items) {
                out.insert(out.end(), {i.row.label, i.row.help, i.row.prompt, i.row.spokenName});
                for (const PrefsButton &b : i.buttons) out.insert(out.end(), {b.title, b.label});
            }
        }
        return out;
    };
    const Texts mac = all(prefsPage(1, kPosix)), windows = all(prefsPage(1, kWindows));
    CHECK_EQ(mac.size(), windows.size(), "as many texts");
    int different = 0;
    for (std::size_t i = 0; i < std::min(mac.size(), windows.size()); i++) {
        CHECK(windows[i].find("this Mac") == std::string::npos && windows[i].find("Finder") == std::string::npos,
              "no word of the Mac");
        if (mac[i] == windows[i]) continue;
        different++;
        CHECK(mac[i].find("Folders on this Mac are also") != std::string::npos &&
                  windows[i].find("Folders on this computer are also") != std::string::npos,
              "the automatic scan's hint");
    }
    CHECK_EQ(different, 1, "one differs");
}

void testPathNotes() {
    g_context = "path notes";
    PathChecks none;
    none.bundled = true;
    const auto notes = [](PathChecks c, bool used = false, const char *version = "0.6.0") {
        return pathNotes(c, version, "", used, kPosix);
    };
    const auto with = [&](auto change) {
        PathChecks c = none;
        change(c);
        return c;
    };
    // The bundled CLI
    CHECK(notes(none).bundled == words("Bundled CLI 0.6.0. Not turned on: nothing runs and no row is tinted."), "off");
    CHECK(notes(none, true).bundled == words("Bundled CLI 0.6.0."), "on");
    CHECK(notes(none, true, "").bundled == words("Bundled CLI."), "without a version");
    CHECK(notes(none, true, "1\xff").bundled == words("Bundled CLI ."), "a version that is not UTF-8");
    const PathChecks own = with([](PathChecks &c) { c.cli = PathCheck::Missing; });
    CHECK(notes(own, true).bundled == words("Bundled CLI 0.6.0. Not used: a CLI path is set below."), "not used");
    const auto beside = [&](const PathChecks &c, const char *version, const char *bundled = "0.6.0") {
        return pathNotes(c, bundled, version, false, kPosix).bundled;
    };
    CHECK(beside(own, "0.3.0") == words("Bundled CLI 0.6.0. Not used: a CLI path is set below, and that CLI is older (0.3.0).",
                                        PrefsTone::Warning),
          "beside an older one");
    for (const char *version : {"0.6.0", "0.10.0", "", "0.3"}) CHECK(beside(own, version) == notes(own).bundled, version);
    CHECK(beside(own, "0.3.0", "") == notes(own, false, "").bundled, "the bundled one's version unknown");
    CHECK(beside(none, "0.3.0") == notes(none).bundled, "the path was just cleared");
    const std::string missing = "Missing from this copy of Intake: reinstall it.";
    CHECK(notes(PathChecks(), true).bundled == words(missing, PrefsTone::Error), "missing and needed");
    CHECK(notes(PathChecks()).bundled == words(missing, PrefsTone::Warning), "missing, not needed");
    CHECK(notes(with([](PathChecks &c) { c.bundled = false; c.cli = PathCheck::Ok; }), true).bundled ==
              words(missing, PrefsTone::Warning),
          "missing beside a CLI path");

    // The CLI path
    CHECK(notes(none).cli == words("Leave empty to use the CLI that comes with Intake."), "empty");
    CHECK(notes(own).cli == words("Cannot run: not found.", PrefsTone::Error), "one that can't run");
    PathChecks script = with([](PathChecks &c) { c.cli = PathCheck::Ok; });
    CHECK(notes(script).cli == words("An executable file."), "a program");
    script.script = true;
    CHECK(notes(script).cli == words("A .ts script runs through bun, and bun was not found.", PrefsTone::Warning),
          "a script, no bun");
    script.autoBun = "/b/bun";
    CHECK(notes(script).cli == words("A .ts script: runs through bun."), "a script, a bun found");
    script.bun = PathCheck::NotFile;
    CHECK(notes(script).cli.runs[0].tone == PrefsTone::Warning, "a bun path that isn't one hides the found one");
    CHECK(notes(script).bun == words("Cannot run: not a file; the .ts CLI needs it.", PrefsTone::Error), "and says so");
    script.bun = PathCheck::Ok;
    CHECK(notes(script).cli == words("A .ts script: runs through bun."), "a bun path");

    // bun
    CHECK(notes(script).bun == words("An executable file."), "bun");
    CHECK_EQ(notes(script).bunPrompt, std::string("Automatic: /b/bun"), "the one found");
    CHECK_EQ(notes(none).bunPrompt, std::string("Automatic: not found"), "none");
    CHECK(notes(with([](PathChecks &c) { c.bun = PathCheck::NotAbsolute; })).bun ==
              words("Cannot run: not an absolute path; ignored, this CLI does not need bun.", PrefsTone::Warning),
          "not needed");
    CHECK_EQ(notes(none).bun.all(), std::string("Empty: looks in ~/.bun/bin, /opt/homebrew/bin and /usr/local/bin."),
             "where it looks");
    CHECK(notes(none).bun.wholePaths && !notes(script).bun.wholePaths, "with its paths unbroken");
    CHECK_EQ(pathNotes(none, "", "", false, kWindows).bun.all(), std::string("Empty: looks in %USERPROFILE%\\.bun\\bin."),
             "on Windows");

    // The rules folder
    CHECK(notes(none).rules == words("Empty: the CLI uses its own rules setting."), "no folder");
    CHECK(notes(with([](PathChecks &c) { c.rules = PathCheck::Ok; })).rules ==
              words("The CLI reads its rules from this folder."),
          "a folder");
    CHECK(notes(with([](PathChecks &c) { c.rules = PathCheck::NotDirectory; })).rules ==
              words("Not usable: not a folder.", PrefsTone::Error),
          "a file");
}

// The marked parts of `typed`, with their tone.
Texts marked(const std::string &typed, const PrefsListNote &n) {
    Texts out;
    for (const PrefsMark &m : n.marks) {
        out.push_back((m.tone == PrefsTone::Error ? "red " : "orange ") + typed.substr(m.range.at, m.range.length));
    }
    return out;
}

void testWatchedFolders() {
    g_context = "watched folders";
    const std::string fine = "One absolute path per line, added to the income folders and the folders of known "
                             "releases, which are always watched.";
    CHECK(watchedFoldersNote("", kPosix).note == words(fine), "nothing");
    CHECK(watchedFoldersNote("/a\n\n/b\n", kPosix).note == words(fine), "all fine");
    CHECK(watchedFoldersNote("/a", kPosix).marks.empty(), "no mark");

    const std::string typed = "/a\r\n~/b\r/\n\n  /a/  \n/\xC4\x8D\ny";
    const PrefsListNote n = watchedFoldersNote(typed, kPosix);
    CHECK(marked(typed, n) == Texts({"red ~/b", "orange /", "orange   /a/  ", "red y"}), "whole lines, by bytes");
    CHECK(n.note.runs == std::vector<PrefsRun>({{"Line 2 (~/b): not an absolute path (ignored)", PrefsTone::Error},
                                                {"\nLine 3 (/): the root folder is never watched", PrefsTone::Warning},
                                                {"\nLine 5 (/a/): listed twice", PrefsTone::Warning},
                                                {"\nLine 7 (y): not an absolute path (ignored)", PrefsTone::Error}}),
          "a line each");

    std::string many;
    for (int i = 0; i < 6; i++) many += "x\n";
    CHECK_EQ(watchedFoldersNote(many, kPosix).note.runs.size(), std::size_t{6}, "six are listed");
    many += "x\nx";
    const PrefsListNote more = watchedFoldersNote(many, kPosix);
    CHECK_EQ(more.note.runs.size(), std::size_t{7}, "no more than that");
    CHECK(more.note.runs.back() == PrefsRun({"\n… and 2 more", PrefsTone::Secondary}), "but counted");
    CHECK_EQ(more.marks.size(), std::size_t{8}, "and all marked");

    const std::string windows = "D:\\Music\n/a\nD:\\Music\\\nC:\\";
    CHECK(marked(windows, watchedFoldersNote(windows, kWindows)) ==
              Texts({"red /a", "orange D:\\Music\\"}),
          "in Windows' spelling, where a drive may be watched");
}

void testShareLinks() {
    g_context = "share links";
    PrefsDisk disk;
    int tables = 0;
    disk.mounts = [&] {
        tables++;
        return std::vector<MountEntry>{{"/", "/dev/disk1", "apfs", true},
                                       {"/Volumes/tunes", "//x@nas/tunes", "smbfs", false}};
    };
    disk.readLink = [](const std::string &path, std::string &target) {
        if (path == "/l") return target = "/Volumes/tunes/m", LinkCheck::Link;
        if (path == "/bad") return target = "/\xff", LinkCheck::Link;
        return path == "/f" ? LinkCheck::NotLink : LinkCheck::Missing;
    };
    CHECK(shareLinkFlags(" \n", disk, kPosix).empty() && tables == 0, "nothing to look at");

    const std::string typed = "/l\n/f\n/gone\n/l/\n/\nl\n/bad";
    const std::vector<ShareLinkFlag> flags = shareLinkFlags(typed, disk, kPosix);
    CHECK_EQ(tables, 1, "one look at the volumes");
    CHECK_EQ(flags.size(), std::size_t{7}, "a flag for each");
    const PrefsListNote n = shareLinksNote(typed, flags);
    CHECK(marked(typed, n) == Texts({"orange /f", "orange /gone", "orange /l/", "red /", "red l"}),
          "what isn't used is marked");
    CHECK(n.note.runs[0].words.starts_with("Symlinks to the music share, one per line."), "the hint stays");
    CHECK(n.note.runs[1] == PrefsRun({"\nLine 1 (/l): → /Volumes/tunes/m (share tunes)", PrefsTone::Secondary}), "used");
    CHECK(n.note.runs[2] == PrefsRun({"\nLine 2 (/f): not a symlink", PrefsTone::Warning}), "a file");
    CHECK(n.note.runs[3] == PrefsRun({"\nLine 3 (/gone): missing", PrefsTone::Warning}), "missing");
    CHECK(n.note.runs[4] == PrefsRun({"\nLine 4 (/l/): listed twice", PrefsTone::Warning}), "twice");
    CHECK(n.note.runs[5] == PrefsRun({"\nLine 5 (/): the root folder (ignored)", PrefsTone::Error}), "the root");
    CHECK(n.note.runs[6] == PrefsRun({"\nLine 6 (l): not an absolute path (ignored)", PrefsTone::Error}), "no path");
    CHECK(n.note.runs[7] == PrefsRun({"\n… and 1 more", PrefsTone::Secondary}), "the seventh is counted");
    CHECK(shareLinksNote("/bad", {{1, "/bad", flags[6].flag, PrefsTone::Secondary}}).note.runs[1].words ==
              "\nLine 1 (/bad): ",
          "a target that is not UTF-8 doesn't show");
    CHECK_EQ(shareLinksNote("", {}).note.runs.size(), std::size_t{1}, "no links: the hint alone");
    CHECK(shareLinksNote("/a", {{3, "/a", "x", PrefsTone::Warning}}).marks.empty(), "a line that has gone");

    g_context = "share links, Windows";
    tables = 0;
    disk.mounts = [&] {
        tables++;
        return std::vector<MountEntry>{{"C:\\", "C:", "ntfs", true}, {"Z:\\", "\\\\nas\\tunes", "smbfs", false}};
    };
    disk.readLink = [](const std::string &path, std::string &target) {
        if (path == "C:\\l") return target = "Z:\\m", LinkCheck::Link;
        return path == "C:\\f" ? LinkCheck::NotLink : LinkCheck::Missing;
    };
    const std::string windows = "C:\\l\n/l\nC:\\n\\..\\f\nC:\\l\\\nZ:\\l";
    const PrefsListNote w = shareLinksNote(windows, shareLinkFlags(windows, disk, kWindows));
    CHECK_EQ(tables, 1, "one look at the drives");
    CHECK(marked(windows, w) == Texts({"red /l", "orange C:\\n\\..\\f", "orange C:\\l\\", "orange Z:\\l"}), "each marked");
    CHECK(w.note.runs[1] == PrefsRun({"\nLine 1 (C:\\l): → Z:\\m (share tunes)", PrefsTone::Secondary}), "read as on the Mac");
    CHECK(w.note.runs[3] == PrefsRun({"\nLine 3 (C:\\n\\..\\f): not a symlink", PrefsTone::Warning}), "a file");
    CHECK(w.note.runs[4] == PrefsRun({"\nLine 4 (C:\\l\\): listed twice", PrefsTone::Warning}), "the lines' own faults stay");
    CHECK(w.note.runs[5].tone == PrefsTone::Warning, "a link on a share isn't used");
}

void testRequirements() {
    g_context = "requirements";
    CHECK(requirementsNotRun("why") == RequirementsState({"why", PrefsTone::Secondary, "", false, true}), "not run");
    CHECK(requirementsRunning() == RequirementsState({"Checking…", PrefsTone::Secondary, "", true, false}), "running");
    CHECK(requirementsFailed("no answer") ==
              RequirementsState({"Could not be checked: no answer.", PrefsTone::Error, "", true, true}),
          "failed");
    std::vector<DoctorFinding> found = {{"python", DoctorState::Found, "Python", "3.13"}};
    CHECK(requirementsFound(found) == RequirementsState({"All found.", PrefsTone::Secondary, "", true, true}), "all");
    found.push_back({"beets", DoctorState::Missing, "beets", "beets not found."});
    found.push_back({"x", DoctorState::Problem, "x", "\xff"});
    found.push_back({"unar", DoctorState::Problem, "unar", "Too old."});
    CHECK(requirementsFound(found) == RequirementsState({"3 missing: beets, x, unar.", PrefsTone::Warning,
                                                         "beets not found.\n\nToo old.", true, true}),
          "a line for each that is missing");
}

void testRulesSection() {
    g_context = "rules section";
    CHECK(!rulesSection({}, kPosix).shown, "hidden");
    RulesCardState state;
    state.kind = RulesCardKind::NoIncome;
    state.text = "No income folders.";
    state.hint = "Add one.";
    state.button = RulesCardButton::ShowInFinder;
    state.revealPath = "/r/income.yaml";
    RulesSection s = rulesSection(state, kPosix);
    CHECK(s.shown && s.words == state.text && s.hint == state.hint, "the state's texts");
    CHECK(s.button == "Show in Finder" && s.buttonLabel == "Intake Show rules in Finder", "its button");
    CHECK_EQ(s.buttonTip, state.revealPath, "with the path");
    s = rulesSection(state, kWindows);
    CHECK(s.button == "Show in Explorer" && s.buttonLabel == "Intake Show rules in Explorer", "on Windows");
    state.button = RulesCardButton::BuildMaps;
    CHECK(rulesSection(state, kPosix).buttonTip.empty(), "no path for the others");
    state.button = RulesCardButton::None;
    CHECK(rulesSection(state, kPosix).button.empty(), "no button");
}

void testStatus() {
    g_context = "status";
    LoaderStatus status;
    status.state = LoaderState::Ready;
    status.cliVersion = "0.6.0";
    status.cliSource = CliSource::Override;
    status.roots = 3;
    PrefsStatusValues v = prefsStatusValues(status);
    CHECK(v.state == words("Active", PrefsTone::Good), "the state");
    CHECK(v.cliVersion == words("0.6.0 (your CLI)", PrefsTone::Plain), "the CLI");
    CHECK(v.releases == words("3", PrefsTone::Plain), "the releases");
    CHECK(v.lastError == words("none", PrefsTone::Plain), "no error");
    status.state = LoaderState::Stopped;
    v = prefsStatusValues(status);
    CHECK(v.state == words("Stopped", PrefsTone::Plain), "a neutral state has the text's colour");
    status.error = "it stopped";
    CHECK(prefsStatusValues(status).lastError.runs[0].tone == PrefsTone::Secondary, "its error a hint's");
    status.state = LoaderState::Failed;
    CHECK(prefsStatusValues(status).lastError.runs[0].tone == PrefsTone::Error, "a failure's is red");

    IncomeDisplay income;
    income.rows = {{"in", "/in", true}, {"\xff", "/gone", false}};
    income.fromCli = true;
    std::vector<PrefsIncomeRow> rows = prefsIncomeRows(income);
    CHECK_EQ(rows.size(), std::size_t{2}, "a row for each folder");
    CHECK(rows[0].name == "in" && rows[0].path == "/in" && rows[0].state == "Found", "one that is there");
    CHECK(rows[0].pathTone == PrefsTone::Plain && rows[0].stateTone == PrefsTone::Secondary, "its colours");
    CHECK(rows[1].name.empty() && rows[1].state == "Missing", "one that is not");
    CHECK(rows[1].pathTone == PrefsTone::Secondary && rows[1].stateTone == PrefsTone::Warning, "its colours");
    income.fromCli = false;
    CHECK_EQ(prefsIncomeRows(income)[0].state, std::string("Has releases"), "folders of releases");
}

void testChoosers() {
    g_context = "choosers";
    const auto start = [](PrefsPart part, const char *typed, bool windows = false) {
        return prefsChooser(part, typed, windows ? "C:\\Users\\x" : "/Users/x", windows ? kWindows : kPosix).start;
    };
    CHECK_EQ(start(PrefsPart::CliPath, " "), std::string("/Users/x"), "the CLI: home");
    CHECK_EQ(start(PrefsPart::CliPath, " /opt/x/intake\n"), std::string("/opt/x"), "or beside the one before");
    CHECK_EQ(start(PrefsPart::CliPath, "/intake"), std::string("/"), "in the root");
    CHECK_EQ(start(PrefsPart::CliPath, "intake"), std::string(), "a name alone says nothing");
    CHECK_EQ(start(PrefsPart::BunPath, ""), std::string("/Users/x/.bun/bin"), "bun's own folder");
    CHECK_EQ(start(PrefsPart::BunPath, "/opt/bun"), std::string("/opt"), "or its path");
    CHECK_EQ(start(PrefsPart::RulesFolder, ""), std::string("/Users/x"), "the rules: home");
    CHECK_EQ(start(PrefsPart::RulesFolder, " /rules "), std::string("/rules"), "or the folder itself");
    CHECK_EQ(start(PrefsPart::BunPath, "", true), std::string("C:\\Users\\x\\.bun\\bin"), "bun on Windows");
    CHECK_EQ(start(PrefsPart::CliPath, "D:\\t\\intake.exe", true), std::string("D:\\t"), "a path on Windows");
    CHECK(prefsChooser(PrefsPart::RulesFolder, "", "/", kPosix).folder &&
              !prefsChooser(PrefsPart::CliPath, "", "/", kPosix).folder,
          "a folder, or a file");
}

void testDisk() {
    g_context = "disk";
    Texts asked;
    std::set<std::string> there;
    PrefsDisk disk;
    disk.files.isExecutable = [&](const std::string &p) { return there.count(p) > 0; };
    disk.files.isReadable = disk.files.isExecutable;
    disk.checkReadable = [&](const std::string &p) { return asked.push_back("read " + p), PathCheck::NotFile; };
    disk.checkExecutable = [&](const std::string &p) { return asked.push_back("run " + p), PathCheck::NotExecutable; };
    disk.checkFolder = [&](const std::string &p) { return asked.push_back("rules " + p), PathCheck::NotDirectory; };
    disk.exists = [&](const std::string &p) { return asked.push_back(p), there.count(p) > 0; };

    PathChecks c = pathChecks({}, "/b", {"HOME=/h"}, disk, kPosix);
    CHECK(asked.empty(), "empty fields ask nothing");
    CHECK(c.cli == PathCheck::Empty && c.bun == PathCheck::Empty && c.rules == PathCheck::Empty, "and are empty");
    CHECK(!c.bundled && !c.script && c.autoBun.empty(), "nothing found");
    there = {"/b", "/h/.bun/bin/bun"};
    c = pathChecks({"/x.ts", "/y", "/z"}, "/b", {"HOME=/h"}, disk, kPosix);
    CHECK(asked == Texts({"read /x.ts", "run /y", "rules /z"}), "each as what it is: a script is only read");
    CHECK(c.cli == PathCheck::NotFile && c.bun == PathCheck::NotExecutable && c.rules == PathCheck::NotDirectory,
          "the answers");
    CHECK(c.bundled && c.script && c.autoBun == "/h/.bun/bin/bun", "what was found");
    asked.clear();
    for (const char *program : {"/x", "/x.tsx", "C:\\x.exe"}) {
        c = pathChecks({program, "", ""}, "", {}, disk, program[0] == 'C' ? kWindows : kPosix);
        CHECK(!c.script && c.cli == PathCheck::NotExecutable, "any other CLI must be one that runs");
    }
    CHECK(asked == Texts({"run /x", "run /x.tsx", "run C:\\x.exe"}), "and is asked for as such");
    there = {"C:\\U\\.bun\\bin\\bun.exe"};
    CHECK_EQ(pathChecks({}, "", {"USERPROFILE=C:\\U"}, disk, kWindows).autoBun, *there.begin(), "bun on Windows");

    asked.clear();
    there = {"/r/income.yaml", "/r/label-map.yaml"};
    SetupProbes p = setupProbes("", false, "/b", disk, kPosix);
    CHECK(asked.empty() && !p.maps.known && p.rulesFound == FileProbe::Unknown && !p.bundledPresent, "no folder");
    p = setupProbes("/r", false, "/b", disk, kPosix);
    CHECK(p.rulesDir == "/r" && p.rulesFound == FileProbe::Present, "rules, and no CLI");
    CHECK(p.maps.known && !p.maps.genre && p.maps.label, "the maps");
    asked.clear();
    p = setupProbes("/r", true, "/b", disk, kPosix);
    CHECK(asked == Texts({"/r/genre-map.yaml", "/r/label-map.yaml"}), "with a CLI only the maps");
    CHECK(p.rulesFound == FileProbe::Unknown, "and the rules are its own business");
    asked.clear();
    p = setupProbes("D:\\r", false, "", disk, kWindows);
    CHECK(asked == Texts({"D:\\r\\income.yaml", "D:\\r\\genre-map.yaml", "D:\\r\\label-map.yaml"}), "on Windows");
    CHECK(p.rulesFound == FileProbe::Missing, "no rules there");
}

TEST(suite) {
    testPage();
    testFirstValues();
    testOnWindows();
    testPathNotes();
    testWatchedFolders();
    testShareLinks();
    testRequirements();
    testRulesSection();
    testStatus();
    testChoosers();
    testDisk();
}

}  // namespace
