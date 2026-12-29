//
//  IntakePrefsRows.cpp
//  foo_jl_intake
//

#include "intake/IntakePrefsRows.h"

#include <algorithm>
#include <utility>

#include "intake/IntakeCliSource.h"
#include "intake/IntakePrefsLayout.h"
#include "intake/IntakeSemver.h"
#include "intake/IntakeSettings.h"
#include "intake/IntakeTint.h"

JL_COMPONENT_BEGIN(intake)

namespace {

using Kind = PrefsItem::Kind;

constexpr const char *kWatchedFoldersHint =
    "One absolute path per line, added to the income folders and the folders of known releases, which are always "
    "watched.";
// A flag can only say what the link is: whether foobar2000's items spell it
// the same way, letter case included, is not checked, hence the second
// sentence.
constexpr const char *kShareLinksHint =
    "Symlinks to the music share, one per line. Spell each link as foobar2000's items do, letter case included. "
    "Their rows match the share's releases while the link points at a mounted share.";

PrefsItem item(Kind kind, PrefsPart part, std::string label, std::string hint = {}) {
    PrefsItem i;
    i.kind = kind;
    i.part = part;
    i.row.label = std::move(label);
    i.row.help = std::move(hint);
    i.row.spokenName = i.row.label;
    return i;
}

PrefsItem toggle(PrefsPart part, const char *key, std::int64_t fallback, std::string label, std::string hint) {
    PrefsItem i = item(Kind::Toggle, part, std::move(label), std::move(hint));
    i.row.kind = SettingRow::Kind::Toggle;
    i.row.key = config::storedKey(key);
    i.row.fallback = static_cast<double>(fallback);
    return i;
}

PrefsItem typedItem(Kind kind, PrefsPart part, const char *key, std::string label, std::string spokenName) {
    PrefsItem i = item(kind, part, std::move(label));
    i.row.kind = SettingRow::Kind::Text;
    i.row.key = config::storedKey(key);
    i.row.spokenName = std::move(spokenName);
    return i;
}

PrefsItem pathItem(PrefsPart part, const char *key, std::string label, std::string spokenName, std::string prompt,
                   std::string browseLabel) {
    PrefsItem i = typedItem(Kind::Path, part, key, std::move(label), std::move(spokenName));
    i.row.prompt = std::move(prompt);
    i.buttons = {{part, kBrowseTitle, std::move(browseLabel)}};
    return i;
}

PrefsItem value(PrefsPart part, const std::string &name) {
    PrefsItem i = item(Kind::Value, part, name + ":");
    i.row.spokenName = name;
    return i;
}

PrefsTone toneOf(StatusTone tone) {
    switch (tone) {
        case StatusTone::Good: return PrefsTone::Good;
        case StatusTone::Warning: return PrefsTone::Warning;
        case StatusTone::Error: return PrefsTone::Error;
        case StatusTone::Neutral: break;
    }
    return PrefsTone::Secondary;
}

// Where each line is, split as parseFolderLines does ("\r\n", "\n" and a
// lone "\r" each end one), so that FolderLine::line counts them.
std::vector<text::Match> lineRanges(std::string_view typed) {
    std::vector<text::Match> out;
    std::size_t start = 0;
    for (std::size_t i = 0; i < typed.size(); i++) {
        if (typed[i] != '\n' && typed[i] != '\r') continue;
        out.push_back({start, i - start});
        if (typed[i] == '\r' && i + 1 < typed.size() && typed[i + 1] == '\n') i++;
        start = i + 1;
    }
    out.push_back({start, typed.size() - start});
    return out;
}

// Collects the lines of a note, at most kMaxListedProblems, and the marks.
class Listing {
public:
    Listing(std::string_view typed, PrefsWords before) : ranges_(lineRanges(typed)) { out_.note = std::move(before); }

    void add(std::size_t line, const std::string &typed, const std::string &flag, PrefsTone tone) {
        if (tone != PrefsTone::Secondary && line >= 1 && line <= ranges_.size() && ranges_[line - 1].length > 0) {
            out_.marks.push_back({ranges_[line - 1], tone});
        }
        if (++count_ > kMaxListedProblems) return;
        run("Line " + std::to_string(line) + " (" + shownText(typed) + "): " + shownText(flag), tone);
    }
    PrefsListNote finish() {
        if (count_ > kMaxListedProblems) {
            run("… and " + std::to_string(count_ - kMaxListedProblems) + " more", PrefsTone::Secondary);
        }
        return std::move(out_);
    }
    bool empty() const { return count_ == 0; }

private:
    void run(std::string words, PrefsTone tone) {
        out_.note.runs.push_back({(out_.note.runs.empty() ? "" : "\n") + std::move(words), tone});
    }
    std::vector<text::Match> ranges_;
    PrefsListNote out_;
    std::size_t count_ = 0;
};

}  // namespace

