//
//  VolumeLocalityTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for VolumeLocality: which paths count as local against a made-up mount table, the real
//  table, and the existence check on a real tree with a symlink in it. Run by Scripts/build.sh.
//

#include "../src/Core/VolumeLocality.h"
#include "TestHarness.h"

#include <cstdio>
#include <cstdlib>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

using simplaylist::isOnLocalVolume;
using simplaylist::localFileIsMissing;
using simplaylist::mountedVolumes;
using simplaylist::MountedVolume;

namespace {

const std::vector<MountedVolume> kVolumes = {
    {"/", true},
    {"/System/Volumes/Data", true},
    {"/Volumes/music", false},
    {"/Volumes/usb", true},
    {"/Users/me/share", false},
    {"/Users/me/share/disk", true},
    {"/stacked", true},
    {"/stacked", false},
};

struct Row {
    const char *path;
    bool local;
    const char *what;
};

const Row kRows[] = {
    {"/Users/me/Music/a.flac", true, "on the boot volume"},
    {"/System/Volumes/Data/a.flac", true, "on another local mount"},
    {"/Volumes/usb/a.flac", true, "on a local disk under /Volumes"},
    {"/Volumes/usb", true, "the mount point itself"},
    {"/Volumes/music/a.flac", false, "on a share"},
    {"/Volumes/music", false, "a share's mount point"},
    {"/VOLUMES/Music/a.flac", false, "a share in another case"},
    {"/Volumes/music2/a.flac", false, "a name that only starts like a mount, under /Volumes"},
    {"/Volumes/usb2/a.flac", false, "not the local disk either"},
    {"/Volumes/gone/a.flac", false, "a mount that's gone"},
    {"/Volumes/Hudba\xC3\xA1/a.flac", false, "a mount under /Volumes whose name is in another form"},
    {"/Users/me/share/a.flac", false, "a share mounted under a local folder"},
    {"/Users/me/share2/a.flac", true, "a local folder that only starts like it"},
    {"/Users/me/share/disk/a.flac", true, "a local mount under a share: the deepest decides"},
    {"/stacked/a.flac", false, "two mounts on one point, one of them not local"},
    {"/Users/../Volumes/music/a.flac", false, "dot dot could lead anywhere"},
    {"/Users/./a.flac", false, "a dot too"},
    {"/Users/me/..", false, "dot dot at the end"},
    {"/Users/me/a..flac", true, "dots in a name are a name"},
    {"/Users/me/.hidden/a.flac", true, "and so is a dot at the start of one"},
    {"Users/me/a.flac", false, "not absolute"},
    {"", false, "empty"},
};

void testTable() {
    g_context = "by the table";
    for (const Row &row : kRows) {
        CHECK_EQ(isOnLocalVolume(row.path, kVolumes), row.local, row.what);
    }
    CHECK(!isOnLocalVolume("/Users/me/a.flac", {}), "no table says no");
    CHECK(!isOnLocalVolume("/Users/me/a.flac", {{"/Users", false}, {"/", true}}), "a share higher up");
}

void testRealTable() {
    g_context = "the real table";
    const std::vector<MountedVolume> real = mountedVolumes();
    bool rootIsLocal = false;
    for (const MountedVolume &volume : real) {
        if (volume.mountPoint == "/") rootIsLocal = volume.local;
    }
    CHECK(rootIsLocal, "the root is there, and local");
    CHECK(isOnLocalVolume("/Library/a.flac", real), "so a path on it is");
}

std::string g_root;

std::string under(const char *name) {
    return g_root + "/" + name;
}

void write(const std::string &path) {
    FILE *f = fopen(path.c_str(), "w");
    CHECK(f != nullptr, "the test's file");
    if (f) fclose(f);
}

void testExistenceCheck() {
    g_context = "the existence check";
    write(under("real/a.flac"));
    CHECK(!localFileIsMissing(under("real/a.flac").c_str()), "a file that's there");
    CHECK(localFileIsMissing(under("real/none.flac").c_str()), "a file that isn't");
    CHECK(localFileIsMissing(under("none/none.flac").c_str()), "nor its directory");
    CHECK(localFileIsMissing(under("real/a.flac/none.flac").c_str()), "a file where a directory should be");

    // Followed, the last two would both be missing: not following is what's being checked here.
    CHECK_EQ(symlink(under("real").c_str(), under("link").c_str()), 0, "the test's link");
    CHECK(!localFileIsMissing(under("link/a.flac").c_str()), "a symlink on the way, to something there");
    CHECK(!localFileIsMissing(under("link/none.flac").c_str()), "and to nothing: not followed, so no answer");
    CHECK_EQ(symlink(under("nowhere").c_str(), under("dangling").c_str()), 0, "the test's other link");
    CHECK(!localFileIsMissing(under("dangling/a.flac").c_str()), "a dangling link on the way");
    CHECK(!localFileIsMissing(under("dangling").c_str()), "or as the file: it's there, and it's where a stat of it stops");
}

}  // namespace

int main() {
    testTable();
    testRealTable();

    char temp[] = "/tmp/volume-locality.XXXXXX";
    char *made = mkdtemp(temp);
    CHECK(made != nullptr, "the test's folder");
    // Without the symlinks /tmp and /var are, or the check says no answer for all of it.
    char *real = made ? realpath(made, nullptr) : nullptr;
    if (real) {
        g_root = real;
        CHECK_EQ(mkdir(under("real").c_str(), 0700), 0, "the test's directory");
        testExistenceCheck();
        unlink(under("link").c_str());
        unlink(under("dangling").c_str());
        unlink(under("real/a.flac").c_str());
        rmdir(under("real").c_str());
        rmdir(real);
        free(real);
    }

    TEST_MAIN_END();
}
