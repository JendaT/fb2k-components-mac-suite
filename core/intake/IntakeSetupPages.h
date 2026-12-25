//
//  IntakeSetupPages.h
//  foo_jl_intake
//
//  What the "Set Up Intake…" sheet (doc 04 "Setup") shows for a SetupModel,
//  as values: the window's title, step and footer, the items of each page
//  from top to bottom with their fixed texts and gaps, and the state of
//  those that change. A window builds a page's items once, when the page or
//  the mode changes, and applies setupPageState at every render.
//
//  Window: kContentWidth x kContentHeight of content. Header: the page title
//  at the left, "Step n of m" at the right in the secondary colour (none on
//  Checking, CheckFailed and Done). Footer: the left button (Cancel, Later
//  or Close; Escape) at the left, Back and the default button (Return) at
//  the right, per the footer table of doc 04; a page with no left button
//  closes on Escape when its only button closes the sheet. The Maps page has
//  one more line under the buttons, always: kMapsLaterText (on Windows
//  kMapsLaterTextWindows).
//
//  Pages:
//   - Checking: a spinner and kSetupCheckingText. CheckFailed: its text.
//   - Requirements: the intro, one row per finding (a mark whose name for a
//     screen reader is Found, Missing, Problem or Info, the title, the
//     detail), Check Again, the running line or the error.
//   - Income: the intro, the table (Name and Folder editable, Type a
//     pop-up; new rows "web"), + (several folders at once) and −, the
//     problems under the table, one line per row.
//   - Library: Library folder and Hi-res library folder, each with Browse…;
//     "Same as library" (on while the model's hi-res library is empty when
//     the page is shown) disables the second field. MapsOnly shows the same
//     fields with its own intro.
//   - Journal: Journal file with Choose Folder… (sets
//     <folder>/intake-journal.ndjson).
//   - Rules: Rules folder with Browse…, then a box with the summary, the
//     dry-run line, the error lines and Check Again, and the sentence above
//     the footer (setupCreateSentence).
//   - Maps: the intro, then a box with the layout block (the model's
//     layoutLines) and the build's line: "Build waits: …", the running line
//     with a spinner, or the result (with Show in Finder for the name
//     variants report).
//   - Done: setupDoneText.
//  A problem line shows under its field once the field holds something; an
//  empty required field only keeps Continue disabled.
//
//  Keyboard: the page's controls in reading order (setupKeyOrder), then the
//  footer's (left button, Back, default button), in a loop; the first field
//  or table (else the default button) takes the focus.
//
//  Thread-safety: pure.
//

#pragma once

#include "common/Base.h"
#include "common/Colour.h"

#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "intake/IntakeSetupModel.h"

JL_COMPONENT_BEGIN(intake)

namespace setup_layout {
inline constexpr double kContentWidth = 560;
inline constexpr double kContentHeight = 440;
inline constexpr double kMargin = 20;
inline constexpr double kBodyWidth = kContentWidth - 2 * kMargin;  // 520
inline constexpr double kTitleTop = 16;
inline constexpr double kTitleSize = 15;
inline constexpr double kStepSize = 12;
inline constexpr double kStepGap = 12;          // the least between title and step
inline constexpr double kPageTop = 14;          // under the title
inline constexpr double kPageBottom = 16;       // above the buttons
inline constexpr double kButtonsBottom = 18;    // on pages without the footnote
inline constexpr double kButtonGap = 12;        // between Back and the default button
inline constexpr double kMinButtonWidth = 86;
inline constexpr double kFootnoteSize = 11;
inline constexpr double kFootnoteTop = 10;      // under the buttons
inline constexpr double kFootnoteBottom = 14;
inline constexpr double kRowGap = 8;            // between two things in one row
inline constexpr double kSpinnerSize = 16;
inline constexpr double kFieldSize = 13;        // the letters in a path field
inline constexpr double kBoxInset = 6;
inline constexpr double kBoxMinHeight = 60;
inline constexpr double kMarkSize = 16;         // a finding's
inline constexpr double kFindingTitleSize = 13;
inline constexpr double kFindingDetailSize = 11;
inline constexpr double kFindingLineGap = 1;    // between its title and its detail
inline constexpr double kFindingGap = 8;        // between two findings
inline constexpr double kTableMinHeight = 96;
inline constexpr double kTableRowHeight = 24;
inline constexpr double kTableCellInset = 2;
inline constexpr double kTableTextSize = 12;
inline constexpr double kTableMinColumn = 60;
inline constexpr double kRowButtonWidth = 24;   // + and −, with no gap between them
inline constexpr double kRowButtonHeight = 22;
}  // namespace setup_layout

// --- the window around the page ---

inline constexpr const char *kSetupWindowTitle = "Set Up Intake";
// Without an owner window there is no sheet.
inline constexpr const char *kSetupNoWindowText = "The Preferences window is not open.";

// "Set Up Intake", "Income folders", ...
const char *setupPageTitle(SetupPage page, SetupMode mode);
// "Step n of m"; "" on a page that shows no step.
std::string setupStepLine(const SetupModel &model);

// What the default button does.
enum class SetupAction {
    None,
    Continue,
    Create,
    Build,
    Close,
};

struct SetupFooter {
    std::string left;     // "": none. Always enabled, and always closes
    bool back = false;
    std::string right;    // "": none
    SetupAction action = SetupAction::None;
    bool rightEnabled = true;
    std::string footnote;  // "": none
};

inline constexpr const char *kSetupBackTitle = "Back";

SetupFooter setupFooter(const SetupModel &model);

