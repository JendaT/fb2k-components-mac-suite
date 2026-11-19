//
//  ShellTrialFilesTests.mm
//  foo_simplaylist_mac
//
//  Core/ShellTrialFiles.h (p9-design P9-9, N7, N9) on real files in a temporary folder of its own: the durable write
//  and its order (N9), byte-identical round trips, a missing layout restored as missing, an edited shell layout kept,
//  a damaged saved copy refused with nothing written, symbolic link, non-regular and size refusals, an unwritable
//  folder changing nothing, the order of a switch's and a restore's writes, each crash point's files and mode, and no
//  folder made before the first switch.
//

#import <Foundation/Foundation.h>
#import "../src/Core/ShellTrialFiles.h"
#import "TestHarness.h"

#include <algorithm>
#include <cerrno>
#include <fcntl.h>
#include <fstream>
#include <sstream>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <utility>
#include <vector>

using namespace simplaylist;

namespace {

using Result = ShellTrialFiles::Outcome::Result;

const std::string kLine = shellLayoutLine(ShellElements{});
const std::string kClassic = "splitter vertical style=thin\n simplaylist\n playlist-picker";  // no trailing newline

std::string readBytes(const std::string &path) {
    std::ifstream file(path, std::ios::binary);
    std::stringstream bytes;
    bytes << file.rdbuf();
    return bytes.str();
}

void writeBytes(const std::string &path, const std::string &bytes) {
    std::ofstream file(path, std::ios::binary | std::ios::trunc);
    file << bytes;
}

bool exists(const std::string &path) {
    struct stat info;
    return lstat(path.c_str(), &info) == 0;
}

std::vector<std::string> folderEntries(const std::string &path) {
    std::vector<std::string> names;
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:@(path.c_str()) error:nil]) {
        names.push_back(name.UTF8String);
    }
    std::sort(names.begin(), names.end());
    return names;
}

// A profile folder of its own per test, gone at the end, with its permissions put back first.
struct Profile {
    std::string directory;

    Profile() {
        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
        directory = std::string(path.UTF8String) + "/profile";
        [[NSFileManager defaultManager] createDirectoryAtPath:@(directory.c_str())
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
    }
    ~Profile() {
        chmod(directory.c_str(), 0755);
        chmod((directory + "/simplaylist_shell").c_str(), 0755);
        [[NSFileManager defaultManager] removeItemAtPath:@(directory.c_str()).stringByDeletingLastPathComponent error:nil];
    }
    ShellTrialFiles files() const { return ShellTrialFiles(directory); }
    std::string layout() const { return directory + "/UI-Layout.txt"; }
    std::string folder() const { return directory + "/simplaylist_shell"; }
    std::string saved() const { return folder() + "/UI-Layout.saved.txt"; }
    std::string state() const { return folder() + "/state.txt"; }
    std::string edited() const { return folder() + "/UI-Layout.shell-edited.txt"; }
};

void checkModeImpl(const ShellTrialFiles &files, ShellTrialMode expected, const char *what, const char *file,
                   int line) {
    const ShellTrialMode got = files.mode();
    g_checks++;
    if (got != expected) {
        FAIL_AT(file, line, "%s: got %s, expected %s", what, shellTrialModeName(got), shellTrialModeName(expected));
    }
}
#define checkMode(...) checkModeImpl(__VA_ARGS__, __FILE__, __LINE__)

// The switch and the restore of one layout, byte for byte.
void roundTrip(const std::string &original, const char *what) {
    g_context = std::string("a round trip: ") + what;
    Profile profile;
    writeBytes(profile.layout(), original);
    ShellTrialFiles files = profile.files();
    checkMode(files, ShellTrialMode::Ready, "before");

    const auto switched = files.switchToShell(kLine, 1763500000);
    CHECK(switched.result == Result::Done, "the switch is done");
    CHECK(switched.modeBefore == ShellTrialMode::Ready, "from Ready");
    CHECK(switched.layoutChanged, "the layout changed");
    CHECK(readBytes(profile.layout()) == kLine, "UI-Layout.txt is the line, with no newline");
    CHECK(readBytes(profile.saved()) == original, "the saved copy is the layout byte for byte");
    const auto record = decodeShellTrialRecord(readBytes(profile.state()));
    CHECK(record.has_value() && *record == switched.record, "state.txt holds the record");
    CHECK(record && record->existed && record->savedBytes == original.size(), "it existed, at its size");
    CHECK(record && record->savedSha256 == shellTrialSha256(original), "the saved hash");
    CHECK(record && record->writtenSha256 == shellTrialSha256(kLine), "the written hash");
    CHECK(record && record->switchedAt == 1763500000, "the date");
    checkMode(files, ShellTrialMode::InShell, "after the switch");

    const auto restored = files.restoreLayout();
    CHECK(restored.result == Result::Done, "the restore is done");
    CHECK(restored.modeBefore == ShellTrialMode::InShell, "from InShell");
    CHECK(!restored.keptEdited, "nothing edited to keep");
    CHECK(readBytes(profile.layout()) == original, "UI-Layout.txt is back byte for byte");
    CHECK(!exists(profile.state()), "state.txt is gone");
    CHECK(exists(profile.saved()), "the saved copy stays until the next switch");
    CHECK(!exists(profile.edited()), "no edited copy");
    checkMode(files, ShellTrialMode::Ready, "after the restore");
    CHECK((folderEntries(profile.directory) == std::vector<std::string>{"UI-Layout.txt", "simplaylist_shell"}),
          "no temp file left in the profile");
    CHECK((folderEntries(profile.folder()) == std::vector<std::string>{"UI-Layout.saved.txt"}),
          "no temp file left in the trial's folder");
}

}  // namespace

