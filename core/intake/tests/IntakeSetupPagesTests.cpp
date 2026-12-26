//
//  IntakeSetupPagesTests.cpp
//  foo_jl_intake
//
//  The setup sheet's pages without a window: every page of SetupSheetCases.h,
//  put together from its items and its state as a window would, against the
//  lines recorded from the Mac's window; then what depends on the system's
//  paths, the footer, the names and the chooser.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "intake/IntakeSetupPages.h"
#include "common/Text.h"
#include "intake/tests/RecordedCases.h"
#include "intake/tests/SetupSheetCases.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;
using jl::Role;
using setup_cases::inQuotes;
using Texts = std::vector<std::string>;

namespace {

std::string number(double n) {
    return std::to_string(static_cast<int>(n));
}

std::string colourName(Role role) {
    switch (role) {
        case Role::Text: return "plain";
        case Role::SecondaryText: return "grey";
        case Role::Red: return "red";
        case Role::Orange: return "orange";
        default: return "?";
    }
}

std::string labelled(const std::string &name) {
    return inQuotes(setupControlLabel(name));
}

// A page as the lines of fixtures/setup-sheet.txt.
struct Page {
    const SetupModel &m;
    SetupInputs inputs;
    std::vector<SetupPartState> states;
    std::vector<std::pair<SetupPart, std::string>> names;
    std::string out;

    void line(const std::string &s) { out += s + "\n"; }

    SetupPartState state(SetupPart part) const {
        for (const SetupPartState &s : states) {
            if (s.part == part) return s;
        }
        return {};
    }

    void named(SetupPart part, const std::string &name) { names.push_back({part, name}); }

    void button(SetupPart part, const std::string &title, const std::string &name) {
        named(part, name);
        const SetupPartState s = state(part);
        if (s.shown) line("button " + inQuotes(title) + " " + labelled(name) + (s.enabled ? " on" : " off"));
    }

    bool paragraph(const SetupItem &i) {
        SetupPartState s = state(i.part);
        if (i.part == SetupPart::None) {
            s.content = i.content;
            s.colour = i.colour;
        }
        if (s.content.empty()) return false;
        std::string words = " " + colourName(s.colour) + " " + inQuotes(s.content);
        if (!s.runs.empty()) {
            words.clear();
            for (const SetupRun &run : s.runs) words += " " + colourName(run.colour) + " " + inQuotes(run.content);
        }
        line("line " + number(i.size) + " wrap" + (i.narrower > 0 ? " less " + number(i.narrower) : "") +
             (i.selectable ? " select" : "") + words);
        return true;
    }

    void table(const SetupItem &i) {
        named(i.part, i.name);
        std::string s = "table " + labelled(i.name);
        for (const SetupColumn &c : setupColumns()) s += " " + inQuotes(c.title) + " " + number(c.width);
        line(s);
        for (std::size_t row = 0; row < inputs.income.size(); row++) {
            const SetupIncome &income = inputs.income[row];
            const auto field = [&](SetupCell cell, const std::string &value) {
                line("field " + labelled(setupCellName(cell, row)) + " " + inQuotes(value) + " hint \"\" on");
            };
            field(SetupCell::Name, income.name);
            field(SetupCell::Folder, income.path);
            line("choice " + labelled(setupCellName(SetupCell::Type, row)) + " " + inQuotes(income.sourceType) + " of " +
                 inQuotes(jl::text::join(setupTypeChoices(income.sourceType), ", ")));
        }
    }

