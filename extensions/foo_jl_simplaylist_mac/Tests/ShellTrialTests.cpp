//
//  ShellTrialTests.cpp
//  foo_simplaylist_mac
//
//  Core/ShellTrial.h (p9-design P9-9, N7, N14, N17): the state.txt record's codec, the shell line (`jl_shell` alone for
//  every set of installed panels, D347), which layouts already use the shell, the loaded shell's version through
//  componentversion entries, and every row of the trial's mode, including each crash point of a switch and a restore
//  and a classic layout changed after a record was left behind (LayoutChanged, D297). Then the Try JL Shell card's rows
//  (Core/ShellTrialCard.h, P9-10, N7, N8, N17): each mode's lines and buttons with jl_shell resolving or not, the notes
//  after this page's own switch or restore (main_restart() false, RecordNotRemoved), a button only where the mode allows
//  its action, no placeholder left in any text, the way back by hand with the profile's paths ending in deleting state.txt
//  (deleting UI-Layout.txt rather than copying over it when there was none before the switch, P9-L), the (?) text (its
//  paths escaped for core/simplaylist/HelpMarkup.h's markup, so any path shows as it is, P11-1) and the confirmations, and
//  InShellEdited with no UI-Layout.txt (N7), whose note and Back confirmation keep nothing. The install's restart
//  question (P17, D440): where it offers the switch, for every mode, with JL Shell resolving, waiting for that restart,
//  or reinstalled after foobar2000 did not load it, and its text with the way back by hand. Pure C++, compiled
//  standalone; run by Scripts/build.sh.
//

#include "../src/Core/ShellTrial.h"
#include "../src/Core/ShellTrialCard.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace simplaylist;

namespace {

const std::string kShaA(64, 'a');
const std::string kShaB(64, 'b');
const std::string kShaC(64, 'c');
const std::string kShaD(64, 'd');

ShellTrialRecord recordOf(const std::string &saved, const std::string &written, bool existed = true) {
    ShellTrialRecord record;
    record.savedSha256 = saved;
    record.savedBytes = existed ? 993 : 0;
    record.existed = existed;
    record.writtenSha256 = written;
    record.switchedAt = 1763500000;
    return record;
}

// A trial in its usual state after a switch: a record, a saved copy that matches it, and the layout given, which uses
// the shell when usesShell says so.
ShellTrialFacts switched(ShellFileState layout, const std::string &layoutSha, bool existed = true,
                         bool usesShell = false) {
    ShellTrialFacts facts;
    facts.layout = layout;
    facts.layoutSha256 = layout == ShellFileState::Present ? layoutSha : std::string();
    facts.layoutUsesShell = layout == ShellFileState::Present && usesShell;
    facts.stateFile = ShellFileState::Present;
    facts.record = recordOf(kShaA, kShaB, existed);
    facts.saved = ShellFileState::Present;
    facts.savedSha256 = kShaA;
    facts.savedBytes = facts.record->savedBytes;
    return facts;
}

void checkMode(const ShellTrialFacts &facts, ShellTrialMode expected, const char *what) {
    const ShellTrialMode got = shellTrialMode(facts);
    g_checks++;
    if (got != expected) {
        g_failures++;
        printf("FAIL %s:%d [%s] %s: got %s, expected %s\n", __FILE__, __LINE__, g_context.c_str(), what,
               shellTrialModeName(got), shellTrialModeName(expected));
    }
}

// --- The Try JL Shell card (Core/ShellTrialCard.h) ---

// A profile folder as the app would show it; no real one.
const std::string kProfile = "/Users/example/Library/foobar2000-v2";
const std::string kDate = "20 Nov 2026 at 10:15";

const ShellTrialMode kAllModes[] = {ShellTrialMode::Ready,         ShellTrialMode::AlreadyShell,
                                    ShellTrialMode::InShell,       ShellTrialMode::InShellEdited,
                                    ShellTrialMode::LayoutChanged, ShellTrialMode::OwnLayout,
                                    ShellTrialMode::BackupDamaged, ShellTrialMode::Error};

ShellCardInputs cardInputs(ShellTrialMode mode, bool resolves, ShellCardNotice notice = ShellCardNotice::None) {
    ShellCardInputs in;
    in.mode = mode;
    in.shellResolves = resolves;
    in.shellVersion = "0.2.0";
    in.switchedAt = kDate;
    in.layoutReason = "UI-Layout.txt is a symbolic link";
    in.profile = kProfile;
    in.notice = notice;
    in.noticeReason = "state.txt: remove failed: Operation not permitted";
    return in;
}

ShellCardLine cardLine(ShellCardLineKind kind, const std::string &text) { return ShellCardLine{kind, text}; }

std::string fillOne(const char *text, const std::string &key, const std::string &value) {
    std::string out = text;
    const size_t at = out.find(key);
    if (at != std::string::npos) out.replace(at, key.size(), value);
    return out;
}

void checkRow(const ShellCardRow &got, const std::vector<ShellCardLine> &lines, const std::vector<ShellCardButton> &buttons,
              const char *what) {
    g_checks++;
    if (got.lines != lines || got.buttons != buttons) {
        g_failures++;
        printf("FAIL %s:%d [%s] %s: %zu lines, %zu buttons\n", __FILE__, __LINE__, g_context.c_str(), what,
               got.lines.size(), got.buttons.size());
        for (const ShellCardLine &line : got.lines) printf("    line %d: %s\n", (int)line.kind, line.text.c_str());
        for (ShellCardButton button : got.buttons) printf("    button %d\n", (int)button);
    }
}

bool has(const std::vector<ShellCardButton> &buttons, ShellCardButton button) {
    for (ShellCardButton b : buttons) {
        if (b == button) return true;
    }
    return false;
}

bool endsWith(const std::string &text, const std::string &end) {
    return text.size() >= end.size() && text.compare(text.size() - end.size(), end.size(), end) == 0;
}

}  // namespace