// --- the page ---

const PrefsItem *PrefsPage::find(PrefsPart part) const {
    for (const PrefsCard &card : cards) {
        for (const PrefsItem &i : card.items) {
            if (i.part == part) return &i;
        }
    }
    return nullptr;
}

PrefsPage prefsPage(int defaultLogLevel, path::Style style) {
    using prefs_layout::kButtonsGap;
    using prefs_layout::kRowGap;
    const bool windows = style == path::Style::Windows;
    PrefsPage page;
    page.title = "Intake";
    page.intro = "Tints SimPlaylist rows by music intake status. Changes apply at once.";

    PrefsCard tool{"Command-line tool", {}};
    tool.items.push_back(toggle(PrefsPart::UseBundled, config::kUseBundledCli, 0, kUseBundledCliTitle, ""));
    tool.items.push_back(item(Kind::Requirements, PrefsPart::Requirements, kRequirementsHeading));
    tool.items.back().buttons = {{PrefsPart::Requirements, kCheckAgainTitle, kCheckRequirementsButtonLabel}};
    tool.items.push_back(item(Kind::Disclosure, PrefsPart::OwnCli, kOwnCliTitle));
    tool.items.push_back(pathItem(PrefsPart::CliPath, config::kCliPath, "CLI path", "Intake CLI path",
                                  "Absolute path of the intake CLI (or its cli.ts)", "Choose the intake CLI"));
    tool.items.back().inside = true;
    tool.items.back().gap = kRowGap;
    tool.items.push_back(
        pathItem(PrefsPart::BunPath, config::kBunPath, "bun", "bun path", "Automatic", "Choose bun"));
    tool.items.back().inside = true;

    PrefsCard rules{"Rules", {}};
    rules.items.push_back(pathItem(PrefsPart::RulesFolder, config::kRulesDir, "Rules folder", "Rules folder",
                                   "The CLI's own configuration", "Choose the rules folder"));
    rules.items.push_back(item(Kind::RulesSetup, PrefsPart::RulesSetup, kRulesSetupLabel));

    PrefsCard status{"Status", {}};
    status.items = {value(PrefsPart::State, "State"), value(PrefsPart::CliVersion, "CLI version"),
                    value(PrefsPart::Releases, "Releases"), value(PrefsPart::LastError, "Last error")};
    status.items.back().gap = kButtonsGap;
    status.items.push_back(item(Kind::Buttons, PrefsPart::TestCli, ""));
    status.items.back().buttons = {{PrefsPart::TestCli, "Test CLI", "Test CLI: run intake version"},
                                   {PrefsPart::Reload, "Reload now", "Reload now"}};
    status.items.back().spinner = true;
    status.items.push_back(item(Kind::Note, PrefsPart::Result, ""));
    status.items.back().row.spokenName = "Test CLI result";
    status.items.back().result = true;

    PrefsCard watched{"Watched folders", {}};
    watched.items.push_back(typedItem(Kind::List, PrefsPart::WatchedFolders, config::kWatchFolders, "",
                                      "Watched folders, one absolute path per line"));

    PrefsCard links{"Share links", {}};
    links.items.push_back(typedItem(Kind::List, PrefsPart::ShareLinks, config::kShareLinks, "",
                                    "Share links, one absolute symlink path per line"));
    links.items.back().row.help = kShareLinksHint;  // the flags follow once the links are read

    PrefsCard colours{"Row colours", {}};
    for (std::size_t slot = 0; slot < kTintSlotCount; slot++) {
        const std::string label = tintLabel(kTintSlots[slot]);
        PrefsItem i = item(Kind::Tint, PrefsPart::Tint, label + ":");
        i.slot = slot;
        i.row.spokenName = label + " row colour";
        i.buttons = {{PrefsPart::Tint, kNoTintTitle, "No tint for " + label + " rows"}};
        colours.items.push_back(std::move(i));
    }
    colours.items.back().gap = kButtonsGap;
    colours.items.push_back(item(Kind::Buttons, PrefsPart::ResetColours, ""));
    colours.items.back().buttons = {
        {PrefsPart::ResetColours, "Reset colours", "Reset the row colours to the defaults"}};
    colours.items.back().atEnd = true;
    colours.items.push_back(
        item(Kind::Note, PrefsPart::None, "",
             "Row backgrounds, with opacity. Icons that take a colour use it at full opacity; on a tint of 60% "
             "opacity or more they use the text colour. No tint: normal background, normal icon colour."));

    PrefsCard behaviour{"Behaviour", {}};
    behaviour.items.push_back(item(Kind::Subsection, PrefsPart::None, "Confirmations"));
    behaviour.items.push_back(
        toggle(PrefsPart::ConfirmGc, config::kConfirmGc, kConfirmSettingDefault, "Ask before Delete local copy",
               "Lists the local files and offers Swap, then delete. Off: the local copy is deleted at once."));
    behaviour.items.push_back(
        toggle(PrefsPart::ConfirmReject, config::kConfirmReject, kConfirmSettingDefault, "Ask before Reject",
               "Lists the albums and asks for an optional reason. Off: Reject runs at once, without a reason."));
    behaviour.items.push_back(item(Kind::Note, PrefsPart::None, "",
                                   "Execute placement always asks: it lists what it will place."));
    behaviour.items.back().gap = kRowGap;
    behaviour.items.push_back(item(Kind::Subsection, PrefsPart::None, "Logging"));
    PrefsItem level = item(Kind::Choice, PrefsPart::LogLevel, "Log level",
                           "Messages appear in View > Console with an [intake] prefix.");
    level.row.kind = SettingRow::Kind::Choice;
    level.row.key = config::storedKey(config::kLogLevel);
    level.row.fallback = defaultLogLevel;
    level.row.choices = {{0, "Error"}, {1, "Info"}, {2, "Debug"}};
    // A number past either end shows as that end, not as the first choice.
    level.row.read = [key = level.row.key, defaultLogLevel](SettingsStore &s) {
        return static_cast<double>(std::clamp<std::int64_t>(s.getInt(key, defaultLogLevel), 0, 2));
    };
    behaviour.items.push_back(std::move(level));

    PrefsCard income{"Income folders", {}};
    income.items.push_back(toggle(PrefsPart::AutoScan, config::kAutoScan, kAutoScanSettingDefault,
                                  "Scan income folders automatically",
                                  std::string("Runs intake scan on an income folder 60 s after new files stop "
                                              "arriving there. Folders on this ") +
                                      (windows ? "computer" : "Mac") + " are also scanned once at startup."));
    income.items.push_back(item(Kind::Table, PrefsPart::IncomeTable, "Income folders"));
    income.items.push_back(item(Kind::Note, PrefsPart::IncomeNote, ""));

    page.cards = {std::move(tool),  std::move(rules),   std::move(status),    std::move(watched),
                  std::move(links), std::move(colours), std::move(behaviour), std::move(income)};
    return page;
}