// The button that Escape presses.
enum class SetupEscape {
    None,
    Left,
    Right,
};
SetupEscape setupEscape(const SetupFooter &footer);

// A control's name for a screen reader: "Intake setup " + name.
std::string setupControlLabel(std::string_view name);
// The same for a footer button, whose name is its title without "…".
std::string setupButtonLabel(std::string_view title);

// --- a page's items ---

enum class SetupPart {
    None,
    Main,      // CheckFailed, Done; Maps: the Done text
    Findings,  // the model's findings, one row each
    Status,
    CheckAgain,
    IncomeTable,
    AddIncome,
    RemoveIncome,
    Problems,  // Income (rows), Journal, Rules
    LibraryField,
    LibraryBrowse,
    LibraryProblems,
    SameAsLibrary,
    HiresField,
    HiresBrowse,
    HiresProblems,
    JournalField,
    JournalBrowse,
    RulesField,
    RulesBrowse,
    Summary,
    Errors,
    CreateSentence,
    LayoutLines,
    ShowReport,
};

enum class SetupItemKind {
    Paragraph,   // wraps at the page's (in a box, the box's) width
    Line,        // one line
    Busy,        // a turning spinner and a line
    Field,       // a path, with `button` at its right, together as wide as the page
    Checkbox,
    Button,
    Table,       // the income table: setupColumns, takes the height left
    RowButtons,  // the table's + and −
    Status,      // a spinner and a paragraph, with `button` (if there is one) at the page's right edge
    Box,         // scrolls `inside`, takes the height left
    Rest,        // the height left, empty
};

struct SetupItem {
    SetupItemKind kind = SetupItemKind::Paragraph;
    SetupPart part = SetupPart::None;  // None: `content` is all there is to it
    std::string content;               // the words, or a button's title
    std::string name;                  // for setupControlLabel
    double size = 13;                  // of the letters
    Role colour = Role::Text;
    bool selectable = false;
    bool whole = false;                // no line may end after a "/"
    double narrower = 0;               // how much of the width a paragraph leaves for what is beside it
    double after = 0;                  // the gap under it, if it shows
    SetupPart button = SetupPart::None;
    std::string buttonTitle;
    std::string buttonName;
    std::vector<SetupItem> inside;
};

// `style`: the model's; Windows has its own word for the Finder.
std::vector<SetupItem> setupPageItems(SetupPage page, SetupMode mode, path::Style style);

// The page's controls in the order of the Tab key.
std::vector<SetupPart> setupKeyOrder(const std::vector<SetupItem> &items);
// The one that has the focus on a new page: its first field or table; None
// where the default button has it.
SetupPart setupFirstKey(const std::vector<SetupItem> &items);

// --- the income table ---

enum class SetupCell {
    Name,
    Folder,
    Type,
};
struct SetupColumn {
    SetupCell cell;
    const char *id;
    const char *title;
    double width;
};
// The last one takes what is left over.
const std::vector<SetupColumn> &setupColumns();
// "Name, row 1" for row 0.
std::string setupCellName(SetupCell cell, std::size_t row);
// setupSourceTypes, and `current` at the end when it is none of them.
std::vector<std::string> setupTypeChoices(const std::string &current);

inline constexpr const char *kSetupAddIncomeName = "Add income folders";
inline constexpr const char *kSetupRemoveIncomeName = "Remove income folders";

// --- what the user has entered ---

// The controls of the page as they are now. Filled when a page is built;
// later renders of the page leave them alone, so typing is never disturbed.
struct SetupInputs {
    std::vector<SetupIncome> income;
    std::size_t selectedRows = 0;
    std::string library;
    std::string hiresLibrary;
    bool sameAsLibrary = true;
    std::string journalPath;
    std::string rulesDir;
};
SetupInputs setupInputs(const SetupModel &model);
// What a path field holds; "" for any other part.
const std::string &setupInput(const SetupInputs &inputs, SetupPart field);

// --- the state of a page ---

struct SetupRun {
    std::string content;
    Role colour = Role::Text;
    bool operator==(const SetupRun &) const = default;
};

// A line or paragraph without content is hidden, and its gap with it.
struct SetupPartState {
    SetupPart part = SetupPart::None;
    std::string content;
    Role colour = Role::Text;
    std::vector<SetupRun> runs;  // Summary: `content` in its colours
    std::string hint;            // a field's, while it is empty
    bool shown = true;           // Status: the whole row, the spinner too
    bool enabled = true;
    bool busy = false;           // Status: the spinner turns, else it is hidden
};

// Every part of the page that can change; the others stay as they were
// built. `now` is for a running build (buildRunningText).
std::vector<SetupPartState> setupPageState(const SetupModel &model, const SetupInputs &inputs, double now);

// A finding's mark: green, orange and blue on the Mac.
enum class SetupMark {
    Check,
    Warning,
    Info,
};
SetupMark setupMark(DoctorState state);

// --- the folder chooser ---

struct SetupChooser {
    std::string message;
    std::string start;           // "": the home folder
    bool several = false;
    bool createFolders = true;
};
// `button`: one of the Browse parts, or AddIncome.
SetupChooser setupChooser(SetupPart button, const SetupInputs &inputs, path::Style style = path::kNative);
// The field a Browse part fills in; None for any other.
SetupPart setupFieldOf(SetupPart button);
// What `field` gets for the folder chosen: the folder, in JournalField the
// journal in it.
std::string setupChosenPath(SetupPart field, const std::string &folder, path::Style style = path::kNative);

JL_COMPONENT_END
