//
//  ShellTrialCard.h
//  foo_simplaylist_mac
//
//  What Preferences' Try JL Shell card says and offers (p9-design P9-10, P9-D20, corrections N7, N8, N17): its switch
//  row for each mode of the trial (ShellTrial.h), the note this page's own last action leaves, the (?) text, the way back
//  by hand with the profile folder's paths, and the texts of the confirmations and refusals. The words are
//  core/simplaylist/PrefsText.h's; this fills in their placeholders and picks them.
//
//  The row, by mode:
//    Ready, OwnLayout   "JL Shell <version> is installed. Switching saves your current layout first." [Switch], only when
//                       jl_shell resolves; otherwise no row, as the install gate above it covers that (N7: OwnLayout reads
//                       as Ready, with no note).
//    AlreadyShell       the window already uses JL Shell, changed in View › Layout › Edit Layout…; no button.
//    InShell            using JL Shell since <date, time>, the previous layout saved; "JL Shell isn't loaded" when
//                       jl_shell doesn't resolve; the way back by hand (N8): copy the saved copy over UI-Layout.txt, or,
//                       when there was none before the switch (existed=0), delete it, as Back does; then delete
//                       state.txt (N17). [Back] [Show Saved Layout in Finder].
//    InShellEdited      as InShell, plus the note that going back keeps the edited version, or, with no UI-Layout.txt
//                       (N7), that it was removed and there's nothing to keep.
//    LayoutChanged      "Your layout changed since the last trial", what each button keeps (N17). [Switch] when jl_shell
//                       resolves, [Back], [Show Saved Layout in Finder].
//    BackupDamaged      the saved layout doesn't match its checksum; [Show in Finder].
//    Error              the layout file can't be read, and why; no button.
//  After this page's own switch or restore, its note comes first: main_restart() returned false (P9-D19, N14: the
//  fallback text shows only then), or the restore couldn't remove state.txt (N17, RecordNotRemoved), with [Restart
//  foobar2000] still offered. After a restore only that note shows: the layout is back and only the restart is left.
//  A switch from the install's restart question (P17) leaves the same note as the card's own.
//
//  The install's restart question (P17) offers the switch too where the row would, also while JL Shell only waits for
//  that restart (shellSwitchOfferedWithRestart), with the way back by hand (shellSetSwitchRestartText).
//
//  Pure C++: no SDK, no Foundation. Tested by Tests/ShellTrialTests.cpp.
//

#pragma once

#include "simplaylist/HelpMarkup.h"
#include "simplaylist/PrefsText.h"
#include "CoreNames.h"
#include "ShellTrial.h"
#include "ShellTrialFiles.h"

#include <cstdint>
#include <initializer_list>
#include <string>
#include <utility>
#include <vector>

namespace simplaylist {

// The outcome of this page's last action that the card keeps showing until the page closes.
enum class ShellCardNotice : uint8_t {
    None,
    SwitchedRestartFailed,  // the switch is done; main_restart() returned false
    RestoredRestartFailed,  // the restore is done; main_restart() returned false
    RecordNotRemoved,       // the restore put the layout back, but state.txt couldn't be removed (noticeReason says why)
};

enum class ShellCardButton : uint8_t {
    Switch,     // Switch to JL Shell…
    Back,       // Back to My Layout…
    ShowSaved,  // Show Saved Layout in Finder
    ShowFolder, // Show in Finder (BackupDamaged: the saved copy, or its folder)
    Restart,    // Restart foobar2000 (after RecordNotRemoved)
};

// How a line reads: Status the row's main sentence; Note a hint; Warning in orange; Path the way back by hand, which the
// user may want to select and copy.
enum class ShellCardLineKind : uint8_t { Status, Note, Warning, Path };

struct ShellCardLine {
    ShellCardLineKind kind = ShellCardLineKind::Status;
    std::string text;

