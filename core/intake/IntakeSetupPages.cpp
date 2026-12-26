//
//  IntakeSetupPages.cpp
//  foo_jl_intake
//

#include "intake/IntakeSetupPages.h"

#include <algorithm>
#include <utility>

#include "common/Text.h"

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr const char *kIncomeIntro =
    "The folders where new downloads arrive. Intake scans them for new releases and, once you approve them, places "
    "them in your library. Type is a label Intake keeps with each release.";
constexpr const char *kLibraryIntro =
    "Where finished releases go. Intake expects <library>/[Collection]/<Artist>/<release>.";
constexpr const char *kMapsOnlyLibraryIntro = "The library folders to build the maps from.";
constexpr const char *kLibraryHint = "Releases go here (music.hq in the rules).";
constexpr const char *kHiresHint =
    "Hi-res releases go here (music.uhq). With Same as library they go to the library folder.";
constexpr const char *kJournalIntro =
    "Intake writes a line to the journal for every release it places. The file is created at the first placement.";
constexpr const char *kJournalHint = "Default: next to the library, in music.meta.";
constexpr const char *kRulesHint = "Intake keeps its rules here and uses this folder from now on.";
constexpr const char *kLayoutIntro =
    "Intake expects <library>/[Collection]/<Artist>/<release>. Top-level folders:";
constexpr const char *kReadingText = "Reading…";
constexpr const char *kSameAsLibrary = "Same as library";
constexpr const char *kCheckAgain = "Check Again";
constexpr const char *kBrowse = "Browse…";

// The width of a spinner with its gap, and of Requirements' Check Again.
constexpr double kBesideSpinner = setup_layout::kSpinnerSize + setup_layout::kRowGap;
constexpr double kBesideCheckAgain = 120 + setup_layout::kRowGap;

// --- items ---

SetupItem paragraph(const char *content, double size, double after, Role colour = Role::Text) {
    SetupItem i;
    i.content = content;
    i.size = size;
    i.colour = colour;
    i.after = after;
    return i;
}

SetupItem hint(const char *content) {
    return paragraph(content, 11, 2, Role::SecondaryText);
}

// A paragraph whose words come from the state.
SetupItem changing(SetupPart part, double size, double after, bool selectable = true) {
    SetupItem i = paragraph("", size, after);
    i.part = part;
    i.selectable = selectable;
    return i;
}

SetupItem caption(const char *content) {
    SetupItem i = paragraph(content, 13, 4);
    i.kind = SetupItemKind::Line;
    return i;
}

SetupItem control(SetupItemKind kind, SetupPart part, const char *title, const char *name, double after) {
    SetupItem i = paragraph(title, 13, after);
    i.kind = kind;
    i.part = part;
    i.name = name;
    return i;
}

SetupItem withButton(SetupItem i, SetupPart part, const char *title, const char *name) {
    i.button = part;
    i.buttonTitle = title;
    i.buttonName = name;
    return i;
}

SetupItem field(SetupPart part, const char *name, SetupPart button, const char *title, const char *buttonName) {
    return withButton(control(SetupItemKind::Field, part, "", name, 4), button, title, buttonName);
}

SetupItem status(const char *spinnerName, double size, double narrower, double after) {
    SetupItem i = control(SetupItemKind::Status, SetupPart::Status, "", spinnerName, after);
    i.size = size;
    i.narrower = narrower;
    i.selectable = true;
    return i;
}

SetupItem box(const char *name, double after, std::vector<SetupItem> inside) {
    SetupItem i = control(SetupItemKind::Box, SetupPart::None, "", name, after);
    i.inside = std::move(inside);
    return i;
}

SetupItem rest() {
    SetupItem i;
    i.kind = SetupItemKind::Rest;
    return i;
}

SetupItem whole(SetupItem i) {
    i.whole = true;
    return i;
}

// --- states ---

SetupPartState said(SetupPart part, std::string content, Role colour = Role::Text) {
    SetupPartState s;
    s.part = part;
    s.content = std::move(content);
    s.colour = colour;
    return s;
}

SetupPartState enabledIf(SetupPart part, bool enabled) {
    SetupPartState s;
    s.part = part;
    s.enabled = enabled;
    return s;
}

