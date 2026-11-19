//
//  ShellTrialTests.cpp
//  foo_simplaylist_mac
//
//  Core/ShellTrial.h (p9-design P9-9, N7, N14, N17): the state.txt record's codec, the shell line for each set of
//  installed panels (P9-D18), which layouts already use the shell, the loaded shell's version through componentversion
//  entries, and every row of the trial's mode, including each crash point of a switch and a restore and a classic
//  layout changed after a record was left behind (LayoutChanged, D297). Pure C++, compiled standalone; run by
//  Scripts/build.sh.
//

#include "../src/Core/ShellTrial.h"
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

    g_context = "the shell line";
    {
        ShellElements everything;
        everything.albumArt = everything.spectrum = everything.plorg = everything.biography = true;
        everything.playbackControls = everything.waveformSeekbar = true;
        CHECK(shellLayoutLine(everything) ==
                  "jl_shell mode=window chrome=standard meter=0 pages=simplaylist,albumart_ext,spectrum sidebar=plorg "
                  "inspector=biography controls=playback_controls seekbar=waveform-seekbar",
              "everything installed");
        CHECK(shellLayoutLine(ShellElements{}) ==
                  "jl_shell mode=window chrome=standard meter=0 pages=simplaylist sidebar=none inspector=none "
                  "controls=none seekbar=none",
              "only SimPlaylist");
        ShellElements sandbox = everything;
        sandbox.plorg = false;
        sandbox.biography = false;
        CHECK(shellLayoutLine(sandbox) ==
                  "jl_shell mode=window chrome=standard meter=0 pages=simplaylist,albumart_ext,spectrum sidebar=none "
                  "inspector=none controls=playback_controls seekbar=waveform-seekbar",
              "the sandbox's set, without plorg or biography");
        ShellElements spectrumOnly;
        spectrumOnly.spectrum = true;
        CHECK(shellLayoutLine(spectrumOnly).find(" pages=simplaylist,spectrum ") != std::string::npos,
              "a page that resolves follows simplaylist on its own");

        for (const ShellElements &set : {everything, ShellElements{}, sandbox, spectrumOnly}) {
            const std::string line = shellLayoutLine(set);
            bool ascii = true;
            for (char c : line) ascii = ascii && c >= 0x20 && c <= 0x7e;
            CHECK(ascii, "printable ASCII, no newline");
            CHECK(line.find("meter=0") != std::string::npos, "the frame meter off");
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

    TEST_MAIN_END();
}