    bool operator==(const ShellCardLine &other) const { return kind == other.kind && text == other.text; }
};

// What the card goes by. Integration fills it from the files (ShellTrialFiles' facts), the shell's services and this
// page's last action; the probe may set it directly.
struct ShellCardInputs {
    ShellTrialMode mode = ShellTrialMode::Ready;
    bool shellResolves = false;
    std::string shellVersion;  // the loaded shell's version, "" when unknown (N14)
    std::string switchedAt;    // the record's time as the app shows it, "" with no record
    bool hasRecord = false;    // state.txt decoded (ShellTrialFacts' record): the (?) then follows it, in every mode but
                               // LayoutChanged (shellWayBackCopies)
    bool savedExisted = true;  // the record's existed: false when there was no UI-Layout.txt before the switch
    bool layoutPresent = true; // UI-Layout.txt is there now (ShellTrialFacts' layout isn't Absent): what a switch from
                               // now records as existed, and InShellEdited's two cases apart
    std::string layoutReason;  // Error: why the layout can't be read
    std::string profile;       // the profile folder as the app shows it, "" when the profile isn't a local folder
    ShellCardNotice notice = ShellCardNotice::None;
    std::string noticeReason;  // RecordNotRemoved: why state.txt is still there
};

// The row under the intro and the gate: its lines from the top, then its buttons in order. No line and no button: no row.
struct ShellCardRow {
    std::vector<ShellCardLine> lines;
    std::vector<ShellCardButton> buttons;