SetupPartState fieldState(SetupPart part, bool enabled = true, std::string hintText = {}) {
    SetupPartState s = enabledIf(part, enabled);
    s.hint = std::move(hintText);
    return s;
}

// A folder's name may not be UTF-8. It then shows as nothing by itself,
// where a window could show nothing of the whole text it stands in.
std::string showable(const std::string &s) {
    return text::isValidUtf8(s) ? s : std::string();
}

std::string lines(const std::vector<std::string> &all) {
    std::vector<std::string> out;
    for (const std::string &line : all) out.push_back(showable(line));
    return text::join(out, "\n");
}

std::vector<SetupProblem> problemsOnPage(const SetupModel &m) {
    std::vector<SetupProblem> all = pageProblems(m);
    all.insert(all.end(), m.diskProblems.begin(), m.diskProblems.end());
    return all;
}

SetupPartState problemsUnder(const SetupModel &m, SetupPart part, SetupField ofField, const std::string &typed) {
    std::vector<std::string> out;
    if (!cleanTypedPath(typed, m.style).empty()) {
        for (const SetupProblem &p : problemsFor(problemsOnPage(m), ofField)) out.push_back(setupProblemLine(p));
    }
    return said(part, lines(out), Role::Red);
}

std::string doneText(const SetupModel &m) {
    return setupDoneText(m.create.folder, m.autoScanOn, m.create.turnedOnBundled, m.create.mapsKept);
}

std::vector<SetupPartState> requirementsState(const SetupModel &m) {
    SetupPartState line = said(SetupPart::Status, "", Role::SecondaryText);
    line.busy = m.doctorRunning;
    if (m.doctorRunning) {
        line.content = kDoctorRunningText;
    } else if (!m.doctorError.empty()) {
        line.content = doctorFailedSheetText(m.doctorError);
        line.colour = Role::Red;
    }
    return {line, enabledIf(SetupPart::CheckAgain, !m.doctorRunning)};
}

std::vector<SetupPartState> incomeState(const SetupModel &m, const SetupInputs &inputs) {
    std::vector<std::string> out;
    bool onlyNoIncome = true;
    for (const SetupProblem &p : problemsFor(problemsOnPage(m), SetupField::Income)) {
        out.push_back(setupProblemLine(p));
        if (p.text != kSetupNoIncomeText) onlyNoIncome = false;
    }
    return {enabledIf(SetupPart::RemoveIncome, inputs.selectedRows > 0),
            said(SetupPart::Problems, lines(out), onlyNoIncome ? Role::SecondaryText : Role::Red)};
}

std::vector<SetupPartState> libraryState(const SetupModel &m, const SetupInputs &inputs) {
    const bool windows = m.style == path::Style::Windows;
    const bool same = inputs.sameAsLibrary;
    return {
        fieldState(SetupPart::LibraryField, true, windows ? "\\\\server\\music\\music.hq" : "/Volumes/music/music.hq"),
        problemsUnder(m, SetupPart::LibraryProblems, SetupField::Library, inputs.library),
        fieldState(SetupPart::HiresField, !same,
                   same ? kSameAsLibrary : windows ? "\\\\server\\music\\music.uhq" : "/Volumes/music/music.uhq"),
        enabledIf(SetupPart::HiresBrowse, !same),
        problemsUnder(m, SetupPart::HiresProblems, SetupField::HiresLibrary, same ? std::string() : inputs.hiresLibrary),
    };
}

SetupPartState summary(const SetupModel &m) {
    const SetupSpec &s = m.spec;
    SetupPartState out = said(SetupPart::Summary, "");
    const auto add = [&](const std::string &content, Role colour) {
        out.content += content;
        if (!out.runs.empty() && out.runs.back().colour == colour) out.runs.back().content += content;
        else out.runs.push_back({content, colour});
    };
    const auto name = [&](const std::string &content) { add(content, Role::SecondaryText); };
    const auto value = [&](const std::string &content) { add(content, Role::Text); };
    const auto path = [&](const std::string &typed) { value(showable(cleanTypedPath(typed, m.style))); };
    name("Income folders:");
    for (const SetupIncome &income : s.income) {
        value("\n");
        name(showable(income.name) + " (" + showable(income.sourceType) + "): ");
        path(income.path);
    }
    name("\nLibrary: ");
    path(s.library);
    name("\nHi-res library: ");
    if (s.hiresLibrary.empty()) value(kSameAsLibrary);
    else path(s.hiresLibrary);
    name("\nJournal: ");
    path(s.journalPath);
    return out;
}

