//
//  IntakePrefsRows.h
//  foo_jl_intake
//
//  The Tools > Intake preferences page as data (doc 04 "Preferences page"):
//  the cards and what stands in them, top to bottom, and the texts that
//  follow the settings. A page builds its controls from prefsPage(), fills
//  them through IntakePrefsModel and draws; the numbers are in
//  IntakePrefsLayout.h.
//
//  Cards (1-8, the order of prefs_layout::Card):
//   1. Command-line tool: "Use the bundled CLI" (use_bundled_cli; the CLI's
//      version and whether it runs under it), the Requirements section, then,
//      behind the disclosure "Use another CLI (advanced)", CLI path (a .ts
//      path runs through bun) and bun path (empty: found by itself, the
//      result as the field's prompt).
//   2. Rules: the rules folder (empty: the CLI's own configuration), then
//      the setup section (rulesCardState).
//   3. Status: the loader's values, Test CLI and Reload now, their result.
//   4. Watched folders: a path per line; problem lines are marked in place
//      and listed under the box (by their text alone: these folders are
//      usually on a share).
//   5. Share links (B11): a link per line, each with a flag under the box:
//      where it points, or why it is not used.
//   6. Row colours (B10): a row per tint_* key, "No tint" stores 0; Reset
//      colours removes the six keys, so the defaults apply.
//   7. Behaviour: the confirmations (B6, B10) and the log level.
//   8. Income folders, the wide card: the automatic scan (B12), the folders,
//      read-only, and a note about where they come from.
//
//  The Tab key goes through the controls in this order; in a row the field
//  or colour comes before its button or checkbox.
//
//  Pure, but for shareLinkFlags, pathChecks and setupProbes, which ask the
//  disk through what they are given.
//

#pragma once

#include "common/Base.h"
#include "common/Path.h"
#include "common/Settings.h"
#include "common/Text.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <vector>

#include "intake/IntakeCliChoice.h"
#include "intake/IntakeCommandArgs.h"
#include "intake/IntakeDoctor.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakeSettingsParse.h"
#include "intake/IntakeSetupState.h"
#include "intake/IntakeWatchSet.h"

JL_COMPONENT_BEGIN(intake)

// --- the page ---

enum class PrefsPart : std::uint8_t {
    None,
    UseBundled, Requirements, OwnCli, CliPath, BunPath,              // 1
    RulesFolder, RulesSetup,                                         // 2
    State, CliVersion, Releases, LastError, TestCli, Reload, Result, // 3
    WatchedFolders,                                                  // 4
    ShareLinks,                                                      // 5
    Tint, ResetColours,                                              // 6
    ConfirmGc, ConfirmReject, LogLevel,                              // 7
    AutoScan, IncomeTable, IncomeNote,                               // 8
};

struct PrefsButton {
    PrefsPart part = PrefsPart::None;
    std::string title;
    std::string label;  // for screen readers
};

struct PrefsItem {
    enum class Kind : std::uint8_t {
        Subsection,
        Toggle,        // a checkbox and its hint
        Requirements,  // a heading with Check Again, a line, and a line per finding
        Disclosure,    // a triangle and its title: shows the items `inside`
        Path,          // a heading with Browse…, a field, a hint
        RulesSetup,    // a text with a button, a hint
        Value,         // a name and what it is
        Buttons,       // with a spinner after the first card's: busy
        Note,          // a hint by itself
        List,          // a box with a path per line, a hint
        Tint,          // a name, a colour, a checkbox
        Choice,        // a heading, a pop-up, a hint
        Table,
    };
    Kind kind = Kind::Note;
    PrefsPart part = PrefsPart::None;
    // label: the name; help: the hint at first; prompt: what an empty field
    // shows; spokenName: for screen readers. Toggles and the choice have
    // their key, the paths and lists too.
    SettingRow row;
    std::vector<PrefsButton> buttons;
    std::size_t slot = 0;       // Tint: in kTintSlots
    double gap = 0;             // more room under it
    bool inside = false;        // of the disclosure before it
    bool atEnd = false;         // Buttons: at the right
    bool spinner = false;       // Buttons
    bool result = false;        // Note: can be copied, hidden while it has no words
};

struct PrefsCard {
    std::string title;  // shown in capitals
    std::vector<PrefsItem> items;
};

struct PrefsPage {
    std::string title;
    std::string intro;
    std::vector<PrefsCard> cards;  // prefs_layout::kCardCount

    const PrefsItem *find(PrefsPart part) const;  // the first one, or null
};

PrefsPage prefsPage(int defaultLogLevel, path::Style style);

struct PrefsColumn {
    const char *id;
    const char *title;
    double width;
};
// The last one takes what the others leave.
inline constexpr PrefsColumn kIncomeColumns[] = {{"name", "Name", 90}, {"state", "State", 92}, {"path", "Folder", 260}};

// Labels of the parts that a state can hide or rename.
inline constexpr const char *kRequirementsHeading = "Requirements";
inline constexpr const char *kRequirementsDetailsLabel = "Requirements details";
inline constexpr const char *kCheckAgainTitle = "Check Again";
inline constexpr const char *kRulesSetupLabel = "Rules setup";
inline constexpr const char *kRulesSetupHintLabel = "Rules setup hint";
inline constexpr const char *kBrowseTitle = "Browse…";
inline constexpr const char *kNoTintTitle = "No tint";
inline constexpr const char *kPrefsInfoLabel = "Component details";
inline constexpr const char *kPrefsBusyLabel = "Test CLI running";

// --- texts that change ---