    bool empty() const { return lines.empty() && buttons.empty(); }
};

namespace shell_card_detail {

// text with every {name} of the pairs replaced by its value.
inline std::string fill(const char *text, std::initializer_list<std::pair<const char *, std::string>> values) {
    std::string out = text;
    for (const auto &[name, value] : values) {
        const std::string key = name;
        size_t at = 0;
        while ((at = out.find(key, at)) != std::string::npos) {
            out.replace(at, key.size(), value);
            at += value.size();
        }
    }
    return out;
}

}  // namespace shell_card_detail

// N8 and N17: quit, copy the saved copy over UI-Layout.txt, then delete state.txt, with the profile folder's paths; with
// no local profile folder, the files named inside it. When there was no UI-Layout.txt before the switch (savedExisted
// false), UI-Layout.txt is deleted instead, as restoreLayout does then: the saved copy holds nothing to copy.
inline std::string shellManualRestoreText(const std::string &profile, bool savedExisted) {
    using shell_card_detail::fill;
    const std::string folder = ShellTrialFiles::kFolderName;
    const std::string saved = folder + "/" + ShellTrialFiles::kSavedName;
    const std::string state = folder + "/" + ShellTrialFiles::kStateName;
    const std::string layout = ShellTrialFiles::kLayoutName;
    if (profile.empty()) {
        return fill(savedExisted ? prefs_text::kShellManualRestoreInProfile : prefs_text::kShellManualRestoreNoFileInProfile,
                    {{"{saved}", saved}, {"{layout}", layout}, {"{state}", state}});
    }
    const std::string base = profile.back() == '/' ? profile : profile + "/";
    return fill(savedExisted ? prefs_text::kShellManualRestore : prefs_text::kShellManualRestoreNoFile,
                {{"{saved}", base + saved}, {"{layout}", base + layout}, {"{state}", base + state}});
}

// Whether the card's way back by hand copies the saved copy back (true) or deletes UI-Layout.txt (false). LayoutChanged
// offers Switch, and its Switch sheet gives the way back after the switch it starts, so its (?) gives the same: a
// switch from now, which records whether UI-Layout.txt is there, whatever the record says. The user is on their own
// classic layout there, and a record's existed=0 followed by hand would delete it (P9-L3). Otherwise, whenever a record
// decoded, its existed says: in BackupDamaged and Error, where no switch can run, and in OwnLayout, which
// shellTrialMode reads only when UI-Layout.txt is there exactly as the record's existed says, so its (?) and its Switch
// sheet agree. InShell and InShellEdited come only from a record, and their row's way back goes by existed, so the (?)
// does there whatever hasRecord says. With no record the text is about a switch from now.
inline bool shellWayBackCopies(const ShellCardInputs &in) {
    if (in.mode == ShellTrialMode::LayoutChanged) return in.layoutPresent;
    if (in.hasRecord || in.mode == ShellTrialMode::InShell || in.mode == ShellTrialMode::InShellEdited) {
        return in.savedExisted;
    }
    return in.layoutPresent;
}

// The (?) text, in core/simplaylist/HelpMarkup.h's markup: what the card does, then the way back by hand (savedExisted:
// shellWayBackCopies), escaped (P11-1), so the profile folder's paths show as they are whatever they hold.
inline std::string shellTrialHelpText(const std::string &profile, bool savedExisted) {
    return std::string(prefs_text::kTryShellHelp) + "\n\n" +
           help_markup::escape(shellManualRestoreText(profile, savedExisted));
}

// The Switch confirmation's text, the way back by hand after it (N8). layoutPresent: whether UI-Layout.txt is there now,
// which the switch records as existed.
inline std::string shellSwitchConfirmText(const std::string &profile, bool layoutPresent) {
    return std::string(prefs_text::kSwitchConfirmText) + "\n\n" + shellManualRestoreText(profile, layoutPresent);
}

// Whether the install's restart question also offers the switch (P17, D440 amending N8): where the card's row offers
// Switch (a mode a switch may start from), once JL Shell resolves, or with this restart, as it waits for one
// (shellWaiting: among the members installed and not loaded yet, this run's or an earlier one's). Not for a shell
// foobar2000 did not load after the last install's restart (shellNotLoadedBefore, captured when the run started): its
// reinstall gets a plain restart first. The design's switch waited for jl_shell to resolve; the user asked for one
// restart, and a shell that then fails to load meets the case N8 already covers: the resume note reopens the page with
// the InShell row, Back and the way back by hand.
inline bool shellSwitchOfferedWithRestart(ShellTrialMode mode, bool shellResolves, bool shellWaiting,
                                          bool shellNotLoadedBefore) {
    if (!shellTrialCanSwitch(mode)) return false;
    return shellResolves || (shellWaiting && !shellNotLoadedBefore);
}

// That question's text, the way back by hand after it, exactly as the card's Switch sheet gives it (N8, R9).
// layoutPresent: whether UI-Layout.txt is there now, which the switch records as existed.
inline std::string shellSetSwitchRestartText(const std::string &profile, bool layoutPresent) {
    return std::string(prefs_text::kShellSetSwitchQuestion) + "\n\n" + shellManualRestoreText(profile, layoutPresent);
}

// The Back confirmation's text: what goes back (the layout saved on the record's date, or no file when there was none),
// then what is kept first, for InShellEdited (the edited shell layout, or nothing when UI-Layout.txt is missing, N7) and
// LayoutChanged.
inline std::string shellBackConfirmText(ShellTrialMode mode, const std::string &switchedAt, bool savedExisted,
                                        bool layoutPresent) {
    using shell_card_detail::fill;
    std::string text = !savedExisted         ? std::string(prefs_text::kBackConfirmTextNoFile)
                       : switchedAt.empty() ? std::string(prefs_text::kBackConfirmTextNoDate)
                                            : fill(prefs_text::kBackConfirmText, {{"{date}", switchedAt}});
    if (mode == ShellTrialMode::InShellEdited) {
        text += std::string(" ") + (layoutPresent ? prefs_text::kBackConfirmEdited : prefs_text::kBackConfirmMissing);
    }
    if (mode == ShellTrialMode::LayoutChanged) text += std::string(" ") + prefs_text::kBackConfirmChanged;
    return text;
}

// A switch or a restore that didn't end Done: the refusal when UI-Layout.txt wasn't touched, otherwise that it was
// written but couldn't be checked, so the card is what to go by.
inline std::string shellSwitchFailureText(const std::string &reason, bool layoutChanged) {
    return shell_card_detail::fill(layoutChanged ? prefs_text::kSwitchUnconfirmed : prefs_text::kSwitchRefused,
                                   {{"{reason}", reason}});
}
inline std::string shellBackFailureText(const std::string &reason, bool layoutChanged) {
    return shell_card_detail::fill(layoutChanged ? prefs_text::kBackUnconfirmed : prefs_text::kBackRefused,
                                   {{"{reason}", reason}});
}

inline ShellCardRow shellCardRow(const ShellCardInputs &in) {
    using shell_card_detail::fill;
    using Kind = ShellCardLineKind;
    ShellCardRow row;
    auto line = [&row](Kind kind, std::string text) { row.lines.push_back({kind, std::move(text)}); };

    switch (in.notice) {
        case ShellCardNotice::None: break;
        case ShellCardNotice::SwitchedRestartFailed: line(Kind::Warning, prefs_text::kShellSwitchedRestartFailed); break;
        case ShellCardNotice::RestoredRestartFailed: line(Kind::Warning, prefs_text::kShellRestoredRestartFailed); break;
        case ShellCardNotice::RecordNotRemoved:
            line(Kind::Warning, fill(prefs_text::kShellRecordNotRemoved, {{"{reason}", in.noticeReason}}));
            row.buttons.push_back(ShellCardButton::Restart);
            break;
    }
    // After a restore the layout is back: the restart is all that's left.
    if (in.notice == ShellCardNotice::RestoredRestartFailed || in.notice == ShellCardNotice::RecordNotRemoved) return row;

    switch (in.mode) {
        case ShellTrialMode::Ready:
        case ShellTrialMode::OwnLayout:
            if (!in.shellResolves) break;  // the install gate covers it
            line(Kind::Status, in.shellVersion.empty() ? std::string(prefs_text::kShellReady)
                                                       : fill(prefs_text::kShellReadyVersion, {{"{version}", in.shellVersion}}));
            row.buttons.push_back(ShellCardButton::Switch);
            break;
        case ShellTrialMode::AlreadyShell:
            line(Kind::Status, prefs_text::kShellAlready);
            break;
        case ShellTrialMode::InShell:
        case ShellTrialMode::InShellEdited:
            line(Kind::Status, in.switchedAt.empty() ? std::string(prefs_text::kShellInShell)
                                                     : fill(prefs_text::kShellInShellSince, {{"{date}", in.switchedAt}}));
            if (!in.shellResolves) line(Kind::Warning, prefs_text::kShellNotLoaded);
            if (in.mode == ShellTrialMode::InShellEdited) {
                line(Kind::Note, in.layoutPresent ? prefs_text::kShellEdited : prefs_text::kShellLayoutMissing);
            }
            line(Kind::Path, shellManualRestoreText(in.profile, in.savedExisted));
            row.buttons.push_back(ShellCardButton::Back);
            row.buttons.push_back(ShellCardButton::ShowSaved);
            break;
        case ShellTrialMode::LayoutChanged:
            line(Kind::Status, prefs_text::kShellLayoutChanged);
            line(Kind::Note, prefs_text::kShellLayoutChangedNote);
            if (in.shellResolves) row.buttons.push_back(ShellCardButton::Switch);
            row.buttons.push_back(ShellCardButton::Back);
            row.buttons.push_back(ShellCardButton::ShowSaved);
            break;
        case ShellTrialMode::BackupDamaged:
            line(Kind::Status, prefs_text::kShellBackupDamaged);
            row.buttons.push_back(ShellCardButton::ShowFolder);
            break;
        case ShellTrialMode::Error:
            line(Kind::Status, fill(prefs_text::kShellError, {{"{reason}", in.layoutReason}}));
            break;
    }
    return row;
}

}  // namespace simplaylist