// --- texts that change ---

std::string PrefsWords::all() const {
    std::string out;
    for (const PrefsRun &run : runs) out += run.words;
    return out;
}

std::string shownText(std::string_view stored) {
    return text::decodeLikeNSString(stored).value_or(std::string());
}

static bool isOlder(const std::string &version, const std::string &than) {
    SemVer v, t;
    return parseSemver(version, v) && parseSemver(than, t) && !semverAtLeast(version, t.major, t.minor, t.patch);
}

PathNotes pathNotes(const PathChecks &h, const std::string &bundledVersion, const std::string &ownVersion, bool useBundled,
                    path::Style style) {
    PathNotes n;
    const bool bunAvailable = h.bun == PathCheck::Ok || (h.bun == PathCheck::Empty && !h.autoBun.empty());

    if (!h.bundled) {
        n.bundled = {"Missing from this copy of Intake: reinstall it.",
                     useBundled && h.cli == PathCheck::Empty ? PrefsTone::Error : PrefsTone::Warning};
    } else {
        std::string words = "Bundled CLI";
        if (!bundledVersion.empty()) words += " " + shownText(bundledVersion);
        words += ".";
        PrefsTone tone = PrefsTone::Secondary;
        if (h.cli != PathCheck::Empty && isOlder(ownVersion, bundledVersion)) {
            words += " Not used: a CLI path is set below, and that CLI is older (" + ownVersion + ").";
            tone = PrefsTone::Warning;
        } else if (h.cli != PathCheck::Empty) {
            words += " Not used: a CLI path is set below.";
        } else if (!useBundled) {
            words += " Not turned on: nothing runs and no row is tinted.";
        }
        n.bundled = {words, tone};
    }

    if (h.cli == PathCheck::Empty) {
        n.cli = {"Leave empty to use the CLI that comes with Intake."};
    } else if (h.cli != PathCheck::Ok) {
        n.cli = {std::string("Cannot run: ") + pathCheckText(h.cli) + ".", PrefsTone::Error};
    } else if (h.script && !bunAvailable) {
        n.cli = {"A .ts script runs through bun, and bun was not found.", PrefsTone::Warning};
    } else {
        n.cli = {h.script ? "A .ts script: runs through bun." : "An executable file."};
    }

    n.bunPrompt = "Automatic: " + (h.autoBun.empty() ? "not found" : shownText(h.autoBun));
    if (h.bun == PathCheck::Empty) {
        // The folders of defaultBunSearchDirs.
        n.bun = {style == path::Style::Windows ? "Empty: looks in %USERPROFILE%\\.bun\\bin."
                                               : "Empty: looks in ~/.bun/bin, /opt/homebrew/bin and /usr/local/bin."};
        n.bun.wholePaths = true;
    } else if (h.bun == PathCheck::Ok) {
        n.bun = {"An executable file."};
    } else {
        n.bun = {std::string("Cannot run: ") + pathCheckText(h.bun) +
                     (h.script ? "; the .ts CLI needs it." : "; ignored, this CLI does not need bun."),
                 h.script ? PrefsTone::Error : PrefsTone::Warning};
    }

    if (h.rules == PathCheck::Empty) {
        n.rules = {"Empty: the CLI uses its own rules setting."};
    } else if (h.rules == PathCheck::Ok) {
        n.rules = {"The CLI reads its rules from this folder."};
    } else {
        n.rules = {std::string("Not usable: ") + pathCheckText(h.rules) + ".", PrefsTone::Error};
    }
    return n;
}