enum class PrefsTone : std::uint8_t {
    Plain,      // the text colour
    Secondary,  // a hint's
    Good,       // green
    Warning,    // orange
    Error,      // red
};

struct PrefsRun {
    std::string words;
    PrefsTone tone = PrefsTone::Secondary;
    bool operator==(const PrefsRun &) const = default;
};
struct PrefsWords {
    std::vector<PrefsRun> runs;
    bool wholePaths = false;  // no line may break inside a path

    PrefsWords() = default;
    PrefsWords(std::string words, PrefsTone tone = PrefsTone::Secondary) : runs{{std::move(words), tone}} {}
    std::string all() const;
    bool operator==(const PrefsWords &) const = default;
};

// `stored` as a label or a field shows it: without a byte order mark, and
// nothing at all when it is not UTF-8.
std::string shownText(std::string_view stored);

// What the disk said about the three paths in the fields.
struct PathChecks {
    PathCheck cli = PathCheck::Empty;
    bool script = false;     // a .ts CLI
    PathCheck bun = PathCheck::Empty;
    std::string autoBun;     // findBun over the default folders; "" when none
    PathCheck rules = PathCheck::Empty;
    bool bundled = false;    // the component's own CLI is there
};

// The hints under the fields of cards 1 and 2.
struct PathNotes {
    PrefsWords bundled, cli, bun, rules;
    std::string bunPrompt;
};
PathNotes pathNotes(const PathChecks &checks, const std::string &bundledVersion, bool useBundled, path::Style style);

// A line of a list to mark: bytes of its text.
struct PrefsMark {
    text::Match range;
    PrefsTone tone = PrefsTone::Warning;
};
struct PrefsListNote {
    PrefsWords note;
    std::vector<PrefsMark> marks;
};

// At most this many lines are listed under a box.
inline constexpr std::size_t kMaxListedProblems = 6;

PrefsListNote watchedFoldersNote(std::string_view typed, path::Style style);

// One share links line and its flag (B11).
struct ShareLinkFlag {
    std::size_t line = 0;  // FolderLine::line
    std::string typed;     // trimmed
    std::string flag;
    // Secondary: the loader uses the link; Warning: it does not (or the line
    // repeats an earlier one); Error: not a usable path.
    PrefsTone tone = PrefsTone::Secondary;
};
// `typed` are the lines that the flags were made from.
PrefsListNote shareLinksNote(std::string_view typed, const std::vector<ShareLinkFlag> &flags);

struct RequirementsState {
    std::string summary;
    PrefsTone tone = PrefsTone::Secondary;
    std::string details;    // a line per missing program
    bool button = false;    // Check Again shows
    bool enabled = true;
    bool operator==(const RequirementsState &) const = default;
};
RequirementsState requirementsNotRun(const std::string &why);
RequirementsState requirementsRunning();
RequirementsState requirementsFound(const std::vector<DoctorFinding> &findings);
RequirementsState requirementsFailed(const std::string &error);

// Card 2's setup section as it shows.
struct RulesSection {
    bool shown = false;
    std::string words;
    std::string hint;
    std::string button;       // its title; "": hidden
    std::string buttonLabel;
    std::string buttonTip;
};
RulesSection rulesSection(const RulesCardState &state, path::Style style);

struct PrefsStatusValues {
    PrefsWords state, cliVersion, releases, lastError;
};
PrefsStatusValues prefsStatusValues(const LoaderStatus &status);

struct PrefsIncomeRow {
    std::string name, path, state;
    PrefsTone pathTone = PrefsTone::Plain, stateTone = PrefsTone::Secondary;
};
std::vector<PrefsIncomeRow> prefsIncomeRows(const IncomeDisplay &income);

// What an open panel asks for.
struct PrefsChooser {
    bool folder = false;  // a folder, none can be made; else a file
    std::string message;
    std::string start;    // the folder it opens in; "": its own
};
// For CliPath, BunPath and RulesFolder with `typed` in the field.
PrefsChooser prefsChooser(PrefsPart part, std::string_view typed, const std::string &home, path::Style style);

// --- the disk ---

// Run off the main thread: a folder may be on a share. Links are followed,
// but for `exists`.
struct PrefsDisk {
    CliFiles files;
    std::function<PathCheck(const std::string &path)> checkExecutable;  // a file that can be run
    std::function<PathCheck(const std::string &path)> checkReadable;    // a file that can be read
    std::function<PathCheck(const std::string &path)> checkFolder;
    std::function<bool(const std::string &path)> exists;  // any entry, a link too
    std::function<std::vector<MountEntry>()> mounts;
    LinkReader readLink;
};

struct PathFields {
    std::string cli, bun, rules;  // trimmed
};
PathChecks pathChecks(const PathFields &fields, const std::string &bundledCli,
                      const std::vector<std::string> &environment, const PrefsDisk &disk, path::Style style);

// What card 2's setup section needs, for the saved rules folder: income.yaml
// while no CLI is chosen, and both maps.
struct SetupProbes {
    std::string rulesDir;  // what they were made for
    bool bundledPresent = true;
    FileProbe rulesFound = FileProbe::Unknown;
    MapsPresence maps;
};
SetupProbes setupProbes(const std::string &rulesDir, bool cliChosen, const std::string &bundledCli,
                        const PrefsDisk &disk, path::Style style);

// Reads the links as the loader does (readShareLink: the mount table first,
// nothing inside a network volume) and says what its table makes of each.
// In the Windows style nothing is read, as readShareLink knows no such paths:
// each usable line is flagged as not supported.
std::vector<ShareLinkFlag> shareLinkFlags(std::string_view typed, const PrefsDisk &disk, path::Style style);

JL_COMPONENT_END
