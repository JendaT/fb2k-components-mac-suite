//
//  IntakeSetupFilesTests.mm
//  foo_jl_intake_mac
//
//  The setup sheet's part of the disk (Core/IntakeSetupFiles.h): what is at
//  a path, the spec files (O_EXCL, mode 0600, the dead-pid sweep), and the
//  folders of a library. Files go to temp folders only.
//
// TEST_DEPS: src/Core/IntakeSetupSpec.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeSetupFiles.h"
#include "MockCliSupport.h"
#include "TestHarness.h"

#include <spawn.h>

using namespace intake;

namespace {

// A pid that existed and has been reaped.
pid_t deadPid() {
    pid_t pid = 0;
    char *argv[] = {(char *)"/usr/bin/true", nullptr};
    char *envp[] = {nullptr};
    if (posix_spawn(&pid, "/usr/bin/true", nullptr, nullptr, argv, envp) != 0) return 0;
    int status = 0;
    waitpid(pid, &status, 0);
    return pid;
}

} // anonymous namespace

static void testDiskFacts() {
    g_context = "disk";
    const std::string dir = mock::newDir("disk");
    const std::string file = dir + "/journal.ndjson";
    mock::writeFile(file, "x");
    const std::vector<MountEntry> none;
    CHECK(diskFactFor(dir, none, diskKindOf).kind == DiskKind::Folder && diskFactFor(dir, none, diskKindOf).unmountedVolume.empty(), "a folder");
    CHECK(diskFactFor(file, none, diskKindOf).kind == DiskKind::Other, "a file");
    CHECK(diskFactFor(dir + "/missing", none, diskKindOf).kind == DiskKind::Missing, "missing");
    CHECK(diskFactFor(file + "/below", none, diskKindOf).kind == DiskKind::Missing, "below a file: missing (ENOTDIR)");

    // An entry that exists in /Volumes (the boot volume's link, usually):
    // without it in the mount table nothing is stat'ed.
    std::string present;
    for (const std::string &name : mock::listDir("/Volumes")) {
        if (!name.empty() && name[0] != '.') {
            present = name;
            break;
        }
    }
    if (!present.empty()) {
        DiskFact fact = diskFactFor("/Volumes/" + present, none, diskKindOf);
        CHECK(fact.unmountedVolume == present && fact.kind == DiskKind::Missing,
              "a volume missing from the mount table: not stat'ed, though the entry exists");
    }
}

static void testSpecFiles() {
    g_context = "spec-files";
    const pid_t self = getpid();
    const std::string base = mock::newDir("spec");
    const std::string dir = base + "/cache";  // made by the first write
    std::string error;
    const std::string name = setupSpecFileName(self, 1);
    CHECK(writeSetupSpecFile(dir, name, "{\"a\":1}", error) && error.empty(), "written");
    struct stat st;
    CHECK(stat(dir.c_str(), &st) == 0 && (st.st_mode & 0777) == 0700, "the folder is made 0700");
    CHECK(stat((dir + "/" + name).c_str(), &st) == 0 && (st.st_mode & 0777) == 0600, "the file is 0600");
    CHECK(mock::readFile(dir + "/" + name) == "{\"a\":1}", "its content");
    CHECK(!writeSetupSpecFile(dir, name, "{\"b\":2}", error) && !error.empty(), "O_EXCL: never over a file");
    CHECK(mock::readFile(dir + "/" + name) == "{\"a\":1}", "the first content stays");
    CHECK(!writeSetupSpecFile(dir, "spec.json", "{}", error), "only setup spec file names");
    CHECK(!writeSetupSpecFile("", setupSpecFileName(self, 2), "{}", error), "no folder");
    symlink((dir + "/target").c_str(), (dir + "/" + setupSpecFileName(self, 3)).c_str());
    CHECK(!writeSetupSpecFile(dir, setupSpecFileName(self, 3), "{}", error) && !mock::fileExists(dir + "/target"),
          "never through a symlink");
    unlink((dir + "/" + setupSpecFileName(self, 3)).c_str());

    const pid_t dead = deadPid();
    CHECK(dead > 0 && mock::pidGone(dead), "a dead pid for the sweep");
    const std::string deadName = setupSpecFileName(dead, 99);
    mock::writeFile(dir + "/" + deadName, "{}", 0600);
    mock::writeFile(dir + "/" + setupSpecFileName(1, 5), "{}", 0600);  // launchd: alive (EPERM)
    mock::writeFile(dir + "/" + deadName + ".bak", "{}", 0600);
    mock::writeFile(dir + "/intake-" + std::to_string(dead) + "-1-1.out", "", 0600);
    mkdir((dir + "/" + setupSpecFileName(dead, 100)).c_str(), 0700);
    CHECK_EQ(sweepSetupSpecFiles(dir), 1, "one file swept");
    CHECK(!mock::fileExists(dir + "/" + deadName), "the dead pid's file is gone");
    CHECK(mock::fileExists(dir + "/" + name), "this process's file stays");
    CHECK(mock::fileExists(dir + "/" + setupSpecFileName(1, 5)), "a live pid's file stays");
    CHECK(mock::fileExists(dir + "/" + deadName + ".bak") &&
              mock::fileExists(dir + "/intake-" + std::to_string(dead) + "-1-1.out"),
          "other names stay");
    CHECK(mock::fileExists(dir + "/" + setupSpecFileName(dead, 100)), "a folder with the name stays");
    CHECK_EQ(sweepSetupSpecFiles(base + "/missing"), 0, "a missing folder: nothing");

    CHECK(removeSetupSpecFile(dir, name) && !mock::fileExists(dir + "/" + name), "removed");
    CHECK(!removeSetupSpecFile(dir, name), "twice: nothing");
    CHECK(!removeSetupSpecFile(dir, deadName + ".bak") && mock::fileExists(dir + "/" + deadName + ".bak"),
          "only spec file names are removed");
}

static void testTopLevelListing() {
    g_context = "listing";
    const std::string root = mock::newDir("listing");
    for (const char *name : {"[Ambient]", "[Jazz]", ".hidden", "@eaDir", "#recycle", "#snapshot", "Artist"}) {
        mkdir((root + "/" + name).c_str(), 0700);
    }
    mock::writeFile(root + "/notes.txt", "x");
    symlink((root + "/[Jazz]").c_str(), (root + "/link").c_str());
    TopLevelListing listing = listTopLevelFolders(root);
    CHECK(listing.ok && listing.error.empty(), "read");
    CHECK(listing.names == std::vector<std::string>({"Artist", "[Ambient]", "[Jazz]"}),
          "folders only, sorted, skipping hidden and NAS names, files and symlinks");
    listing = listTopLevelFolders(root + "/missing");
    CHECK(!listing.ok && !listing.error.empty() && listing.names.empty(), "a missing root");
}

int main(void) {
    @autoreleasepool {
        testDiskFacts();
        testSpecFiles();
        testTopLevelListing();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