PrefsListNote watchedFoldersNote(std::string_view typed, path::Style style) {
    Listing listing(typed, {});
    for (const FolderLine &line : parseFolderLines(typed, style)) {
        if (line.problem == FolderLineProblem::None) continue;
        // Red for an ignored line, orange for a warning.
        listing.add(line.line, line.text, folderLineProblemText(line.problem),
                    line.problem == FolderLineProblem::NotAbsolute ? PrefsTone::Error : PrefsTone::Warning);
    }
    if (listing.empty()) return {{kWatchedFoldersHint}, {}};
    return listing.finish();
}

PrefsListNote shareLinksNote(std::string_view typed, const std::vector<ShareLinkFlag> &flags) {
    Listing listing(typed, {kShareLinksHint});
    for (const ShareLinkFlag &f : flags) listing.add(f.line, f.typed, f.flag, f.tone);
    return listing.finish();
}

RequirementsState requirementsNotRun(const std::string &why) {
    return {.summary = shownText(why)};
}

RequirementsState requirementsRunning() {
    return {.summary = kDoctorRunningText, .button = true, .enabled = false};
}

RequirementsState requirementsFound(const std::vector<DoctorFinding> &findings) {
    std::vector<std::string> details;
    for (const DoctorFinding &f : doctorProblems(findings)) details.push_back(shownText(f.detail));
    return {.summary = shownText(doctorSummaryLine(findings)),
            .tone = details.empty() ? PrefsTone::Secondary : PrefsTone::Warning,
            .details = text::join(details, "\n"),
            .button = true};
}

RequirementsState requirementsFailed(const std::string &error) {
    return {.summary = shownText(doctorFailedCardText(error)), .tone = PrefsTone::Error, .button = true};
}

RulesSection rulesSection(const RulesCardState &state, path::Style style) {
    RulesSection s;
    if (state.kind == RulesCardKind::Hidden) return s;
    s.shown = true;
    s.words = shownText(state.text);
    s.hint = shownText(state.hint);
    s.button = rulesButtonTitle(state.button, style);
    s.buttonLabel = rulesButtonLabel(state.button, style);
    if (state.button == RulesCardButton::ShowInFinder) s.buttonTip = shownText(state.revealPath);
    return s;
}

PrefsStatusValues prefsStatusValues(const LoaderStatus &status) {
    const StatusDisplay d = statusDisplay(status);
    PrefsStatusValues v;
    v.state = {shownText(d.state), d.tone == StatusTone::Neutral ? PrefsTone::Plain : toneOf(d.tone)};
    v.cliVersion = {shownText(d.cliVersion), PrefsTone::Plain};
    v.releases = {shownText(d.roots), PrefsTone::Plain};
    v.lastError = {shownText(d.lastError), status.error.empty() ? PrefsTone::Plain : toneOf(d.tone)};
    return v;
}