std::vector<SetupPartState> rulesState(const SetupModel &m, const SetupInputs &inputs) {
    const DryRunState &d = m.dryRun;
    const CreateState &c = m.create;
    const bool problems = !pageProblems(m).empty();
    const bool current = !d.resultKey.empty() && d.resultKey == dryRunKey(m.spec, m.rulesDir, m.style);
    const bool creating = c.phase == CreatePhase::Running || c.phase == CreatePhase::Reported;

    SetupPartState line = said(SetupPart::Status, "");
    if (c.phase == CreatePhase::Running) {
        line.busy = true;
        line.content = kCreateRunningText;
    } else if (c.phase == CreatePhase::Reported) {
        line.content = kInitSlowText;
    } else if (problems) {
        // They stand under the field.
    } else if (d.running) {
        line.busy = true;
        line.content = d.slow ? kDryRunSlowText : kDryRunRunningText;
    } else if (current && d.resultOk) {
        line.content = dryRunOkText(d.result, m.rulesDir, m.style);
    } else if (!current && c.phase != CreatePhase::Failed) {
        // The dry run 0.5 s after the last edit. A failed Create schedules
        // none: its error lines show and Check Again runs the next one.
        line.busy = true;
        line.content = kDryRunRunningText;
    }
    line.shown = !line.content.empty();

    std::vector<std::string> errors;
    const bool laneBusy = c.phase == CreatePhase::Idle && !c.errorLines.empty();
    const bool initFailed = c.phase == CreatePhase::Failed && !(current && !d.running);
    if (laneBusy || initFailed) errors = c.errorLines;
    if (!creating && !problems && current && !d.running && !d.resultOk) {
        errors.insert(errors.end(), d.errorLines.begin(), d.errorLines.end());
    }

    SetupPartState again = enabledIf(SetupPart::CheckAgain, !d.running && !problems);
    again.shown = !creating;
    return {
        fieldState(SetupPart::RulesField, !creating),
        enabledIf(SetupPart::RulesBrowse, !creating),
        problemsUnder(m, SetupPart::Problems, SetupField::Rules, inputs.rulesDir),
        summary(m),
        line,
        said(SetupPart::Errors, lines(errors), Role::Red),
        again,
        said(SetupPart::CreateSentence, setupCreateSentence(m.autoScanOn)),
    };
}

std::vector<SetupPartState> mapsState(const SetupModel &m, double now) {
    const BuildState &b = m.build;
    const bool created = m.mode == SetupMode::Full && m.create.phase == CreatePhase::Done;
    SetupPartState line = said(SetupPart::Status, "");
    SetupPartState report = enabledIf(SetupPart::ShowReport, true);
    report.shown = false;
    switch (b.phase) {
        case BuildPhase::Running:
            line.busy = true;
            line.content = buildRunningText(b.startedAt, now);
            break;
        case BuildPhase::Finished:
            line.content = b.result.text;
            if (b.result.buttons == MapsButtons::LaterBuild) line.colour = Role::Red;
            report.shown = !b.result.reportPath.empty();
            break;
        case BuildPhase::Idle:
            if (!b.blocker.empty()) {
                line.content = buildBlockedText(b.blocker);
                line.colour = Role::Orange;
            } else if (m.mode == SetupMode::MapsOnly) {
                std::vector<std::string> problems;
                for (const SetupProblem &p : pageProblems(m)) problems.push_back(setupProblemLine(p));
                line.content = lines(problems);
                line.colour = Role::Red;
            }
            break;
    }
    line.shown = !line.content.empty();
    const bool reading = b.layoutReading || b.layoutLines.empty();
    return {
        said(SetupPart::Main, created ? doneText(m) : std::string()),
        said(SetupPart::LayoutLines, reading ? std::string(kReadingText) : lines(b.layoutLines), Role::SecondaryText),
        line,
        report,
    };
}

} // anonymous namespace