int main() {
    g_context = "the record codec";
    {
        const ShellTrialRecord record = recordOf(kShaA, kShaB);
        const std::string text = encodeShellTrialRecord(record);
        CHECK(text == "version=1\nsaved_sha256=" + kShaA + "\nsaved_bytes=993\nexisted=1\nwritten_sha256=" + kShaB +
                          "\nswitched_at=1763500000\n",
              "one key=value line each, in a fixed order, LF-terminated");
        const auto decoded = decodeShellTrialRecord(text);
        CHECK(decoded.has_value() && *decoded == record, "a written record reads back equal");

        const auto missing = decodeShellTrialRecord(encodeShellTrialRecord(recordOf(kShaA, kShaB, false)));
        CHECK(missing.has_value() && !missing->existed && missing->savedBytes == 0, "a layout that didn't exist");

        // Unknown keys, blank lines, CRLF and another key order are tolerated.
        const std::string loose = "\r\nfuture_key=whatever\r\nswitched_at=5\r\nexisted=1\r\nversion=1\r\nsaved_bytes=12\r\n"
                                  "written_sha256=" + kShaB + "\r\nsaved_sha256=" + kShaA + "\r\nother=\r\n";
        const auto tolerated = decodeShellTrialRecord(loose);
        CHECK(tolerated.has_value(), "unknown keys, blank lines and CRLF are tolerated");
        CHECK(tolerated && tolerated->savedBytes == 12 && tolerated->switchedAt == 5, "fields in any order");
        const std::string noTrailingNewline = text.substr(0, text.size() - 1);
        CHECK(decodeShellTrialRecord(noTrailingNewline).has_value(), "no newline after the last line");

        auto without = [&](const std::string &key) {
            std::string out;
            size_t start = 0;
            while (start < text.size()) {
                const size_t end = text.find('\n', start);
                const std::string line = text.substr(start, end - start + 1);
                if (line.compare(0, key.size() + 1, key + "=") != 0) out += line;
                start = end + 1;
            }
            return out;
        };
        for (const char *key : {"version", "saved_sha256", "saved_bytes", "existed", "written_sha256", "switched_at"}) {
            CHECK(!decodeShellTrialRecord(without(key)).has_value(), (std::string("a record without ") + key).c_str());
        }
        auto replaced = [&](const std::string &from, const std::string &to) {
            std::string out = text;
            const size_t at = out.find(from);
            if (at != std::string::npos) out.replace(at, from.size(), to);
            return out;
        };
        CHECK(!decodeShellTrialRecord(replaced("version=1", "version=2")).has_value(), "another version is damaged");
        CHECK(!decodeShellTrialRecord(replaced("existed=1", "existed=yes")).has_value(), "existed is 0 or 1");
        CHECK(!decodeShellTrialRecord(replaced("saved_bytes=993", "saved_bytes=-1")).has_value(), "no sign");
        CHECK(!decodeShellTrialRecord(replaced("saved_bytes=993", "saved_bytes=65537")).has_value(),
              "no more than a layout can hold");
        CHECK(decodeShellTrialRecord(replaced("saved_bytes=993", "saved_bytes=65536")).has_value(), "64 KiB exactly");
        CHECK(!decodeShellTrialRecord(replaced("saved_bytes=993", "saved_bytes=")).has_value(), "an empty number");
        CHECK(!decodeShellTrialRecord(replaced(kShaA, std::string(64, 'A'))).has_value(), "lowercase hex only");
        CHECK(!decodeShellTrialRecord(replaced(kShaA, std::string(63, 'a'))).has_value(), "64 hex digits");
        CHECK(!decodeShellTrialRecord(replaced(kShaB, std::string(64, 'g'))).has_value(), "hex digits only");
        CHECK(!decodeShellTrialRecord(replaced("switched_at=1763500000", "switched_at=soon")).has_value(),
              "a date in seconds");
        CHECK(!decodeShellTrialRecord(replaced("existed=1\n", "existed=1\ngarbage\n")).has_value(),
              "a line with no '=' is damage");
        // A layout that didn't exist was saved as no bytes; anything else is damage.
        CHECK(!decodeShellTrialRecord(replaced("existed=1", "existed=0")).has_value(),
              "existed=0 with saved bytes is damage");
        CHECK(!decodeShellTrialRecord("").has_value(), "an empty file");
        CHECK(!decodeShellTrialRecord("not a record at all").has_value(), "garbage");
    }

    g_context = "the shell line (D347)";
    {
        ShellElements everything;
        everything.albumArt = everything.spectrum = everything.plorg = everything.biography = true;
        everything.playbackControls = everything.waveformSeekbar = true;
        CHECK(shellLayoutLine(everything) == "jl_shell", "everything installed");
        CHECK(shellLayoutLine(ShellElements{}) == "jl_shell", "only SimPlaylist");
        ShellElements sandbox = everything;
        sandbox.plorg = false;
        sandbox.biography = false;
        CHECK(shellLayoutLine(sandbox) == "jl_shell", "the sandbox's set, without plorg or biography");
        ShellElements spectrumOnly;
        spectrumOnly.spectrum = true;

        // Every set of the six flags: the shell picks its layout from its own Preferences, so the line names nothing.
        int sets = 0, bare = 0;
        for (unsigned bits = 0; bits < 64; bits++) {
            ShellElements set;
            set.albumArt = (bits & 1) != 0;
            set.spectrum = (bits & 2) != 0;
            set.plorg = (bits & 4) != 0;
            set.biography = (bits & 8) != 0;
            set.playbackControls = (bits & 16) != 0;
            set.waveformSeekbar = (bits & 32) != 0;
            sets++;
            bare += shellLayoutLine(set) == "jl_shell";
        }
        CHECK(sets == 64 && bare == sets, "every set gives exactly jl_shell");

        for (const ShellElements &set : {everything, ShellElements{}, sandbox, spectrumOnly}) {
            const std::string line = shellLayoutLine(set);
            bool ascii = true;
            for (char c : line) ascii = ascii && c >= 0x20 && c <= 0x7e;
            CHECK(ascii, "printable ASCII, no newline");
            CHECK(layoutUsesShell(line), "the line it writes counts as using the shell");
        }
    }

    g_context = "layoutUsesShell";
    {
        CHECK(layoutUsesShell("jl_shell"), "the name alone");
        CHECK(layoutUsesShell("jl_shell mode=tabs pages=simplaylist,albumlist"), "with parameters");
        CHECK(layoutUsesShell("JL Shell"), "the alias with its space");
        CHECK(layoutUsesShell("JL Shell mode=window"), "the alias with its space, then a parameter");
        CHECK(layoutUsesShell("jl shell"), "any ASCII case");
        CHECK(layoutUsesShell("JL_SHELL meter=0"), "any ASCII case, with a parameter");
        CHECK(layoutUsesShell("jl-shell"), "the dashed alias");
        CHECK(layoutUsesShell("foo_jl_shell pages=simplaylist"), "the file-name alias");
        CHECK(layoutUsesShell("\n\n  \njl_shell mode=window\n"), "the first non-empty line");
        CHECK(layoutUsesShell("jl_shell   \r\n"), "trailing blanks and CRLF");
        CHECK(layoutUsesShell("jl_shell\tmode=window"), "a tab before the parameter");
        CHECK(layoutUsesShell(" jl_shell"), "an indented root");

        CHECK(!layoutUsesShell(""), "an empty file");
        CHECK(!layoutUsesShell("\n \n"), "only blank lines");
        CHECK(!layoutUsesShell("splitter vertical style=thin\n jl_shell mode=window"), "a shell further down");
        CHECK(!layoutUsesShell("jl_shellfoo"), "a longer name");
        CHECK(!layoutUsesShell("jl_shell2 mode=window"), "a longer name with a parameter");
        CHECK(!layoutUsesShell("jl_shell=1"), "no blank after the name");
        CHECK(!layoutUsesShell("jl_shell extra words"), "a word that isn't a parameter");
        CHECK(!layoutUsesShell("jl_shell =x"), "a parameter with no key");
        CHECK(!layoutUsesShell("simplaylist"), "another element");
        CHECK(!layoutUsesShell("JL Shellx"), "the spaced alias run into more");
        CHECK(!layoutUsesShell("JL"), "a part of the spaced alias");
    }

    g_context = "the loaded shell's version";
    {
        CHECK(!shellVersionFrom({}).has_value(), "no entries: unknown");
        const std::vector<ComponentVersionEntry> others = {{"foo_jl_simplaylist", "2.0.0"}, {"foo_jl_shell_x", "9"}};
        CHECK(!shellVersionFrom(others).has_value(), "no match: unknown");
        CHECK(shellVersionFrom({{"foo_jl_simplaylist", "2.0.0"}, {"foo_jl_shell", "0.1.3"}}) == std::string("0.1.3"),
              "the plain file name");
        CHECK(shellVersionFrom({{"FOO_JL_SHELL", "0.2.0"}}) == std::string("0.2.0"), "any ASCII case");
        CHECK(shellVersionFrom({{"foo_jl_shell.component", "0.2.0"}}) == std::string("0.2.0"), "with an extension");
        CHECK(shellVersionFrom({{"/some/folder/foo_jl_shell.fb2k-component", "0.2.1"}}) == std::string("0.2.1"),
              "with a folder before it");
        CHECK(!shellVersionFrom({{"foo_jl_shell", ""}}).has_value(), "an empty version: unknown");
        CHECK(shellVersionFrom({{"foo_jl_shell", ""}, {"foo_jl_shell", "0.3.0"}}) == std::string("0.3.0"),
              "the first entry with a version");
        CHECK(!shellVersionFrom({{"foo_jl_shellfish", "1.0"}}).has_value(), "a longer name");
    }

    g_context = "the mode with no record";
    {
        ShellTrialFacts facts;
        checkMode(facts, ShellTrialMode::Ready, "no layout file, no record");
        facts.layout = ShellFileState::Present;
        facts.layoutSha256 = kShaC;
        checkMode(facts, ShellTrialMode::Ready, "a layout of the user's own");
        facts.layoutUsesShell = true;
        checkMode(facts, ShellTrialMode::AlreadyShell, "a layout that already uses the shell");
        facts.layout = ShellFileState::Refused;
        facts.layoutReason = "UI-Layout.txt is a symbolic link";
        checkMode(facts, ShellTrialMode::Error, "a layout that can't be read");
        // A saved copy left from a finished round trip doesn't count without a record.
        ShellTrialFacts leftover;
        leftover.saved = ShellFileState::Present;
        leftover.savedSha256 = kShaA;
        checkMode(leftover, ShellTrialMode::Ready, "a saved copy with no record");
    }

    g_context = "the mode with a record";
    {
        checkMode(switched(ShellFileState::Present, kShaB), ShellTrialMode::InShell, "the layout is the written line");
        checkMode(switched(ShellFileState::Present, kShaA), ShellTrialMode::OwnLayout, "the layout is the saved one");
        checkMode(switched(ShellFileState::Present, kShaD, true, true), ShellTrialMode::InShellEdited,
                  "neither, and it uses the shell");
        checkMode(switched(ShellFileState::Present, kShaD), ShellTrialMode::LayoutChanged,
                  "neither, and it doesn't use the shell (N17)");
        // No layout file uses no shell, but nothing of SimPlaylist's removes it where the switch saved one, so it stays
        // InShellEdited (D297): Back has nothing to keep (N7).
        checkMode(switched(ShellFileState::Absent, ""), ShellTrialMode::InShellEdited,
                  "no layout file when there was one: Back has nothing to keep (N7)");
        checkMode(switched(ShellFileState::Absent, "", false), ShellTrialMode::OwnLayout,
                  "no layout file, and there was none");
        checkMode(switched(ShellFileState::Present, kShaB, false), ShellTrialMode::InShell,
                  "the written line where there was no file");
        checkMode(switched(ShellFileState::Present, kShaD, false, true), ShellTrialMode::InShellEdited,
                  "an edited shell line where there was no file");
        checkMode(switched(ShellFileState::Present, kShaD, false), ShellTrialMode::LayoutChanged,
                  "a classic layout where there was no file (N17)");

        ShellTrialFacts refused = switched(ShellFileState::Refused, "");
        refused.layoutReason = "UI-Layout.txt is larger than 64 KiB";
        checkMode(refused, ShellTrialMode::Error, "the layout can't be read, whatever the record says");

        ShellTrialFacts damagedRecord = switched(ShellFileState::Present, kShaB);
        damagedRecord.record.reset();
        checkMode(damagedRecord, ShellTrialMode::BackupDamaged, "a state.txt that doesn't decode");
        ShellTrialFacts refusedRecord = switched(ShellFileState::Present, kShaB);
        refusedRecord.stateFile = ShellFileState::Refused;
        refusedRecord.record.reset();
        checkMode(refusedRecord, ShellTrialMode::BackupDamaged, "a state.txt that can't be read");

        ShellTrialFacts noCopy = switched(ShellFileState::Present, kShaB);
        noCopy.saved = ShellFileState::Absent;
        checkMode(noCopy, ShellTrialMode::BackupDamaged, "the saved copy missing");
        ShellTrialFacts refusedCopy = switched(ShellFileState::Present, kShaB);
        refusedCopy.saved = ShellFileState::Refused;
        checkMode(refusedCopy, ShellTrialMode::BackupDamaged, "the saved copy can't be read");
        ShellTrialFacts otherCopy = switched(ShellFileState::Present, kShaB);
        otherCopy.savedSha256 = kShaC;
        checkMode(otherCopy, ShellTrialMode::BackupDamaged, "the saved copy's hash isn't the record's");
        ShellTrialFacts shortCopy = switched(ShellFileState::Present, kShaB);
        shortCopy.savedBytes = 992;
        checkMode(shortCopy, ShellTrialMode::BackupDamaged, "the saved copy's size isn't the record's");
        ShellTrialFacts damagedWhileOwn = switched(ShellFileState::Present, kShaA);
        damagedWhileOwn.savedSha256 = kShaC;
        checkMode(damagedWhileOwn, ShellTrialMode::BackupDamaged, "a damaged copy wins over OwnLayout");
        ShellTrialFacts damagedWhileChanged = switched(ShellFileState::Present, kShaD);
        damagedWhileChanged.savedSha256 = kShaC;
        checkMode(damagedWhileChanged, ShellTrialMode::BackupDamaged, "a damaged copy wins over LayoutChanged");
    }

    g_context = "a classic layout changed after a record was left behind (N17, D297)";
    {
        // A manual restore leaves the record with the saved layout in place (OwnLayout), as do a crash after the
        // record was written (after_state), a crash after a restore (back_after_restore) and a state.txt that couldn't
        // be removed. The user's next ordinary classic edit is neither the written line nor the saved copy.
        checkMode(switched(ShellFileState::Present, kShaA), ShellTrialMode::OwnLayout, "the record left behind");
        checkMode(switched(ShellFileState::Present, kShaC), ShellTrialMode::LayoutChanged, "then a classic edit");
        checkMode(switched(ShellFileState::Present, kShaC, true, true), ShellTrialMode::InShellEdited,
                  "an edit that names the shell is still an edited shell layout");
        ShellTrialFacts refused = switched(ShellFileState::Refused, "");
        refused.layoutReason = "UI-Layout.txt is a symbolic link";
        checkMode(refused, ShellTrialMode::Error, "a layout that can't be read is an Error, not LayoutChanged");
        CHECK(std::string(shellTrialModeName(ShellTrialMode::LayoutChanged)) == "layout_changed", "its name");
    }

    g_context = "the mode at each crash point";
    {
        // A switch: the saved copy written (no record yet), then the record, then the layout.
        ShellTrialFacts afterSaved;
        afterSaved.layout = ShellFileState::Present;
        afterSaved.layoutSha256 = kShaA;
        checkMode(afterSaved, ShellTrialMode::Ready, "after_saved: no record, the layout unchanged");
        checkMode(switched(ShellFileState::Present, kShaA), ShellTrialMode::OwnLayout,
                  "after_state: the record, the layout unchanged");
        checkMode(switched(ShellFileState::Present, kShaB), ShellTrialMode::InShell, "after_layout: the line written");
        // A restore: the edited copy kept, then the layout restored, then state.txt removed.
        checkMode(switched(ShellFileState::Present, kShaD, true, true), ShellTrialMode::InShellEdited,
                  "back_after_edited_copy: the edited layout still in place");
        checkMode(switched(ShellFileState::Present, kShaD), ShellTrialMode::LayoutChanged,
                  "back_after_edited_copy from LayoutChanged: the changed classic layout still in place");
        checkMode(switched(ShellFileState::Present, kShaA), ShellTrialMode::OwnLayout,
                  "back_after_restore: the layout restored, state.txt still there");
        checkMode(switched(ShellFileState::Absent, "", false), ShellTrialMode::OwnLayout,
                  "back_after_restore where there was no file: the layout removed");
        ShellTrialFacts done;
        done.layout = ShellFileState::Present;
        done.layoutSha256 = kShaA;
        done.saved = ShellFileState::Present;
        done.savedSha256 = kShaA;
        checkMode(done, ShellTrialMode::Ready, "after the restore: state.txt gone, the saved copy kept");
    }

    g_context = "what each mode allows";
    {
        CHECK(shellTrialCanSwitch(ShellTrialMode::Ready) && shellTrialCanSwitch(ShellTrialMode::OwnLayout) &&
                  shellTrialCanSwitch(ShellTrialMode::LayoutChanged),
              "a switch from Ready, OwnLayout and LayoutChanged");
        for (ShellTrialMode mode : {ShellTrialMode::AlreadyShell, ShellTrialMode::InShell, ShellTrialMode::InShellEdited,
                                    ShellTrialMode::BackupDamaged, ShellTrialMode::Error}) {
            CHECK(!shellTrialCanSwitch(mode), shellTrialModeName(mode));
        }
        CHECK(shellTrialCanRestore(ShellTrialMode::InShell) && shellTrialCanRestore(ShellTrialMode::InShellEdited) &&
                  shellTrialCanRestore(ShellTrialMode::LayoutChanged),
              "a restore from InShell, InShellEdited and LayoutChanged");
        for (ShellTrialMode mode : {ShellTrialMode::Ready, ShellTrialMode::AlreadyShell, ShellTrialMode::OwnLayout,
                                    ShellTrialMode::BackupDamaged, ShellTrialMode::Error}) {
            CHECK(!shellTrialCanRestore(mode), shellTrialModeName(mode));
        }
    }

    using Kind = ShellCardLineKind;
    using Button = ShellCardButton;
    const std::string manual = shellManualRestoreText(kProfile, true);
    const std::string manualNoFile = shellManualRestoreText(kProfile, false);

    g_context = "the way back by hand (N8, N17)";
    {
        CHECK(manual == "If foobar2000 doesn't start with JL Shell, go back by hand: quit foobar2000, copy " + kProfile +
                            "/simplaylist_shell/UI-Layout.saved.txt over " + kProfile + "/UI-Layout.txt, then delete " +
                            kProfile + "/simplaylist_shell/state.txt.",
              "quit, copy the saved copy over UI-Layout.txt, then delete state.txt, with the profile's paths");
        CHECK(shellManualRestoreText(kProfile + "/", true) == manual,
              "a profile path ending in a slash gives the same text");
        const std::string inProfile = shellManualRestoreText("", true);
        CHECK(inProfile == "If foobar2000 doesn't start with JL Shell, go back by hand: quit foobar2000, then in the "
                           "foobar2000 profile folder copy simplaylist_shell/UI-Layout.saved.txt over UI-Layout.txt and "
                           "delete simplaylist_shell/state.txt.",
              "no local profile folder: the files named inside it");
        CHECK(endsWith(manual, "state.txt.") && endsWith(inProfile, "state.txt."), "deleting state.txt is the last step");
        CHECK(manual.find('{') == std::string::npos && inProfile.find('{') == std::string::npos, "no placeholder left");
    }

    g_context = "the way back by hand when there was no UI-Layout.txt before the switch (P9-L)";
    {
        CHECK(manualNoFile == "If foobar2000 doesn't start with JL Shell, go back by hand: quit foobar2000, delete " +
                                  kProfile + "/UI-Layout.txt (there was none before the switch), then delete " + kProfile +
                                  "/simplaylist_shell/state.txt.",
              "quit, delete UI-Layout.txt as Back does with existed=0, then delete state.txt, with the profile's paths");
        CHECK(shellManualRestoreText(kProfile + "/", false) == manualNoFile, "a trailing slash gives the same text");
        const std::string inProfile = shellManualRestoreText("", false);
        CHECK(inProfile == "If foobar2000 doesn't start with JL Shell, go back by hand: quit foobar2000, then in the "
                           "foobar2000 profile folder delete UI-Layout.txt (there was none before the switch) and "
                           "simplaylist_shell/state.txt.",
              "no local profile folder: the files named inside it");
        for (const std::string &text : {manualNoFile, inProfile}) {
            CHECK(text.find("UI-Layout.saved.txt") == std::string::npos && text.find("copy") == std::string::npos,
                  "nothing copied: the saved copy holds no layout, and copying it would leave an empty UI-Layout.txt");
            CHECK(endsWith(text, "state.txt."), "deleting state.txt is still the last step (N17)");
            CHECK(text.find('{') == std::string::npos && text.find('}') == std::string::npos, "no placeholder left");
        }
    }

    g_context = "the (?) text and the confirmations";
    {
        const std::string help = shellTrialHelpText(kProfile, true);
        CHECK(help == std::string(prefs_text::kTryShellHelp) + "\n\n" + manual, "what the card does, then the way back");
        CHECK(shellTrialHelpText(kProfile, false) == std::string(prefs_text::kTryShellHelp) + "\n\n" + manualNoFile,
              "with no layout file before the switch, the (?) deletes UI-Layout.txt (P9-L)");
        // P11-1: the (?) text is markup, so the way back's paths are escaped: a profile folder whose path holds
        // backticks, brackets, a link's shape or backslashes still shows it as it is.
        for (bool existed : {true, false}) {
            const std::string odd = "/Users/a`b`/[Music](https://example.org)/x\\`y\\\\z]";
            CHECK(help_markup::plainText(shellTrialHelpText(odd, existed)) ==
                      help_markup::plainText(prefs_text::kTryShellHelp) + "\n" + shellManualRestoreText(odd, existed),
                  "the paths in the (?) show as they are, whatever they hold");
        }
        const std::string confirm = shellSwitchConfirmText(kProfile, true);
        CHECK(confirm == std::string(prefs_text::kSwitchConfirmText) + "\n\n" + manual,
              "the Switch confirmation, then the way back (N8)");
        CHECK(shellSwitchConfirmText(kProfile, false) == std::string(prefs_text::kSwitchConfirmText) + "\n\n" + manualNoFile,
              "a switch with no UI-Layout.txt to save: the way back deletes the one it writes (P9-L)");
        CHECK(shellBackConfirmText(ShellTrialMode::InShell, kDate, true, true) ==
                  "foobar2000 restores the layout saved on " + kDate + " and restarts. Playback stops.",
              "Back: the layout saved on the record's date");
        CHECK(shellBackConfirmText(ShellTrialMode::InShellEdited, kDate, true, true) ==
                  "foobar2000 restores the layout saved on " + kDate + " and restarts. Playback stops. " +
                      prefs_text::kBackConfirmEdited,
              "Back from an edited shell layout: plus that it's kept");
        CHECK(shellBackConfirmText(ShellTrialMode::InShellEdited, kDate, true, false) ==
                  "foobar2000 restores the layout saved on " + kDate + " and restarts. Playback stops. " +
                      prefs_text::kBackConfirmMissing,
              "Back with UI-Layout.txt missing (N7): nothing to keep, and no edited copy named");
        CHECK(shellBackConfirmText(ShellTrialMode::InShellEdited, kDate, true, false).find("shell-edited") ==
                  std::string::npos,
              "restoreLayout writes no UI-Layout.shell-edited.txt with the layout absent, so none is promised");
        CHECK(shellBackConfirmText(ShellTrialMode::LayoutChanged, kDate, true, true) ==
                  "foobar2000 restores the layout saved on " + kDate + " and restarts. Playback stops. " +
                      prefs_text::kBackConfirmChanged,
              "Back from a changed classic layout: plus that it's kept (N17)");
        CHECK(shellBackConfirmText(ShellTrialMode::InShell, "", true, true) == prefs_text::kBackConfirmTextNoDate,
              "no date: no date named");
        CHECK(shellBackConfirmText(ShellTrialMode::InShell, kDate, false, true) == prefs_text::kBackConfirmTextNoFile,
              "there was no layout file: the default layout comes back");
        CHECK(shellSwitchFailureText("UI-Layout.txt is a symbolic link", false) ==
                  "Your layout file can't be saved safely (UI-Layout.txt is a symbolic link). Nothing was changed.",
              "a switch refused, the design's words");
        CHECK(shellSwitchFailureText("UI-Layout.txt: read back differs", true).find("couldn't be checked") !=
                  std::string::npos,
              "a switch whose layout was written but not confirmed says so");
        CHECK(shellBackFailureText("the saved layout doesn't match its checksum", false) ==
                  "Your layout can't be restored safely (the saved layout doesn't match its checksum). Nothing was "
                  "changed.",
              "a restore refused");
        CHECK(shellBackFailureText("x", true).find("couldn't be checked") != std::string::npos, "a restore unconfirmed");
    }

    g_context = "the card's rows, by mode (P9-10, P9-D20, N7)";
    {
        const std::string ready = fillOne(prefs_text::kShellReadyVersion, "{version}", "0.2.0");
        const std::string since = fillOne(prefs_text::kShellInShellSince, "{date}", kDate);
        for (ShellTrialMode mode : {ShellTrialMode::Ready, ShellTrialMode::OwnLayout}) {
            checkRow(shellCardRow(cardInputs(mode, true)), {cardLine(Kind::Status, ready)}, {Button::Switch},
                     "Ready (OwnLayout reads as Ready, no note): the version and [Switch]");
            checkRow(shellCardRow(cardInputs(mode, false)), {}, {}, "Ready with no jl_shell: no row, the gate covers it");
            ShellCardInputs unknown = cardInputs(mode, true);
            unknown.shellVersion.clear();
            checkRow(shellCardRow(unknown), {cardLine(Kind::Status, prefs_text::kShellReady)}, {Button::Switch},
                     "an unknown version isn't named (N14)");
        }
        CHECK(shellCardRow(cardInputs(ShellTrialMode::Ready, false)).empty(), "an empty row says so");
        for (bool resolves : {true, false}) {
            checkRow(shellCardRow(cardInputs(ShellTrialMode::AlreadyShell, resolves)),
                     {cardLine(Kind::Status, prefs_text::kShellAlready)}, {}, "AlreadyShell: Edit Layout, no button");
        }
        checkRow(shellCardRow(cardInputs(ShellTrialMode::InShell, true)),
                 {cardLine(Kind::Status, since), cardLine(Kind::Path, manual)}, {Button::Back, Button::ShowSaved},
                 "InShell: since when, the way back by hand, [Back] [Show Saved Layout in Finder]");
        checkRow(shellCardRow(cardInputs(ShellTrialMode::InShell, false)),
                 {cardLine(Kind::Status, since), cardLine(Kind::Warning, prefs_text::kShellNotLoaded),
                  cardLine(Kind::Path, manual)},
                 {Button::Back, Button::ShowSaved}, "InShell with no jl_shell: the window may be empty");
        ShellCardInputs noDate = cardInputs(ShellTrialMode::InShell, true);
        noDate.switchedAt.clear();
        checkRow(shellCardRow(noDate), {cardLine(Kind::Status, prefs_text::kShellInShell), cardLine(Kind::Path, manual)},
                 {Button::Back, Button::ShowSaved}, "InShell with no date");
        checkRow(shellCardRow(cardInputs(ShellTrialMode::InShellEdited, true)),
                 {cardLine(Kind::Status, since), cardLine(Kind::Note, prefs_text::kShellEdited), cardLine(Kind::Path, manual)},
                 {Button::Back, Button::ShowSaved}, "InShellEdited: as InShell, plus the edited version kept");
        checkRow(shellCardRow(cardInputs(ShellTrialMode::InShellEdited, false)),
                 {cardLine(Kind::Status, since), cardLine(Kind::Warning, prefs_text::kShellNotLoaded),
                  cardLine(Kind::Note, prefs_text::kShellEdited), cardLine(Kind::Path, manual)},
                 {Button::Back, Button::ShowSaved}, "InShellEdited with no jl_shell");
        ShellCardInputs missing = cardInputs(ShellTrialMode::InShellEdited, true);
        missing.layoutPresent = false;
        checkRow(shellCardRow(missing),
                 {cardLine(Kind::Status, since), cardLine(Kind::Note, prefs_text::kShellLayoutMissing),
                  cardLine(Kind::Path, manual)},
                 {Button::Back, Button::ShowSaved},
                 "InShellEdited with UI-Layout.txt missing (N7): removed, nothing to keep, not \"edited\"");
        CHECK(std::string(prefs_text::kShellLayoutMissing).find("shell-edited") == std::string::npos,
              "the missing-layout note promises no edited copy");
        ShellCardInputs noFile = cardInputs(ShellTrialMode::InShell, true);
        noFile.savedExisted = false;
        checkRow(shellCardRow(noFile), {cardLine(Kind::Status, since), cardLine(Kind::Path, manualNoFile)},
                 {Button::Back, Button::ShowSaved},
                 "InShell with no UI-Layout.txt before the switch: the way back deletes UI-Layout.txt (P9-L)");
        ShellCardInputs noFileNow = cardInputs(ShellTrialMode::InShell, true);
        noFileNow.layoutPresent = false;
        CHECK(shellCardRow(noFileNow).lines == shellCardRow(cardInputs(ShellTrialMode::InShell, true)).lines,
              "in the shell the record's existed decides the way back, not whether UI-Layout.txt is there now");
        checkRow(shellCardRow(cardInputs(ShellTrialMode::LayoutChanged, true)),
                 {cardLine(Kind::Status, prefs_text::kShellLayoutChanged),
                  cardLine(Kind::Note, prefs_text::kShellLayoutChangedNote)},
                 {Button::Switch, Button::Back, Button::ShowSaved},
                 "LayoutChanged: \"Your layout changed since the last trial\", both buttons (N17)");
        checkRow(shellCardRow(cardInputs(ShellTrialMode::LayoutChanged, false)),
                 {cardLine(Kind::Status, prefs_text::kShellLayoutChanged),
                  cardLine(Kind::Note, prefs_text::kShellLayoutChangedNote)},
                 {Button::Back, Button::ShowSaved}, "LayoutChanged with no jl_shell: Switch only where it resolves");
        for (bool resolves : {true, false}) {
            checkRow(shellCardRow(cardInputs(ShellTrialMode::BackupDamaged, resolves)),
                     {cardLine(Kind::Status, prefs_text::kShellBackupDamaged)}, {Button::ShowFolder},
                     "BackupDamaged: not restored automatically, [Show in Finder]");
            checkRow(shellCardRow(cardInputs(ShellTrialMode::Error, resolves)),
                     {cardLine(Kind::Status, "Couldn't read the current layout: UI-Layout.txt is a symbolic link.")}, {},
                     "Error: the reason, no button");
        }
        CHECK(std::string(prefs_text::kShellLayoutChanged) == "Your layout changed since the last trial.", "N17's words");
    }

    g_context = "which way back the (?) gives (P9-L, P9-L2, P9-L3)";
    {
        for (ShellTrialMode mode : kAllModes) {
            if (mode == ShellTrialMode::LayoutChanged) continue;  // a switch from now decides there: below
            for (bool present : {true, false}) {
                ShellCardInputs in = cardInputs(mode, true);
                in.hasRecord = true;
                in.layoutPresent = present;
                in.savedExisted = true;
                CHECK(shellWayBackCopies(in), "a decoded record's existed=1, in every mode but LayoutChanged: copy");
                in.savedExisted = false;
                CHECK(!shellWayBackCopies(in), "a decoded record's existed=0, in every mode but LayoutChanged: delete");
            }
        }
        // P9-L3: LayoutChanged offers Switch, so its (?) gives the way back after a switch from now, as the Switch sheet
        // on the same card does, whatever the record's existed says.
        for (bool existed : {true, false}) {
            for (bool present : {true, false}) {
                ShellCardInputs in = cardInputs(ShellTrialMode::LayoutChanged, true);
                in.hasRecord = true;
                in.savedExisted = existed;
                in.layoutPresent = present;
                CHECK(shellWayBackCopies(in) == present, "LayoutChanged: a switch from now decides, not the record");
                const std::string wayBack = present ? manual : manualNoFile;
                CHECK(shellTrialHelpText(kProfile, shellWayBackCopies(in)) ==
                              std::string(prefs_text::kTryShellHelp) + "\n\n" + wayBack &&
                          shellSwitchConfirmText(kProfile, in.layoutPresent) ==
                              std::string(prefs_text::kSwitchConfirmText) + "\n\n" + wayBack,
                      "LayoutChanged: the (?) and the Switch sheet give the same way back");
            }
        }
        // The case the review found, from the files as the controller reads them: a record with existed=0 left behind,
        // then a classic layout written. The (?) copies the saved copy over UI-Layout.txt, as the Switch sheet says, and
        // doesn't delete the layout the user is on. OwnLayout, where a switch can run too, gives the same way back in
        // both texts with either existed: shellTrialMode reads it only when UI-Layout.txt is there as existed says.
        struct FromFiles {
            ShellTrialFacts facts;
            ShellTrialMode mode;
            bool copies;
        };
        const FromFiles fromFiles[] = {
            {switched(ShellFileState::Present, kShaD, false), ShellTrialMode::LayoutChanged, true},
            {switched(ShellFileState::Present, kShaD, true), ShellTrialMode::LayoutChanged, true},
            {switched(ShellFileState::Present, kShaA, true), ShellTrialMode::OwnLayout, true},
            {switched(ShellFileState::Absent, "", false), ShellTrialMode::OwnLayout, false},
        };
        for (const FromFiles &each : fromFiles) {
            checkMode(each.facts, each.mode, "the files' mode");
            ShellCardInputs in = cardInputs(shellTrialMode(each.facts), true);
            in.hasRecord = each.facts.record.has_value();
            in.savedExisted = each.facts.record->existed;
            in.layoutPresent = each.facts.layout != ShellFileState::Absent;
            CHECK(shellWayBackCopies(in) == each.copies, "the (?)'s way back from the files");
            const std::string wayBack = each.copies ? manual : manualNoFile;
            CHECK(shellTrialHelpText(kProfile, shellWayBackCopies(in)) ==
                          std::string(prefs_text::kTryShellHelp) + "\n\n" + wayBack &&
                      shellSwitchConfirmText(kProfile, in.layoutPresent) ==
                          std::string(prefs_text::kSwitchConfirmText) + "\n\n" + wayBack,
                  "where a switch can run, the (?) and the Switch sheet give the same way back");
        }
        for (ShellTrialMode mode : {ShellTrialMode::InShell, ShellTrialMode::InShellEdited}) {
            for (bool present : {true, false}) {
                ShellCardInputs in = cardInputs(mode, true);
                in.layoutPresent = present;
                in.savedExisted = false;
                CHECK(!shellWayBackCopies(in), "in the shell the (?) goes by existed, as the row's way back does");
                CHECK(shellTrialHelpText(kProfile, shellWayBackCopies(in)) ==
                          std::string(prefs_text::kTryShellHelp) + "\n\n" + shellCardRow(in).lines.back().text,
                      "the (?) gives the row's way back");
            }
        }
        // With no record (Ready, AlreadyShell, or a state.txt that doesn't decode) the (?) is about a switch from now.
        for (ShellTrialMode mode : {ShellTrialMode::Ready, ShellTrialMode::OwnLayout, ShellTrialMode::LayoutChanged,
                                    ShellTrialMode::AlreadyShell, ShellTrialMode::BackupDamaged, ShellTrialMode::Error}) {
            for (bool existed : {true, false}) {
                ShellCardInputs in = cardInputs(mode, true);
                in.savedExisted = existed;
                in.layoutPresent = true;
                CHECK(shellWayBackCopies(in), "no record: a switch from now saves the UI-Layout.txt that's there");
                in.layoutPresent = false;
                CHECK(!shellWayBackCopies(in), "no record: a switch from now records that there was none");
            }
        }
        // The low P9-L's review found: BackupDamaged and Error with a record that says existed=0 and a UI-Layout.txt
        // there now (Error's refused layout is there too). The (?) says delete UI-Layout.txt, not copy the saved copy.
        for (ShellTrialMode mode : {ShellTrialMode::BackupDamaged, ShellTrialMode::Error}) {
            ShellCardInputs in = cardInputs(mode, true);
            in.hasRecord = true;
            in.savedExisted = false;
            in.layoutPresent = true;
            CHECK(shellTrialHelpText(kProfile, shellWayBackCopies(in)) ==
                      std::string(prefs_text::kTryShellHelp) + "\n\n" + manualNoFile,
                  "a record with existed=0 where no switch can run: the (?) deletes UI-Layout.txt");
            in.savedExisted = true;
            CHECK(shellTrialHelpText(kProfile, shellWayBackCopies(in)) ==
                      std::string(prefs_text::kTryShellHelp) + "\n\n" + manual,
                  "a record with existed=1: the (?) copies the saved copy back");
        }
        // The Switch confirmation is about the switch it starts, so it goes by UI-Layout.txt now, record or none.
        CHECK(shellSwitchConfirmText(kProfile, true).find(manual) != std::string::npos &&
                  shellSwitchConfirmText(kProfile, false).find(manualNoFile) != std::string::npos,
              "the Switch sheet's way back is the switch's own");
    }

    g_context = "the switch at the install's restart (P17, D440)";
    {
        for (ShellTrialMode mode : kAllModes) {
            const bool card = mode == ShellTrialMode::Ready || mode == ShellTrialMode::OwnLayout ||
                              mode == ShellTrialMode::LayoutChanged;
            for (int bits = 0; bits < 8; bits++) {
                const bool resolves = bits & 1, waiting = bits & 2, notLoadedBefore = bits & 4;
                g_context = std::string("the switch at the install's restart: ") + shellTrialModeName(mode) +
                            (resolves ? " resolves" : "") + (waiting ? " waiting" : "") +
                            (notLoadedBefore ? " not-loaded-before" : "");
                const bool offered = shellSwitchOfferedWithRestart(mode, resolves, waiting, notLoadedBefore);
                if (!card) {
                    CHECK(!offered, "never where the card's row offers no Switch");
                } else if (resolves) {
                    CHECK(offered, "JL Shell resolves: offered, as the card's Switch is");
                } else if (waiting && !notLoadedBefore) {
                    CHECK(offered, "JL Shell waits for this restart: offered with it (D440)");
                } else if (waiting) {
                    CHECK(!offered, "a reinstall after foobar2000 did not load JL Shell: a plain restart first (R1)");
                } else {
                    CHECK(!offered, "JL Shell neither loaded nor waiting: nothing to switch to");
                }
                CHECK(!offered || shellTrialCanSwitch(mode), "offered only where a switch may start");
            }
        }
        g_context = "the switch at the install's restart: its text";
        CHECK(shellSetSwitchRestartText(kProfile, true) ==
                  std::string(prefs_text::kShellSetSwitchQuestion) + "\n\n" + manual,
              "the question, then the way back by hand with the profile's paths, as the card's Switch sheet (R9)");
        CHECK(shellSetSwitchRestartText(kProfile, false) ==
                  std::string(prefs_text::kShellSetSwitchQuestion) + "\n\n" + manualNoFile,
              "no UI-Layout.txt to save: the way back deletes the one the switch writes (P9-L)");
        CHECK(shellSetSwitchRestartText("", true) ==
                  std::string(prefs_text::kShellSetSwitchQuestion) + "\n\n" + shellManualRestoreText("", true),
              "no local profile folder: the files named inside it");
        CHECK(shellSetSwitchRestartText(kProfile, true).substr(std::string(prefs_text::kShellSetSwitchQuestion).size()) ==
                  shellSwitchConfirmText(kProfile, true).substr(std::string(prefs_text::kSwitchConfirmText).size()),
              "the same way back as the card's Switch sheet");
    }

    g_context = "the notes after this page's own action (P9-D19, N14, N17)";
    {
        const std::string since = fillOne(prefs_text::kShellInShellSince, "{date}", kDate);
        checkRow(shellCardRow(cardInputs(ShellTrialMode::InShell, true, ShellCardNotice::SwitchedRestartFailed)),
                 {cardLine(Kind::Warning, prefs_text::kShellSwitchedRestartFailed), cardLine(Kind::Status, since),
                  cardLine(Kind::Path, manual)},
                 {Button::Back, Button::ShowSaved}, "switched, main_restart() false: quit and reopen, then the InShell row");
        checkRow(shellCardRow(cardInputs(ShellTrialMode::OwnLayout, true, ShellCardNotice::RestoredRestartFailed)),
                 {cardLine(Kind::Warning, prefs_text::kShellRestoredRestartFailed)}, {},
                 "restored, main_restart() false: quit and reopen, nothing else");
        const std::string notRemoved = fillOne(prefs_text::kShellRecordNotRemoved, "{reason}",
                                               "state.txt: remove failed: Operation not permitted");
        checkRow(shellCardRow(cardInputs(ShellTrialMode::OwnLayout, true, ShellCardNotice::RecordNotRemoved)),
                 {cardLine(Kind::Warning, notRemoved)}, {Button::Restart},
                 "RecordNotRemoved: the record couldn't be removed, the restart still offered");
        CHECK(notRemoved.find("couldn't be removed") != std::string::npos && notRemoved.find("Restart") != std::string::npos,
              "says the record couldn't be removed, and to restart");
        for (ShellTrialMode mode : kAllModes) {
            for (bool resolves : {true, false}) {
                const ShellCardRow row = shellCardRow(cardInputs(mode, resolves, ShellCardNotice::RestoredRestartFailed));
                CHECK(row.lines.size() == 1 && row.buttons.empty(), "after a restore only its note, whatever the files say");
            }
        }
    }

    g_context = "every row's buttons fit its mode, and no placeholder is left";
    {
        const ShellCardNotice notices[] = {ShellCardNotice::None, ShellCardNotice::SwitchedRestartFailed,
                                           ShellCardNotice::RestoredRestartFailed, ShellCardNotice::RecordNotRemoved};
        for (ShellTrialMode mode : kAllModes) {
            for (bool resolves : {true, false}) {
                for (ShellCardNotice notice : notices) {
                    for (int variant = 0; variant < 8; variant++) {
                        ShellCardInputs in = cardInputs(mode, resolves, notice);
                        in.profile = variant & 1 ? std::string() : kProfile;
                        in.savedExisted = !(variant & 2);
                        in.layoutPresent = !(variant & 4);
                        const ShellCardRow row = shellCardRow(in);
                        g_context = std::string("row ") + shellTrialModeName(mode) + (resolves ? " resolves" : " missing");
                        CHECK(!has(row.buttons, Button::Switch) || (shellTrialCanSwitch(mode) && resolves),
                              "Switch only where a switch may start and jl_shell resolves (P9-D20)");
                        CHECK(!has(row.buttons, Button::Back) || shellTrialCanRestore(mode),
                              "Back only where a restore may start");
                        CHECK(!has(row.buttons, Button::Restart) || notice == ShellCardNotice::RecordNotRemoved,
                              "Restart only after RecordNotRemoved");
                        for (const ShellCardLine &line : row.lines) {
                            CHECK(!line.text.empty() && line.text.find('{') == std::string::npos &&
                                      line.text.find('}') == std::string::npos,
                                  "a line with every placeholder filled");
                        }
                        for (size_t i = 0; i < row.buttons.size(); i++) {
                            for (size_t j = i + 1; j < row.buttons.size(); j++) {
                                CHECK(row.buttons[i] != row.buttons[j], "no button twice");
                            }
                        }
                    }
                }
            }
        }
    }

    TEST_MAIN_END();
}