std::vector<PrefsIncomeRow> prefsIncomeRows(const IncomeDisplay &income) {
    std::vector<PrefsIncomeRow> out;
    for (const IncomeDisplayRow &row : income.rows) {
        PrefsIncomeRow r;
        r.name = shownText(row.name);
        r.path = shownText(row.path);
        r.state = income.fromCli ? (row.exists ? "Found" : "Missing") : "Has releases";
        if (!row.exists) {
            r.pathTone = PrefsTone::Secondary;
            r.stateTone = PrefsTone::Warning;
        }
        out.push_back(std::move(r));
    }
    return out;
}

PrefsChooser prefsChooser(PrefsPart part, std::string_view typed, const std::string &home, path::Style style) {
    const std::string current(text::trim(typed));
    PrefsChooser c;
    if (part == PrefsPart::RulesFolder) {
        c.folder = true;
        c.message = "Choose the folder that holds the intake rules.";
        c.start = current.empty() ? home : current;
        return c;
    }
    const bool bun = part == PrefsPart::BunPath;
    c.message = bun ? "Choose the bun executable."
                    : "Choose the intake CLI: an executable, or a .ts script that runs through bun.";
    if (!current.empty()) {
        c.start = path::parent(current, style);
    } else {
        c.start = bun ? path::join(path::join(home, ".bun", style), "bin", style) : home;
    }
    return c;
}

// --- the disk ---

PathChecks pathChecks(const PathFields &fields, const std::string &bundledCli,
                      const std::vector<std::string> &environment, const PrefsDisk &disk, path::Style style) {
    PathChecks h;
    h.bundled = disk.files.isReadable(bundledCli);
    h.script = isScriptCliPath(fields.cli);
    // bun reads a script, so that one needs no execute permission.
    h.cli = fields.cli.empty() ? PathCheck::Empty
            : h.script         ? disk.checkReadable(fields.cli)
                               : disk.checkExecutable(fields.cli);
    h.bun = fields.bun.empty() ? PathCheck::Empty : disk.checkExecutable(fields.bun);
    h.autoBun = findBun(defaultBunSearchDirs(environment, style), disk.files, style);
    h.rules = fields.rules.empty() ? PathCheck::Empty : disk.checkFolder(fields.rules);
    return h;
}

SetupProbes setupProbes(const std::string &rulesDir, bool cliChosen, const std::string &bundledCli,
                        const PrefsDisk &disk, path::Style style) {
    SetupProbes p;
    p.rulesDir = rulesDir;
    p.bundledPresent = disk.files.isReadable(bundledCli);
    if (rulesDir.empty()) return p;
    const auto holds = [&](const char *name) { return disk.exists(path::join(rulesDir, name, style)); };
    if (!cliChosen) p.rulesFound = holds("income.yaml") ? FileProbe::Present : FileProbe::Missing;
    p.maps.genre = holds("genre-map.yaml");
    p.maps.label = holds("label-map.yaml");
    p.maps.known = true;
    return p;
}

std::vector<ShareLinkFlag> shareLinkFlags(std::string_view typed, const PrefsDisk &disk, path::Style style) {
    std::vector<ShareLinkFlag> out;
    const std::vector<FolderLine> lines = parseFolderLines(typed, style);
    if (lines.empty()) return out;
    const std::vector<MountEntry> mounts = disk.mounts();
    for (const FolderLine &line : lines) {
        ShareLinkFlag f{line.line, line.text, folderLineProblemText(line.problem), PrefsTone::Error};
        switch (line.problem) {
            case FolderLineProblem::NotAbsolute: break;
            // parseShareLinks drops it (every path lies under "/").
            case FolderLineProblem::Root: f.flag = "the root folder (ignored)"; break;
            case FolderLineProblem::Duplicate: f.tone = PrefsTone::Warning; break;
            case FolderLineProblem::None: {
                const ShareLinkSummary summary =
                    summarizeShareLink(readShareLink(line.text, mounts, disk.readLink, style), mounts, style);
                f.flag = summary.text;
                f.tone = summary.used ? PrefsTone::Secondary : PrefsTone::Warning;
                break;
            }
        }
        out.push_back(std::move(f));
    }
    return out;
}

JL_COMPONENT_END