// --- the window around the page ---

const char *setupPageTitle(SetupPage page, SetupMode mode) {
    switch (page) {
        case SetupPage::Checking:
        case SetupPage::CheckFailed: return mode == SetupMode::Full ? "Set Up Intake" : "Build Collection Maps";
        case SetupPage::Requirements: return "Requirements";
        case SetupPage::Income: return "Income folders";
        case SetupPage::Library: return "Library";
        case SetupPage::Journal: return "Journal";
        case SetupPage::Rules: return "Rules folder";
        case SetupPage::Maps: return "Collection maps";
        case SetupPage::Done: return "Done";
    }
    return "Set Up Intake";
}

std::string setupStepLine(const SetupModel &model) {
    const int step = setupStepNumber(model);
    if (step <= 0) return {};
    return "Step " + std::to_string(step) + " of " + std::to_string(setupSteps(model).size());
}

SetupFooter setupFooter(const SetupModel &m) {
    SetupFooter f;
    const bool back = previousPage(m).has_value();
    const auto right = [&](const char *title, SetupAction action, bool enabled = true) {
        f.right = title;
        f.action = action;
        f.rightEnabled = enabled;
    };
    switch (m.page) {
        case SetupPage::Checking:
            f.left = "Cancel";
            right("Continue", SetupAction::Continue, false);
            break;
        case SetupPage::CheckFailed: right("Close", SetupAction::Close); break;
        case SetupPage::Requirements:
        case SetupPage::Income:
        case SetupPage::Library:
        case SetupPage::Journal:
            f.left = "Cancel";
            f.back = back;
            right(m.diskChecking ? "Checking…" : "Continue", SetupAction::Continue, !m.diskChecking && canContinue(m));
            break;
        case SetupPage::Rules:
            if (m.create.phase == CreatePhase::Running) break;  // no button until it ends or reports
            if (m.create.phase == CreatePhase::Reported) {
                right("Close", SetupAction::Close);
                break;
            }
            f.left = "Cancel";
            f.back = back;
            right("Create", SetupAction::Create, canCreate(m));
            break;
        case SetupPage::Maps:
            f.footnote = m.style == path::Style::Windows ? kMapsLaterTextWindows : kMapsLaterText;
            if (m.build.phase == BuildPhase::Running) {
                f.left = "Close";
                break;
            }
            if (m.build.phase == BuildPhase::Finished && m.build.result.buttons == MapsButtons::Done) {
                right("Done", SetupAction::Close);
                break;
            }
            f.left = m.mode == SetupMode::Full ? "Later" : "Cancel";
            f.back = back && m.mode == SetupMode::MapsOnly;  // Full: the rules are written, no way back
            right("Build", SetupAction::Build, canBuild(m));
            break;
        case SetupPage::Done: right("Done", SetupAction::Close); break;
    }
    return f;
}

SetupEscape setupEscape(const SetupFooter &footer) {
    if (!footer.left.empty()) return SetupEscape::Left;
    if (!footer.right.empty() && footer.rightEnabled && footer.action == SetupAction::Close) return SetupEscape::Right;
    return SetupEscape::None;
}

std::string setupControlLabel(std::string_view name) {
    return "Intake setup " + std::string(name);
}

std::string setupButtonLabel(std::string_view title) {
    return setupControlLabel(text::replaceAll(title, "…", ""));
}

// --- a page's items ---