int main() {
    @autoreleasepool {
        {
            g_context = "the durable write";
            Profile profile;
            std::vector<std::string> trace;
            DurableWriteResult result = writeFileDurably(profile.directory, "a.txt", "one\ntwo", &trace);
            CHECK(result.ok() && result.renamed, "written");
            CHECK(readBytes(profile.directory + "/a.txt") == "one\ntwo", "its bytes");
            CHECK((trace == std::vector<std::string>{"write:a.txt", "fullfsync:a.txt", "rename:a.txt",
                                                     "folder-sync:profile", "read-back:a.txt"}),
                  "temp file, F_FULLFSYNC, rename, folder fsync, read back, in that order");
            CHECK((folderEntries(profile.directory) == std::vector<std::string>{"a.txt"}), "no temp file left");

            result = writeFileDurably(profile.directory, "a.txt", "", nullptr);
            CHECK(result.ok(), "replaced with nothing");
            CHECK(exists(profile.directory + "/a.txt") && readBytes(profile.directory + "/a.txt").empty(), "empty");

            result = writeFileDurably(profile.directory + "/missing", "b.txt", "x", nullptr);
            CHECK(!result.ok() && result.error == ENOENT && !result.renamed && result.stage == "open",
                  "no folder: fails at the open, nothing renamed");

            // A link left under the temp name is removed, never written through.
            const std::string outside = profile.directory + "/outside.txt";
            writeBytes(outside, "untouched");
            symlink(outside.c_str(), (profile.directory + "/.c.txt.simplaylist-tmp").c_str());
            result = writeFileDurably(profile.directory, "c.txt", "new", nullptr);
            CHECK(result.ok(), "written past a link at the temp name");
            CHECK(readBytes(outside) == "untouched", "the link's target untouched");
            CHECK(readBytes(profile.directory + "/c.txt") == "new", "the file written");

            // An unwritable folder leaves the old file.
            writeBytes(profile.directory + "/d.txt", "old");
            chmod(profile.directory.c_str(), 0555);
            result = writeFileDurably(profile.directory, "d.txt", "new", nullptr);
            chmod(profile.directory.c_str(), 0755);
            CHECK(!result.ok() && !result.renamed && result.stage == "open", "refused at the open");
            CHECK(readBytes(profile.directory + "/d.txt") == "old", "the old file stays");

            trace.clear();
            CHECK_EQ(removeFileDurably(profile.directory, "d.txt", &trace), 0, "removed");
            CHECK(!exists(profile.directory + "/d.txt"), "gone");
            CHECK((trace == std::vector<std::string>{"unlink:d.txt", "folder-sync:profile"}), "unlink, then folder fsync");
            CHECK_EQ(removeFileDurably(profile.directory, "d.txt", nullptr), 0, "no file is fine");
        }

        {
            g_context = "reading the layout";
            Profile profile;
            ShellTrialFiles files = profile.files();
            CHECK(files.readLayout().state == ShellFileState::Absent, "no file is a valid state");

            writeBytes(profile.layout(), std::string(65536, 'x'));
            ShellFileRead read = files.readLayout();
            CHECK(read.state == ShellFileState::Present && read.bytes.size() == 65536, "64 KiB exactly is read");
            writeBytes(profile.layout(), std::string(65537, 'x'));
            read = files.readLayout();
            CHECK(read.state == ShellFileState::Refused, "one byte more is refused");
            CHECK(read.reason == "UI-Layout.txt is larger than 64 KiB", "and says why");

            unlink(profile.layout().c_str());
            writeBytes(profile.directory + "/real.txt", "splitter");
            symlink((profile.directory + "/real.txt").c_str(), profile.layout().c_str());
            read = files.readLayout();
            CHECK(read.state == ShellFileState::Refused && read.reason == "UI-Layout.txt is a symbolic link",
                  "a symbolic link is refused");

            unlink(profile.layout().c_str());
            mkdir(profile.layout().c_str(), 0755);
            read = files.readLayout();
            CHECK(read.state == ShellFileState::Refused && read.reason == "UI-Layout.txt isn't a regular file",
                  "a folder is refused");
            rmdir(profile.layout().c_str());

            mkfifo(profile.layout().c_str(), 0644);
            read = files.readLayout();  // must not wait for a writer
            CHECK(read.state == ShellFileState::Refused && read.reason == "UI-Layout.txt isn't a regular file",
                  "a FIFO is refused, without waiting on it");
            unlink(profile.layout().c_str());
        }

        {
            g_context = "no folder until the first switch";
            Profile profile;
            writeBytes(profile.layout(), kClassic);
            ShellTrialFiles files = profile.files();
            (void)files.readLayout();
            (void)files.facts();
            checkMode(files, ShellTrialMode::Ready, "Ready");
            const auto restored = files.restoreLayout();
            CHECK(restored.result == Result::Refused && restored.modeBefore == ShellTrialMode::Ready,
                  "a restore with no switch is refused");
            CHECK(!exists(profile.folder()), "reading the mode and a refused restore make no folder");
            CHECK(readBytes(profile.layout()) == kClassic, "the layout untouched");
            CHECK(files.switchToShell(kLine, 1).result == Result::Done, "the first switch");
            CHECK(exists(profile.folder()), "makes the folder");
        }

        roundTrip(kClassic, "no trailing newline");
        roundTrip("splitter vertical style=thin\r\n simplaylist\r\n playlist-picker\r\n", "CRLF");
        roundTrip("splitter vertical\n simplaylist jl_bind=guid:{x}\n albumart_ext title=\xC3\x9C\xC3\xB1\xC3\xAF \xFF\xFE\n",
                  "non-ASCII and bytes that aren't UTF-8");
        roundTrip("", "an empty file");
        roundTrip(std::string(65536, 'y'), "64 KiB");

        {
            g_context = "a missing original restored as missing";
            Profile profile;
            ShellTrialFiles files = profile.files();
            const auto switched = files.switchToShell(kLine, 7);
            CHECK(switched.result == Result::Done, "switched");
            CHECK(!switched.record.existed && switched.record.savedBytes == 0, "the record says there was none");
            CHECK(exists(profile.saved()) && readBytes(profile.saved()).empty(), "an empty saved copy");
            CHECK(readBytes(profile.layout()) == kLine, "the line written");
            checkMode(files, ShellTrialMode::InShell, "InShell");
            const auto restored = files.restoreLayout();
            CHECK(restored.result == Result::Done && restored.layoutChanged, "restored");
            CHECK(!exists(profile.layout()), "UI-Layout.txt removed again");
            CHECK(!exists(profile.state()), "state.txt gone");
            checkMode(files, ShellTrialMode::Ready, "Ready");
        }

        {
            g_context = "an edited shell layout kept";
            Profile profile;
            writeBytes(profile.layout(), kClassic);
            ShellTrialFiles files = profile.files();
            CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
            const std::string edited = "jl_shell mode=window pages=simplaylist,spectrum sidebar=none";
            writeBytes(profile.layout(), edited);
            checkMode(files, ShellTrialMode::InShellEdited, "InShellEdited");
            const auto restored = files.restoreLayout();
            CHECK(restored.result == Result::Done && restored.keptEdited, "restored, the edit kept");
            CHECK(restored.modeBefore == ShellTrialMode::InShellEdited, "from InShellEdited");
            CHECK(readBytes(profile.edited()) == edited, "UI-Layout.shell-edited.txt holds the edit");
            CHECK(readBytes(profile.layout()) == kClassic, "the layout back");
            checkMode(files, ShellTrialMode::Ready, "Ready");
        }

        {
            g_context = "a missing layout during Back is nothing to keep (N7)";
            Profile profile;
            writeBytes(profile.layout(), kClassic);
            ShellTrialFiles files = profile.files();
            CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
            unlink(profile.layout().c_str());
            checkMode(files, ShellTrialMode::InShellEdited, "InShellEdited");
            const auto restored = files.restoreLayout();
            CHECK(restored.result == Result::Done && !restored.keptEdited, "restored, nothing kept");
            CHECK(!exists(profile.edited()), "no edited copy");
            CHECK(readBytes(profile.layout()) == kClassic, "the layout back");
        }

        {
            g_context = "a damaged copy refused with nothing written";
            Profile profile;
            writeBytes(profile.layout(), kClassic);
            ShellTrialFiles files = profile.files();
            CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
            std::string damaged = readBytes(profile.saved());
            damaged[3] ^= 0x01;  // one byte flipped, as the corrupt_saved fault does
            writeBytes(profile.saved(), damaged);
            const std::string stateBefore = readBytes(profile.state());
            checkMode(files, ShellTrialMode::BackupDamaged, "BackupDamaged");
            std::vector<std::string> trace;
            files.setTraceForTesting(&trace);
            const auto restored = files.restoreLayout();
            CHECK(restored.result == Result::BackupDamaged, "the restore refuses");
            CHECK(restored.reason == "the saved layout doesn't match its checksum", "and says why");
            CHECK(!restored.layoutChanged, "the layout untouched");
            CHECK(trace.empty(), "nothing written");
            CHECK(readBytes(profile.layout()) == kLine, "UI-Layout.txt is still the line");
            CHECK(readBytes(profile.saved()) == damaged, "the saved copy as it was");
            CHECK(readBytes(profile.state()) == stateBefore, "state.txt as it was");
            CHECK(!exists(profile.edited()), "no edited copy");
            CHECK(files.switchToShell(kLine, 2).result == Result::Refused, "a switch refuses too");
            CHECK(trace.empty(), "still nothing written");

            writeBytes(profile.state(), "version=1\nsaved_sha256=nonsense\n");
            checkMode(files, ShellTrialMode::BackupDamaged, "a state.txt that doesn't decode");
            const auto again = files.restoreLayout();
            CHECK(again.result == Result::BackupDamaged && again.reason == "the trial's state.txt can't be read",
                  "refused, and says why");
            CHECK(trace.empty(), "nothing written");

            unlink(profile.saved().c_str());
            writeBytes(profile.state(), stateBefore);
            checkMode(files, ShellTrialMode::BackupDamaged, "the saved copy missing");
            CHECK(files.restoreLayout().result == Result::BackupDamaged, "refused");
            CHECK(trace.empty() && readBytes(profile.layout()) == kLine, "nothing written");
        }

        {
            g_context = "symbolic link and size refusals";
            Profile profile;
            const std::string real = profile.directory + "/elsewhere.txt";
            writeBytes(real, kClassic);
            symlink(real.c_str(), profile.layout().c_str());
            ShellTrialFiles files = profile.files();
            checkMode(files, ShellTrialMode::Error, "a linked layout is an Error");
            CHECK(files.facts().layoutReason == "UI-Layout.txt is a symbolic link", "with its reason");
            auto switched = files.switchToShell(kLine, 1);
            CHECK(switched.result == Result::Refused && switched.reason == "UI-Layout.txt is a symbolic link",
                  "the switch refuses, with the reason");
            CHECK(!exists(profile.folder()), "no folder made");
            CHECK(readBytes(real) == kClassic, "the link's target untouched");

            unlink(profile.layout().c_str());
            writeBytes(profile.layout(), std::string(65537, 'z'));
            checkMode(files, ShellTrialMode::Error, "a layout over 64 KiB is an Error");
            switched = files.switchToShell(kLine, 1);
            CHECK(switched.result == Result::Refused && switched.reason == "UI-Layout.txt is larger than 64 KiB",
                  "the switch refuses, with the reason");
            CHECK(!exists(profile.folder()), "no folder made");

            // A trial folder that is a link isn't written through.
            unlink(profile.layout().c_str());
            writeBytes(profile.layout(), kClassic);
            mkdir((profile.directory + "/other").c_str(), 0755);
            symlink((profile.directory + "/other").c_str(), profile.folder().c_str());
            switched = files.switchToShell(kLine, 1);
            CHECK(switched.result == Result::Failed, "a linked trial folder fails the switch");
            CHECK(folderEntries(profile.directory + "/other").empty(), "nothing written through it");
            CHECK(readBytes(profile.layout()) == kClassic, "the layout untouched");
        }

        {
            g_context = "refused switches";
            Profile profile;
            writeBytes(profile.layout(), "jl_shell mode=tabs");
            ShellTrialFiles files = profile.files();
            checkMode(files, ShellTrialMode::AlreadyShell, "AlreadyShell");
            auto switched = files.switchToShell(kLine, 1);
            CHECK(switched.result == Result::Refused && switched.reason == "the layout already uses JL Shell",
                  "a layout that already uses the shell");
            CHECK(!exists(profile.folder()), "nothing written");

            writeBytes(profile.layout(), kClassic);
            CHECK(files.switchToShell("simplaylist", 1).result == Result::Refused, "a line that isn't the shell");
            CHECK(files.switchToShell("jl_shell\n simplaylist", 1).result == Result::Refused, "more than one line");
            CHECK(files.switchToShell("jl_shell title=\xC3\x9C", 1).result == Result::Refused, "not ASCII");
            CHECK(files.switchToShell("", 1).result == Result::Refused, "an empty line");
            CHECK(!exists(profile.folder()), "nothing written");

            CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
            switched = files.switchToShell(kLine, 2);
            CHECK(switched.result == Result::Refused && switched.modeBefore == ShellTrialMode::InShell,
                  "a second switch from InShell");
            CHECK(readBytes(profile.saved()) == kClassic, "the saved copy kept");
        }

        {
            g_context = "an unwritable folder changes nothing";
            Profile profile;
            writeBytes(profile.layout(), kClassic);
            ShellTrialFiles files = profile.files();

            chmod(profile.directory.c_str(), 0555);
            auto switched = files.switchToShell(kLine, 1);
            chmod(profile.directory.c_str(), 0755);
            CHECK(switched.result == Result::Failed && !switched.layoutChanged, "a read-only profile: no folder");
            CHECK(!exists(profile.folder()), "no folder");
            CHECK(readBytes(profile.layout()) == kClassic, "the layout untouched");

            mkdir(profile.folder().c_str(), 0555);
            switched = files.switchToShell(kLine, 1);
            chmod(profile.folder().c_str(), 0755);
            CHECK(switched.result == Result::Failed && !switched.layoutChanged, "a read-only trial folder");
            CHECK(folderEntries(profile.folder()).empty(), "nothing saved, no record");
            CHECK(readBytes(profile.layout()) == kClassic, "the layout untouched");

            // The saved copy and the record go in, then the layout can't: the record goes again.
            chmod(profile.directory.c_str(), 0555);
            switched = files.switchToShell(kLine, 1);
            chmod(profile.directory.c_str(), 0755);
            CHECK(switched.result == Result::Failed && !switched.layoutChanged, "the layout can't be written");
            CHECK(switched.reason.find("UI-Layout.txt: open failed") == 0, "and says which step");
            CHECK(!exists(profile.state()), "state.txt removed again");
            CHECK(readBytes(profile.layout()) == kClassic, "the layout untouched");
            CHECK((folderEntries(profile.directory) == std::vector<std::string>{"UI-Layout.txt", "simplaylist_shell"}),
                  "no temp file in the profile");
            checkMode(files, ShellTrialMode::Ready, "Ready");

            // A restore that can't write the layout leaves the switch as it was.
            CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
            chmod(profile.directory.c_str(), 0555);
            const auto restored = files.restoreLayout();
            chmod(profile.directory.c_str(), 0755);
            CHECK(restored.result == Result::Failed && !restored.layoutChanged, "the restore fails");
            CHECK(readBytes(profile.layout()) == kLine, "the line still in place");
            CHECK(exists(profile.state()), "the record kept");
            checkMode(files, ShellTrialMode::InShell, "still InShell, so Back can try again");
        }

        {
            g_context = "the write order";
            Profile profile;
            writeBytes(profile.layout(), kClassic);
            ShellTrialFiles files = profile.files();
            std::vector<std::string> trace;
            files.setTraceForTesting(&trace);
            // What each step has left on disk when it's done.
            std::vector<std::string> seen;
            files.setStepHook([&](ShellTrialStep step) {
                const bool saved = exists(profile.saved()), state = exists(profile.state());
                const std::string layout = readBytes(profile.layout());
                seen.push_back(std::string(shellTrialStepName(step)) + (saved ? " saved" : "") + (state ? " state" : "") +
                               (layout == kLine ? " line" : layout == kClassic ? " classic" : " other"));
                return true;
            });
            CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
            const std::vector<std::string> switchTrace = {
                "mkdir:simplaylist_shell", "folder-sync:profile",
                "write:UI-Layout.saved.txt", "fullfsync:UI-Layout.saved.txt", "rename:UI-Layout.saved.txt",
                "folder-sync:simplaylist_shell", "read-back:UI-Layout.saved.txt",
                "write:state.txt", "fullfsync:state.txt", "rename:state.txt", "folder-sync:simplaylist_shell",
                "read-back:state.txt",
                "write:UI-Layout.txt", "fullfsync:UI-Layout.txt", "rename:UI-Layout.txt", "folder-sync:profile",
                "read-back:UI-Layout.txt",
            };
            CHECK(trace == switchTrace, "the saved copy, then the record, each durable, before the layout is replaced");
            CHECK((seen == std::vector<std::string>{"after_saved saved classic", "after_state saved state classic",
                                                    "after_layout saved state line"}),
                  "what each step leaves");

            trace.clear();
            seen.clear();
            writeBytes(profile.layout(), "jl_shell mode=tabs");
            CHECK(files.restoreLayout().result == Result::Done, "restored");
            const std::vector<std::string> restoreTrace = {
                "write:UI-Layout.shell-edited.txt", "fullfsync:UI-Layout.shell-edited.txt",
                "rename:UI-Layout.shell-edited.txt", "folder-sync:simplaylist_shell",
                "read-back:UI-Layout.shell-edited.txt",
                "write:UI-Layout.txt", "fullfsync:UI-Layout.txt", "rename:UI-Layout.txt", "folder-sync:profile",
                "read-back:UI-Layout.txt",
                "unlink:state.txt", "folder-sync:simplaylist_shell",
            };
            CHECK(trace == restoreTrace, "the edited copy, then the layout, then state.txt last");
            CHECK((seen == std::vector<std::string>{"back_after_edited_copy saved state other",
                                                    "back_after_restore saved state classic"}),
                  "what each step leaves");
            if (trace != restoreTrace) {
                for (const std::string &entry : trace) printf("  trace: %s\n", entry.c_str());
            }
        }

        {
            g_context = "each crash point";
            // A switch stopped after each of its steps, as a crash there would leave it.
            const std::pair<ShellTrialStep, ShellTrialMode> switchPoints[] = {
                {ShellTrialStep::AfterSaved, ShellTrialMode::Ready},
                {ShellTrialStep::AfterState, ShellTrialMode::OwnLayout},
                {ShellTrialStep::AfterLayout, ShellTrialMode::InShell},
            };
            for (const auto &[stop, expected] : switchPoints) {
                g_context = std::string("each crash point: ") + shellTrialStepName(stop);
                Profile profile;
                writeBytes(profile.layout(), kClassic);
                ShellTrialFiles files = profile.files();
                files.setStepHook([stop = stop](ShellTrialStep step) { return step != stop; });
                CHECK(files.switchToShell(kLine, 1).result == Result::Stopped, "stopped");
                files.setStepHook(nullptr);
                checkMode(files, expected, "the mode the files give");
                const bool lineIn = stop == ShellTrialStep::AfterLayout;
                CHECK(readBytes(profile.layout()) == (lineIn ? kLine : kClassic), "the layout");
                // From each, the next action finishes the round trip.
                if (lineIn) {
                    CHECK(files.restoreLayout().result == Result::Done, "Back works");
                } else {
                    CHECK(files.switchToShell(kLine, 2).result == Result::Done, "a new switch works");
                    CHECK(files.restoreLayout().result == Result::Done, "and Back after it");
                }
                CHECK(readBytes(profile.layout()) == kClassic, "the layout back");
                checkMode(files, ShellTrialMode::Ready, "Ready");
            }

            g_context = "each crash point: back_after_edited_copy";
            {
                Profile profile;
                writeBytes(profile.layout(), kClassic);
                ShellTrialFiles files = profile.files();
                CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
                writeBytes(profile.layout(), "jl_shell mode=tabs");
                files.setStepHook([](ShellTrialStep step) { return step != ShellTrialStep::BackAfterEditedCopy; });
                CHECK(files.restoreLayout().result == Result::Stopped, "stopped");
                files.setStepHook(nullptr);
                checkMode(files, ShellTrialMode::InShellEdited, "the edit still in place");
                CHECK(readBytes(profile.edited()) == "jl_shell mode=tabs", "and kept");
                CHECK(files.restoreLayout().result == Result::Done, "Back again");
                CHECK(readBytes(profile.layout()) == kClassic, "the layout back");
                CHECK(readBytes(profile.edited()) == "jl_shell mode=tabs", "the edit still kept");
            }

            g_context = "each crash point: back_after_restore";
            {
                Profile profile;
                writeBytes(profile.layout(), kClassic);
                ShellTrialFiles files = profile.files();
                CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
                files.setStepHook([](ShellTrialStep step) { return step != ShellTrialStep::BackAfterRestore; });
                CHECK(files.restoreLayout().result == Result::Stopped, "stopped");
                files.setStepHook(nullptr);
                checkMode(files, ShellTrialMode::OwnLayout, "the layout restored, state.txt still there");
                CHECK(readBytes(profile.layout()) == kClassic, "the layout back");
                CHECK(exists(profile.state()), "state.txt there");
                CHECK(files.restoreLayout().result == Result::Refused, "nothing left to restore");
                const auto switched = files.switchToShell(kLine, 3);
                CHECK(switched.result == Result::Done && switched.modeBefore == ShellTrialMode::OwnLayout,
                      "the next switch replaces the record");
                CHECK(switched.record.switchedAt == 3, "with its own date");
                CHECK(files.restoreLayout().result == Result::Done, "and Back");
                CHECK(readBytes(profile.layout()) == kClassic, "the layout back");
            }

            g_context = "each crash point: back_after_restore with no original";
            {
                Profile profile;
                ShellTrialFiles files = profile.files();
                CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
                files.setStepHook([](ShellTrialStep step) { return step != ShellTrialStep::BackAfterRestore; });
                CHECK(files.restoreLayout().result == Result::Stopped, "stopped");
                files.setStepHook(nullptr);
                checkMode(files, ShellTrialMode::OwnLayout, "no layout file, as before the switch");
            }
        }

        {
            g_context = "no local profile";
            ShellTrialFiles files{std::string()};
            checkMode(files, ShellTrialMode::Error, "an Error");
            CHECK(files.facts().layoutReason == "the foobar2000 profile isn't a local folder", "with its reason");
            std::vector<std::string> trace;
            files.setTraceForTesting(&trace);
            CHECK(files.switchToShell(kLine, 1).result == Result::Refused, "a switch is refused");
            CHECK(files.restoreLayout().result == Result::Refused, "a restore is refused");
            CHECK(trace.empty(), "nothing written");
        }

        {
            g_context = "a profile path with a trailing slash";
            Profile profile;
            writeBytes(profile.layout(), kClassic);
            ShellTrialFiles files(profile.directory + "/");
            CHECK(files.layoutPath() == profile.layout(), "the same paths");
            CHECK(files.switchToShell(kLine, 1).result == Result::Done, "switched");
            CHECK(files.restoreLayout().result == Result::Done, "restored");
            CHECK(readBytes(profile.layout()) == kClassic, "the layout back");
        }
    }
    TEST_MAIN_END();
}
