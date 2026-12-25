//
//  VolumeLocalityTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for the Mac's part of VolumeLocality: the real mount table, and on a real tree with symlinks in it the
//  existence check and what a drag start does with each path. And whether a file is the one the host last saw for a
//  track, by its stats. The rules alone are in core/simplaylist/tests/VolumeLocalityTests.cpp. Run by Scripts/build.sh.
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
using simplaylist::fileAtPathMatchesHostStats;
using simplaylist::HostFileStats;
using simplaylist::kHostTimeAtUnixEpoch;
using simplaylist::kHostTimeSecond;
using simplaylist::isOnLocalVolume;
using simplaylist::LocalFile;
using simplaylist::localFileState;
using simplaylist::localFileStateForError;
using simplaylist::mountedVolumes;
using simplaylist::MountedVolume;

namespace {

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

// A time in the host's units, from seconds and nanoseconds since 1970.
uint64_t hostTime(int64_t seconds, long nanoseconds) {
    return kHostTimeAtUnixEpoch + (uint64_t)seconds * kHostTimeSecond + (uint64_t)nanoseconds / 100;
}

// A file of size bytes at path, last modified at seconds and nanoseconds since 1970.
void writeFile(const std::string &path, size_t size, int64_t seconds, long nanoseconds) {
    FILE *f = fopen(path.c_str(), "w");
    CHECK(f != nullptr, "the test's file");
    if (!f) return;
    for (size_t i = 0; i < size; i++) fputc('x', f);
    fclose(f);
    const struct timespec times[2] = {{(time_t)seconds, nanoseconds}, {(time_t)seconds, nanoseconds}};
    CHECK_EQ(utimensat(AT_FDCWD, path.c_str(), times, 0), 0, "its time set");
}

void testHostStatsOnFiles() {
    g_context = "a file at a path against the host's stats";
    const int64_t at = 1700000000;
    writeFile(under("real/track.flac"), 100, at, 500000000);
    const HostFileStats seen{100, hostTime(at, 500000000)};
    CHECK(fileAtPathMatchesHostStats(under("real/track.flac").c_str(), seen), "the file the host saw");
    CHECK(!fileAtPathMatchesHostStats(under("real/track.flac").c_str(), HostFileStats{101, seen.timestamp}),
          "with another size, not");
    CHECK(!fileAtPathMatchesHostStats(under("real/track.flac").c_str(), HostFileStats{100, hostTime(at - 60, 0)}),
          "with another time, not");
    CHECK(!fileAtPathMatchesHostStats(under("real/track.flac").c_str(), HostFileStats{}), "nor with no stats");

    // Another disk's file under the old name: the same path after a remount, other contents.
    writeFile(under("real/other.flac"), 100, at + 86400, 0);
    CHECK(!fileAtPathMatchesHostStats(under("real/other.flac").c_str(), seen), "a file of the same size but another time");
    writeFile(under("real/longer.flac"), 2000, at, 500000000);
    CHECK(!fileAtPathMatchesHostStats(under("real/longer.flac").c_str(), seen), "one of the same time but another size");
    CHECK(!fileAtPathMatchesHostStats(under("real/gone.flac").c_str(), seen), "nothing there");
    CHECK(!fileAtPathMatchesHostStats(under("real").c_str(), HostFileStats{seen.size, seen.timestamp}), "a folder");

    // A symlink is followed, as AppKit's stat of the URL follows it.
    CHECK_EQ(symlink(under("real/track.flac").c_str(), under("tracklink").c_str()), 0, "the test's link to the file");
    CHECK(fileAtPathMatchesHostStats(under("tracklink").c_str(), seen), "through a link, the file it leads to");

    unlink(under("tracklink").c_str());
    unlink(under("real/track.flac").c_str());
    unlink(under("real/other.flac").c_str());
    unlink(under("real/longer.flac").c_str());
}

}  // namespace

int main() {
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
        testHostStatsOnFiles();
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
