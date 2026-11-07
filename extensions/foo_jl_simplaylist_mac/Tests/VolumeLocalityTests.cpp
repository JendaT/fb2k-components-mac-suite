//
//  VolumeLocalityTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for VolumeLocality: which paths count as local against a made-up mount table, the real
//  table, and on a real tree with symlinks in it the existence check and what a drag start does with
//  each path. Run by Scripts/build.sh.
//

#include "../src/Core/VolumeLocality.h"
#include "TestHarness.h"

#include <cstdio>
#include <cstdlib>
#include <string>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>

using simplaylist::DragOffer;
using simplaylist::dragOffer;
using simplaylist::dragOfferForTrack;
using simplaylist::isOnLocalVolume;
using simplaylist::LocalFile;
using simplaylist::localFileState;
using simplaylist::localFileStateForError;
using simplaylist::mountedVolumes;
using simplaylist::MountedVolume;

namespace {

const std::vector<MountedVolume> kVolumes = {
    {"/", true},
    {"/System/Volumes/Data", true},
    {"/System/Volumes/Preboot", true},
    {"/Volumes/music", false},
    {"/Volumes/usb", true},
    {"/Users/me/share", false},
    {"/Users/me/share/disk", true},
    {"/Users/me/sha\xCC\x81re", false},
    {"/Volumes/usb/sha\xCC\x81re", false},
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
    {"/System/Volumes/Preboot/a.flac", true, "on another local mount"},
    {"/System/Volumes/Data/Volumes/music/a.flac", false, "a share by the data volume's name for /Volumes"},
    {"/System/Volumes/Data/Users/me/share/a.flac", false, "or for /Users"},
    {"/System/volumes/data/Users/me/a.flac", false, "in another case too, and even for a local file"},
    {"/System/Volumes/Data", false, "that volume's own mount point"},
    {"/System/Volumes/Data2/a.flac", true, "a name that only starts like it"},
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
    {"//Volumes/music/a.flac", false, "a doubled slash, which the kernel reads as one"},
    {"//Volumes/usb/a.flac", false, "and the same for a local disk"},
    {"//Users/me/a.flac", false, "and a local folder: it's no answer, whatever's there"},
    {"/Users/me//share/a.flac", false, "a doubled slash on the way to a share mounted under a local folder"},
    {"/Users//me/share/a.flac", false, "earlier on the way"},
    {"/Users/me/share//a.flac", false, "after the mount point"},
    {"/System/Volumes//Data/Users/me/share/a.flac", false, "in the data volume's own name"},
    {"/Users/me/a.flac/", false, "a slash at the end"},
    {"/", false, "the root: nothing after its slash"},
    {"/Users/me/sha\xCC\x81re/a.flac", false, "a share under a local folder, with a name in one form"},
    {"/Users/me/sh\xC3\xA1re/a.flac", true, "in the other form it gets past the text: what's left, says the header"},
    {"/Volumes/usb/sha\xCC\x81re/a.flac", false, "a share under a local disk in /Volumes, with a name in one form"},
    {"/Volumes/usb/sh\xC3\xA1re/a.flac", true, "in the other form it gets past the text there too"},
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
    CHECK(localFileState(under("real/a.flac").c_str()) == LocalFile::there, "a file that's there");
    CHECK(localFileState(under("real/none.flac").c_str()) == LocalFile::missing, "a file that isn't");
    CHECK(localFileState(under("none/none.flac").c_str()) == LocalFile::missing, "nor its directory");
    CHECK(localFileState(under("real/a.flac/none.flac").c_str()) == LocalFile::missing, "a file where a directory should be");

    // Followed, the second would be missing and the last there: not following is what's being checked here.
    CHECK_EQ(symlink(under("real").c_str(), under("link").c_str()), 0, "the test's link");
    CHECK(localFileState(under("link/a.flac").c_str()) == LocalFile::noAnswer, "a symlink on the way, to something there");
    CHECK(localFileState(under("link/none.flac").c_str()) == LocalFile::noAnswer, "and to nothing");
    CHECK_EQ(symlink(under("nowhere").c_str(), under("dangling").c_str()), 0, "the test's other link");
    CHECK(localFileState(under("dangling/a.flac").c_str()) == LocalFile::noAnswer, "a dangling link on the way");
    CHECK(localFileState(under("dangling").c_str()) == LocalFile::noAnswer, "or as the file");
    CHECK_EQ(symlink(under("real/a.flac").c_str(), under("filelink").c_str()), 0, "the test's link to a file");
    CHECK(localFileState(under("filelink").c_str()) == LocalFile::noAnswer, "a link to a file: a stat of its URL would follow it");

    // Not known gone: only the two errors that say so count as missing.
    CHECK_EQ(mkdir(under("sealed").c_str(), 0700), 0, "the test's closed folder");
    write(under("sealed/a.flac"));
    CHECK_EQ(chmod(under("sealed").c_str(), 0), 0, "closed");
    CHECK(localFileState(under("sealed/a.flac").c_str()) == LocalFile::noAnswer, "in a folder that can't be searched");
    const std::string tooLong = under(std::string(300, 'x').c_str());
    CHECK(localFileState(tooLong.c_str()) == LocalFile::noAnswer, "a name too long");
}

void testErrors() {
    g_context = "what each error says";
    const struct {
        int error;
        LocalFile state;
        const char *what;
    } rows[] = {
        {ENOENT, LocalFile::missing, "no such file"},
        {ENOTDIR, LocalFile::missing, "a file where a folder should be"},
        {ELOOP, LocalFile::noAnswer, "a symlink on the way"},
        {EINVAL, LocalFile::noAnswer, "a kernel without the flag"},
        {EACCES, LocalFile::noAnswer, "a folder that can't be searched"},
        {EPERM, LocalFile::noAnswer, "not allowed"},
        {EIO, LocalFile::noAnswer, "an I/O error"},
        {ENAMETOOLONG, LocalFile::noAnswer, "a name too long"},
        {ETIMEDOUT, LocalFile::noAnswer, "and any other"},
    };
    for (const auto &row : rows) {
        CHECK(localFileStateForError(row.error) == row.state, row.what);
    }
}

void testDragOffer() {
    g_context = "what a drag start offers";
    const auto offer = [](const char *name, const std::vector<MountedVolume> &volumes) {
        return dragOffer(under(name).c_str(), volumes);
    };
    const std::vector<MountedVolume> local = {{"/", true}};
    CHECK(offer("real/a.flac", local) == DragOffer::url, "a local file goes as a URL");
    CHECK(offer("real/none.flac", local) == DragOffer::leaveOut, "a local file that's gone is left out");
    CHECK(offer("none/none.flac", local) == DragOffer::leaveOut, "and with its directory");
    CHECK(offer("link/a.flac", local) == DragOffer::promise, "local by its text, a symlink on the way");
    CHECK(offer("link/none.flac", local) == DragOffer::promise, "and not left out, as it can't be told");
    CHECK(offer("dangling/a.flac", local) == DragOffer::promise, "a dangling link on the way");
    CHECK(offer("dangling", local) == DragOffer::promise, "a dangling link as the file");
    CHECK(offer("filelink", local) == DragOffer::promise, "a link as the file");
    CHECK(offer("sealed/a.flac", local) == DragOffer::promise, "in a folder that can't be searched: not known gone, so it stays in");
    CHECK(offer("sealed/none.flac", local) == DragOffer::promise, "whatever is in there");
    CHECK(offer(std::string(300, 'x').c_str(), local) == DragOffer::promise, "a name too long");

    // A share over the same tree, so a check that ran would find these: a file there, and one that isn't.
    const std::vector<MountedVolume> share = {{"/", true}, {g_root + "/real", false}};
    CHECK(offer("real/a.flac", share) == DragOffer::promise, "on a share");
    CHECK(offer("real/none.flac", share) == DragOffer::promise, "and gone: no check, so not left out");
    CHECK(dragOffer("relative/a.flac", local) == DragOffer::promise, "what the table can't say anything of");
    CHECK(dragOffer((g_root + "//real/a.flac").c_str(), local) == DragOffer::promise, "a doubled slash: no check, so promised");
    CHECK(dragOffer((g_root + "//real/none.flac").c_str(), local) == DragOffer::promise, "and gone: not left out either");
}

void testTrackOffer() {
    g_context = "what a track offers, by the path the host has";
    const std::vector<MountedVolume> local = {{"/", true}};
    const std::string there = under("real/a.flac");
    const std::string gone = under("real/none.flac");
    const std::string fileThere = "file://" + there;
    const std::string fileGone = "file://" + gone;
    const char *macVolume = "mac-volume://0123-4567/Album/a.flac";

    // The display text of a mac-volume path may name another disk that has taken the old name, or a mount that's gone.
    CHECK(dragOfferForTrack(macVolume, there.c_str(), local) == DragOffer::promise, "text naming a local file that's there: not a URL to what may be the wrong file");
    CHECK(dragOfferForTrack(macVolume, gone.c_str(), local) == DragOffer::promise, "text naming a local file that's gone: not left out, the resolver knows better");
    CHECK(dragOfferForTrack(macVolume, "/Volumes/gone/a.flac", local) == DragOffer::promise, "text naming a mount that's gone");

    CHECK(dragOfferForTrack(fileThere.c_str(), there.c_str(), local) == DragOffer::url, "a file:// path goes by what's there");
    CHECK(dragOfferForTrack(fileGone.c_str(), gone.c_str(), local) == DragOffer::leaveOut, "and is left out when gone");
    CHECK(dragOfferForTrack(there.c_str(), there.c_str(), local) == DragOffer::url, "a bare path too");
    CHECK(dragOfferForTrack("mac-volumes://x", there.c_str(), local) == DragOffer::url, "only that scheme");
}

}  // namespace

int main() {
    testTable();
    testRealTable();
    testErrors();

    char temp[] = "/tmp/volume-locality.XXXXXX";
    char *made = mkdtemp(temp);
    CHECK(made != nullptr, "the test's folder");
    // Without the symlinks /tmp and /var are, or the check says no answer for all of it.
    char *real = made ? realpath(made, nullptr) : nullptr;
    if (real) {
        g_root = real;
        CHECK_EQ(mkdir(under("real").c_str(), 0700), 0, "the test's directory");
        testExistenceCheck();
        testDragOffer();
        testTrackOffer();
        unlink(under("link").c_str());
        unlink(under("dangling").c_str());
        unlink(under("filelink").c_str());
        chmod(under("sealed").c_str(), 0700);
        unlink(under("sealed/a.flac").c_str());
        rmdir(under("sealed").c_str());
        unlink(under("real/a.flac").c_str());
        rmdir(under("real").c_str());
        rmdir(real);
        free(real);
    }

    TEST_MAIN_END();
}