    // False: nothing of it shows.
    bool item(const SetupItem &i) {
        const SetupPartState s = state(i.part);
        switch (i.kind) {
            case SetupItemKind::Paragraph: return paragraph(i);
            case SetupItemKind::Line: line("line " + number(i.size) + " " + colourName(i.colour) + " " + inQuotes(i.content)); break;
            case SetupItemKind::Busy:
                line("busy " + labelled(i.name));
                line("line " + number(i.size) + " " + colourName(i.colour) + " " + inQuotes(i.content));
                break;
            case SetupItemKind::Field:
                named(i.part, i.name);
                line("field " + labelled(i.name) + " " + inQuotes(setupInput(inputs, i.part)) + " hint " + inQuotes(s.hint) +
                     (s.enabled ? " on" : " off"));
                button(i.button, i.buttonTitle, i.buttonName);
                break;
            case SetupItemKind::Checkbox:
                named(i.part, i.name);
                line((inputs.sameAsLibrary ? "ticked " : "unticked ") + inQuotes(i.content) + " " + labelled(i.name) + " on");
                break;
            case SetupItemKind::Button: button(i.part, i.content, i.name); return s.shown;
            case SetupItemKind::Table: table(i); break;
            case SetupItemKind::RowButtons:
                button(SetupPart::AddIncome, "", kSetupAddIncomeName);
                button(SetupPart::RemoveIncome, "", kSetupRemoveIncomeName);
                break;
            case SetupItemKind::Status:
                if (!s.shown) return false;
                if (s.busy) line("busy " + labelled(i.name));
                paragraph(i);
                if (i.button != SetupPart::None) button(i.button, i.buttonTitle, i.buttonName);
                break;
            case SetupItemKind::Box:
                line("box " + labelled(i.name));
                if (i.part == SetupPart::Findings) findings();
                items(i.inside);
                line("end");
                break;
            case SetupItemKind::Rest: line("rest"); break;
        }
        return true;
    }

    void findings() {
        using namespace setup_layout;
        for (const DoctorFinding &f : m.findings) {
            const SetupMark mark = setupMark(f.state);
            line("mark " + inQuotes(doctorStateWord(f.state)) +
                 (mark == SetupMark::Check ? " green" : mark == SetupMark::Warning ? " orange" : " blue"));
            line("line " + number(kFindingTitleSize) + " plain " + inQuotes(f.title));
            line("line " + number(kFindingDetailSize) + " wrap less " + number(kMarkSize + kRowGap) + " select grey " +
                 inQuotes(f.detail));
            line("gap " + number(kFindingGap));
        }
    }

    void items(const std::vector<SetupItem> &all) {
        for (const SetupItem &i : all) {
            if (item(i)) line("gap " + number(i.after));
        }
    }

    std::string nameOf(SetupPart part) const {
        for (const auto &[p, name] : names) {
            if (p == part) return labelled(name);
        }
        return "?";
    }

    explicit Page(const SetupModel &model)
        : m(model), inputs(setupInputs(model)), states(setupPageState(model, inputs, setup_cases::kNow)) {
        line("title " + inQuotes(setupPageTitle(m.page, m.mode)));
        if (const std::string step = setupStepLine(m); !step.empty()) line("step " + inQuotes(step));
        const std::vector<SetupItem> all = setupPageItems(m.page, m.mode, m.style);
        items(all);
        const SetupFooter f = setupFooter(m);
        const auto footer = [&](const std::string &place, const std::string &title, bool enabled) {
            if (!title.empty()) line(place + " " + inQuotes(title) + " " + inQuotes(setupButtonLabel(title)) + (enabled ? " on" : " off"));
        };
        footer("left", f.left, true);
        footer("back", f.back ? kSetupBackTitle : "", true);
        footer("right", f.right, f.rightEnabled);
        if (!f.footnote.empty()) line("footnote " + inQuotes(f.footnote));
        std::string keys = "keys";
        for (const SetupPart part : setupKeyOrder(all)) keys += " " + nameOf(part);
        line(keys);
        const SetupPart first = setupFirstKey(all);
        line("first " + (first == SetupPart::None ? "\"the default button\"" : nameOf(first)));
    }
};

SetupPartState stateOf(const SetupModel &m, const SetupInputs &inputs, SetupPart part) {
    for (const SetupPartState &s : setupPageState(m, inputs, 0)) {
        if (s.part == part) return s;
    }
    CHECK(false, "the part has a state");
    return {};
}

} // anonymous namespace

TEST(recordedPages) {
    g_context = "recorded pages";
    std::string now;
    for (const setup_cases::Case &c : setup_cases::all()) now += "# " + c.name + "\n" + Page(c.model).out;
    // The Mac's test is the one that records.
    if (recorded::recording()) return;
    recorded::compare(std::string(JL_FIXTURES) + "/setup-sheet.txt", now,
                      [](const std::string &what, bool same) { CHECK(same, what.c_str()); });
}