std::vector<SetupItem> setupPageItems(SetupPage page, SetupMode mode, path::Style style) {
    const bool windows = style == path::Style::Windows;
    using enum SetupPart;
    const SetupItem checkAgain = control(SetupItemKind::Button, CheckAgain, kCheckAgain, kCheckAgain, 0);
    switch (page) {
        case SetupPage::Checking:
            return {control(SetupItemKind::Busy, None, kSetupCheckingText, "Checking", 0), rest()};
        case SetupPage::CheckFailed:
        case SetupPage::Done: return {changing(Main, 13, 0), rest()};
        case SetupPage::Requirements: {
            SetupItem findings = box("Requirements", 8, {});
            findings.part = Findings;
            return {
                paragraph(kDoctorIntroText, 13, 10),
                findings,
                withButton(status("Checking the requirements", 11, kBesideSpinner + kBesideCheckAgain, 0), CheckAgain,
                           kCheckAgain, kCheckAgain),
            };
        }
        case SetupPage::Income:
            return {
                paragraph(kIncomeIntro, 13, 10),
                control(SetupItemKind::Table, IncomeTable, "", "Income folders", 6),
                control(SetupItemKind::RowButtons, None, "", "", 6),
                changing(Problems, 11, 0),
            };
        case SetupPage::Library:
            return {
                mode == SetupMode::MapsOnly ? paragraph(kMapsOnlyLibraryIntro, 13, 12)
                                            : whole(paragraph(kLibraryIntro, 13, 12)),
                caption("Library folder"),
                field(LibraryField, "Library folder", LibraryBrowse, kBrowse, "Choose library folder"),
                hint(kLibraryHint),
                changing(LibraryProblems, 11, 14),
                caption("Hi-res library folder"),
                field(HiresField, "Hi-res library folder", HiresBrowse, kBrowse, "Choose hi-res library folder"),
                control(SetupItemKind::Checkbox, SameAsLibrary, kSameAsLibrary, kSameAsLibrary, 2),
                hint(kHiresHint),
                changing(HiresProblems, 11, 0),
                rest(),
            };
        case SetupPage::Journal:
            return {
                paragraph(kJournalIntro, 13, 12),
                caption("Journal file"),
                field(JournalField, "Journal file", JournalBrowse, "Choose Folder…", "Choose journal folder"),
                hint(kJournalHint),
                changing(Problems, 11, 0),
                rest(),
            };
        case SetupPage::Rules:
            return {
                caption("Rules folder"),
                field(RulesField, "Rules folder", RulesBrowse, kBrowse, "Choose rules folder"),
                hint(kRulesHint),
                changing(Problems, 11, 8),
                box("Summary", 10,
                    {changing(Summary, 12, 10), status("Checking the setup", 12, kBesideSpinner, 6),
                     changing(Errors, 12, 6), checkAgain}),
                changing(CreateSentence, 12, 0, false),
            };
        case SetupPage::Maps:
            return {
                changing(Main, 12, 10),
                paragraph(kMapsIntroText, 13, 10),
                box("Library layout", 0,
                    {whole(paragraph(kLayoutIntro, 12, 4)), changing(LayoutLines, 11, 12),
                     status("Building collection maps", 12, kBesideSpinner, 6),
                     control(SetupItemKind::Button, ShowReport, windows ? "Show in Explorer" : "Show in Finder",
                             windows ? "Show name variants in Explorer" : "Show name variants in Finder", 0)}),
            };
    }
    return {};
}

std::vector<SetupPart> setupKeyOrder(const std::vector<SetupItem> &items) {
    std::vector<SetupPart> order;
    for (const SetupItem &i : items) {
        switch (i.kind) {
            case SetupItemKind::Field:
            case SetupItemKind::Checkbox:
            case SetupItemKind::Button:
            case SetupItemKind::Table: order.push_back(i.part); break;
            case SetupItemKind::RowButtons:
                order.insert(order.end(), {SetupPart::AddIncome, SetupPart::RemoveIncome});
                break;
            default: break;
        }
        if (i.button != SetupPart::None) order.push_back(i.button);
        const std::vector<SetupPart> inside = setupKeyOrder(i.inside);
        order.insert(order.end(), inside.begin(), inside.end());
    }
    return order;
}

SetupPart setupFirstKey(const std::vector<SetupItem> &items) {
    const auto first = std::find_if(items.begin(), items.end(), [](const SetupItem &i) {
        return i.kind == SetupItemKind::Field || i.kind == SetupItemKind::Table;
    });
    return first == items.end() ? SetupPart::None : first->part;
}

// --- the income table ---

const std::vector<SetupColumn> &setupColumns() {
    // On the Mac, with the cells' spacing (17 each), these stay under the
    // width that a scroller always shown leaves (503).
    static const std::vector<SetupColumn> columns = {
        {SetupCell::Name, "name", "Name", 100},
        {SetupCell::Folder, "path", "Folder", 256},
        {SetupCell::Type, "type", "Type", 92},
    };
    return columns;
}