TEST(windowsPaths) {
    g_context = "windows";
    SetupModel m = setup_cases::model(SetupPage::Library);
    m.style = kWindows;
    m.spec.income = {{"incoming", "D:/Incoming/", "web"}};
    m.spec.library = "\\\\nas\\music\\library\\";
    m.spec.hiresLibrary = "/Volumes/tunes/hires";
    m.spec.journalPath = "D:\\Music\\journal.ndjson";
    m.rulesDir = "D:\\Rules";
    SetupInputs in = setupInputs(m);
    CHECK_EQ(stateOf(m, in, SetupPart::LibraryProblems).content, "", "a share is a folder");
    CHECK_EQ(stateOf(m, in, SetupPart::HiresProblems).content, std::string(kSetupPathTextWindows), "a Mac path is none");
    CHECK_EQ(stateOf(m, in, SetupPart::LibraryField).hint, "\\\\server\\music\\music.hq", "an example of this system");
    CHECK_EQ(stateOf(m, in, SetupPart::HiresField).hint, "\\\\server\\music\\music.uhq", "and for hi-res");
    in.sameAsLibrary = true;
    CHECK_EQ(stateOf(m, in, SetupPart::HiresField).hint, "Same as library", "no example while it is off");

    m.page = SetupPage::Rules;
    m.spec.hiresLibrary.clear();
    in = setupInputs(m);
    CHECK_EQ(stateOf(m, in, SetupPart::Summary).content,
             "Income folders:\nincoming (web): D:\\Incoming\nLibrary: \\\\nas\\music\\library\nHi-res library: Same as "
             "library\nJournal: D:\\Music\\journal.ndjson",
             "the paths as the spec will have them");
    m.dryRun.resultKey = dryRunKey(m.spec, m.rulesDir, kWindows);
    m.dryRun.resultOk = true;
    m.dryRun.result.files = {"D:\\Rules\\income.yaml"};
    CHECK_EQ(stateOf(m, in, SetupPart::Status).content, "Intake will write income.yaml in D:\\Rules.", "the answer is current");
    CHECK(setupFooter(m).rightEnabled, "and Create is on");
    m.rulesDir = "\\\\nas\\music\\library\\rules";
    in = setupInputs(m);
    CHECK_EQ(stateOf(m, in, SetupPart::Problems).content, std::string(kSetupRulesInsideText), "inside the library");
}

TEST(windowsWords) {
    g_context = "words";
    using enum SetupPart;
    for (const auto style : {kPosix, kWindows}) {
        const bool windows = style == kWindows;
        SetupModel m = setup_cases::model(SetupPage::Maps);
        m.style = style;
        const SetupItem report = setupPageItems(m.page, m.mode, m.style).back().inside.back();
        CHECK(report.part == ShowReport, "the report's button");
        CHECK_EQ(report.content, windows ? "Show in Explorer" : "Show in Finder", "its title");
        CHECK_EQ(report.name, windows ? "Show name variants in Explorer" : "Show name variants in Finder", "its name");
        CHECK(setupFooter(m).footnote.ends_with(windows ? " rebuilt from a terminal." : " rebuilt from Terminal."),
              "the footnote");
        for (const SetupPage page : {SetupPage::Checking, SetupPage::Requirements, SetupPage::Income, SetupPage::Library,
                                     SetupPage::Journal, SetupPage::Rules, SetupPage::Done}) {
            const auto mac = setupPageItems(page, m.mode, kPosix), here = setupPageItems(page, m.mode, style);
            CHECK(setupKeyOrder(mac) == setupKeyOrder(here) && mac.size() == here.size(), "the same controls");
        }
    }
}

// Only the bad line or path is empty, not all that is shown with it.
TEST(namesThatAreNotUtf8) {
    g_context = "not UTF-8";
    SetupModel m = setup_cases::model(SetupPage::Maps);
    m.build.layoutLines = {"/a: [bad \xff]", "/b: [B]"};
    CHECK_EQ(stateOf(m, setupInputs(m), SetupPart::LayoutLines).content, "\n/b: [B]", "the layout");
    m = setup_cases::model(SetupPage::Rules);
    m.create.phase = CreatePhase::Failed;
    m.create.errorLines = {"bad \xff", "good"};
    CHECK_EQ(stateOf(m, setupInputs(m), SetupPart::Errors).content, "\ngood", "the errors");
    m.spec.income = {{"\xff", "/in", "web"}, {"b", "/\xff", "web"}};
    m.spec.library = "/lib";
    m.spec.journalPath = "/\xff";
    CHECK_EQ(stateOf(m, setupInputs(m), SetupPart::Summary).content,
             "Income folders:\n (web): /in\nb (web): \nLibrary: /lib\nHi-res library: Same as library\nJournal: ",
             "the summary");
}

TEST(problemsWaitForTheUser) {
    g_context = "problems";
    SetupModel m = setup_cases::model(SetupPage::Journal);
    m.spec.journalPath = "journal";
    SetupInputs in = setupInputs(m);
    CHECK_EQ(stateOf(m, in, SetupPart::Problems).content, std::string(kSetupPathText), "a path that isn't one");
    in.journalPath.clear();
    CHECK_EQ(stateOf(m, in, SetupPart::Problems).content, "", "none while the field is empty");
}

TEST(removeNeedsASelection) {
    g_context = "remove";
    const SetupModel m = setup_cases::model(SetupPage::Income);
    SetupInputs in = setupInputs(m);
    CHECK(!stateOf(m, in, SetupPart::RemoveIncome).enabled, "nothing selected");
    in.selectedRows = 2;
    CHECK(stateOf(m, in, SetupPart::RemoveIncome).enabled, "two rows");
}

TEST(escape) {
    g_context = "escape";
    SetupFooter f;
    CHECK(setupEscape(f) == SetupEscape::None, "no button");
    f.right = "Done";
    f.action = SetupAction::Close;
    CHECK(setupEscape(f) == SetupEscape::Right, "the only button closes");
    f.rightEnabled = false;
    CHECK(setupEscape(f) == SetupEscape::None, "but it is off");
    f.rightEnabled = true;
    f.action = SetupAction::Build;
    CHECK(setupEscape(f) == SetupEscape::None, "Escape never builds");
    f.left = "Later";
    CHECK(setupEscape(f) == SetupEscape::Left, "the left button first");
}

TEST(names) {
    g_context = "names";
    CHECK_EQ(setupButtonLabel("Checking…"), "Intake setup Checking", "without the dots");
    CHECK_EQ(setupCellName(SetupCell::Folder, 9), "Folder, row 10", "a cell");
    CHECK(setupTypeChoices("soulseek") == Texts({"web", "soulseek", "manual"}), "the known types");
    CHECK(setupTypeChoices("vinyl") == Texts({"web", "soulseek", "manual", "vinyl"}), "and one of the user's");
    CHECK(setupTypeChoices("").size() == 4, "none is one too");
}

TEST(chooser) {
    g_context = "chooser";
    SetupInputs in;
    in.library = "/Volumes/tunes/library";
    in.journalPath = "/Volumes/tunes/meta/journal.ndjson";
    const SetupChooser library = setupChooser(SetupPart::LibraryBrowse, in, kPosix);
    CHECK(library.message == "Choose the library folder." && library.start == in.library, "where the field is");
    CHECK(!library.several && library.createFolders, "one folder, a new one too");
    CHECK_EQ(setupChooser(SetupPart::JournalBrowse, in, kPosix).start, "/Volumes/tunes/meta", "the journal's folder");
    in.journalPath = "D:\\Meta\\journal.ndjson";
    CHECK_EQ(setupChooser(SetupPart::JournalBrowse, in, kWindows).start, "D:\\Meta", "on Windows");
    in.journalPath = "journal";
    CHECK_EQ(setupChooser(SetupPart::JournalBrowse, in, kPosix).start, "", "a name alone has none");
    CHECK_EQ(setupChooser(SetupPart::RulesBrowse, in, kPosix).message, "Choose the folder for the intake rules.", "rules");
    CHECK_EQ(setupChooser(SetupPart::HiresBrowse, in, kPosix).message, "Choose the hi-res library folder.", "hi-res");
    const SetupChooser income = setupChooser(SetupPart::AddIncome, in, kPosix);
    CHECK(income.several && !income.createFolders && income.start.empty(), "income folders are there already");

    CHECK_EQ(setupChosenPath(SetupPart::RulesField, "/a", kPosix), "/a", "the folder");
    CHECK_EQ(setupChosenPath(SetupPart::JournalField, "/a", kPosix), "/a/intake-journal.ndjson", "the journal in it");
    CHECK_EQ(setupChosenPath(SetupPart::JournalField, "/", kPosix), "/intake-journal.ndjson", "in the root");
    CHECK_EQ(setupChosenPath(SetupPart::JournalField, "D:\\", kWindows), "D:\\intake-journal.ndjson", "in a drive");
    CHECK_EQ(setupChosenPath(SetupPart::JournalField, "\\\\nas\\music", kWindows), "\\\\nas\\music\\intake-journal.ndjson",
             "in a share");
}