std::string setupCellName(SetupCell cell, std::size_t row) {
    const char *column = "";
    for (const SetupColumn &c : setupColumns()) {
        if (c.cell == cell) column = c.title;
    }
    return std::string(column) + ", row " + std::to_string(row + 1);
}

std::vector<std::string> setupTypeChoices(const std::string &current) {
    std::vector<std::string> choices = setupSourceTypes();
    if (std::find(choices.begin(), choices.end(), current) == choices.end()) choices.push_back(current);
    return choices;
}

// --- what the user has entered ---

SetupInputs setupInputs(const SetupModel &model) {
    SetupInputs in;
    in.income = model.spec.income;
    in.library = model.spec.library;
    in.hiresLibrary = model.spec.hiresLibrary;
    in.sameAsLibrary = model.spec.hiresLibrary.empty();
    in.journalPath = model.spec.journalPath;
    in.rulesDir = model.rulesDir;
    return in;
}

const std::string &setupInput(const SetupInputs &inputs, SetupPart fieldPart) {
    static const std::string none;
    switch (fieldPart) {
        case SetupPart::LibraryField: return inputs.library;
        case SetupPart::HiresField: return inputs.hiresLibrary;
        case SetupPart::JournalField: return inputs.journalPath;
        case SetupPart::RulesField: return inputs.rulesDir;
        default: return none;
    }
}

// --- the state of a page ---

std::vector<SetupPartState> setupPageState(const SetupModel &m, const SetupInputs &inputs, double now) {
    switch (m.page) {
        case SetupPage::Checking: return {};
        case SetupPage::CheckFailed: return {said(SetupPart::Main, m.checkFailedText)};
        case SetupPage::Requirements: return requirementsState(m);
        case SetupPage::Income: return incomeState(m, inputs);
        case SetupPage::Library: return libraryState(m, inputs);
        case SetupPage::Journal:
            return {fieldState(SetupPart::JournalField),
                    problemsUnder(m, SetupPart::Problems, SetupField::Journal, inputs.journalPath)};
        case SetupPage::Rules: return rulesState(m, inputs);
        case SetupPage::Maps: return mapsState(m, now);
        case SetupPage::Done: return {said(SetupPart::Main, doneText(m))};
    }
    return {};
}

SetupMark setupMark(DoctorState state) {
    switch (state) {
        case DoctorState::Found: return SetupMark::Check;
        case DoctorState::Missing:
        case DoctorState::Problem: return SetupMark::Warning;
        case DoctorState::Info: return SetupMark::Info;
    }
    return SetupMark::Check;
}

// --- the folder chooser ---

SetupPart setupFieldOf(SetupPart button) {
    switch (button) {
        case SetupPart::LibraryBrowse: return SetupPart::LibraryField;
        case SetupPart::HiresBrowse: return SetupPart::HiresField;
        case SetupPart::JournalBrowse: return SetupPart::JournalField;
        case SetupPart::RulesBrowse: return SetupPart::RulesField;
        default: return SetupPart::None;
    }
}

SetupChooser setupChooser(SetupPart button, const SetupInputs &inputs, path::Style style) {
    SetupChooser c;
    c.start = setupInput(inputs, setupFieldOf(button));
    switch (button) {
        case SetupPart::LibraryBrowse: c.message = "Choose the library folder."; break;
        case SetupPart::HiresBrowse: c.message = "Choose the hi-res library folder."; break;
        case SetupPart::RulesBrowse: c.message = "Choose the folder for the intake rules."; break;
        case SetupPart::JournalBrowse:
            c.message = "Choose the folder for the journal file.";
            c.start = path::parent(c.start, style);
            break;
        default:
            c.message = "Choose the income folders.";
            c.several = true;
            c.createFolders = false;
            break;
    }
    return c;
}

std::string setupChosenPath(SetupPart fieldPart, const std::string &folder, path::Style style) {
    return fieldPart == SetupPart::JournalField ? path::join(folder, "intake-journal.ndjson", style) : folder;
}

JL_COMPONENT_END
