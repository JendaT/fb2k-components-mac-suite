//
//  VolumeLocalityTests.cpp
//  foo_simplaylist_mac
//
//  Unit tests for VolumeLocality: which paths count as local against a made-up list of volumes, by the Mac's rules and
//  Windows', what a drag start does with a local file, and whether a file is the one the host last saw for a track, by its
//  stats. The Mac's own mount table and files are in the component's Tests/VolumeLocalityTests.cpp. Run by Scripts/build.sh.
//

#include "simplaylist/VolumeLocality.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace jl::simplaylist;
using jl::path::Style;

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
    {"/Users/me/share./a.flac", true, "a dot at the end of one is part of it here"},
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
        CHECK_EQ(isOnLocalVolume(row.path, kVolumes, Style::Posix), row.local, row.what);
    }
    CHECK(!isOnLocalVolume("/Users/me/a.flac", {}, Style::Posix), "no table says no");
    CHECK(!isOnLocalVolume("/Users/me/a.flac", {{"/Users", false}, {"/", true}}, Style::Posix), "a share higher up");
}

const std::vector<MountedVolume> kDrives = {
    {"C:\\", true},
    {"M:\\", false},
    {"C:\\Mounts\\nas", false},
    {"C:\\Mounts\\nas\\disk\\", true},
    {"E:\\", true},
    {"E:\\", false},
};

const Row kWindowsRows[] = {
    {"C:\\Music\\a.flac", true, "on a local drive"},
    {"c:\\music\\a.flac", true, "in another case"},
    {"C:/Music/a.flac", true, "with the other separator"},
    {"C:\\", false, "a drive's root: nothing after its separator"},
    {"M:\\a.flac", false, "on a drive that is a share"},
    {"m:/a.flac", false, "in another case and with the other separator"},
    {"D:\\a.flac", false, "a drive that isn't there"},
    {"E:\\a.flac", false, "two volumes on one drive, one of them not local"},
    {"C:\\Mounts\\nas\\a.flac", false, "on a share in a folder"},
    {"C:/MOUNTS/Nas/a.flac", false, "spelled otherwise"},
    {"C:\\Mounts\\nas2\\a.flac", true, "a folder that only starts like it"},
    {"C:\\Mounts\\nas\\disk\\a.flac", true, "a local disk under a share: the deepest decides"},
    {"C:\\Music\\..\\Mounts\\nas\\a.flac", false, "dot dot could lead anywhere"},
    {"C:\\.\\a.flac", false, "a dot too"},
    {"C:\\Music\\\\a.flac", false, "a doubled separator"},
    {"C:\\Music\\", false, "a separator at the end"},
    {"C:\\Music\\a..flac", true, "dots in a name are a name"},
    {"C:\\Music\\.hidden\\a b.flac", true, "and so are a dot at its start and a space in it"},
    {"C:\\Mounts\\nas.\\a.flac", false, "Windows drops a dot at a name's end: this is the share"},
    {"C:\\Mounts.\\nas\\a.flac", false, "earlier on the way too"},
    {"C:/Mounts/nas.", false, "and at the end"},
    {"C:\\Mounts\\nas ", false, "as it does a space there"},
    {"C:\\Mounts\\nas. .", false, "and several of both"},
    {"\\\\server\\music\\a.flac", false, "a share by its name"},
    {"//server/music/a.flac", false, "with the other separator"},
    {"\\\\?\\C:\\Music\\a.flac", false, "a device path: the text doesn't say"},
    {"\\\\?\\UNC\\server\\music\\a.flac", false, "nor here"},
    {"C:a.flac", false, "a drive with no folder"},
    {"\\Music\\a.flac", false, "a folder with no drive"},
    {"/Users/me/a.flac", false, "a Mac path"},
    {"1:\\a.flac", false, "not a drive's letter"},
    {"", false, "empty"},
};

void testWindowsTable() {
    g_context = "by the drives";
    for (const Row &row : kWindowsRows) {
        CHECK_EQ(isOnLocalVolume(row.path, kDrives, Style::Windows), row.local, row.what);
    }
    CHECK(!isOnLocalVolume("C:\\a.flac", {}, Style::Windows), "no table says no");
}

void testDragOfferFor() {
    g_context = "a local file in a drag";
    CHECK(dragOfferFor(LocalFile::there) == DragOffer::url, "there: its URL");
    CHECK(dragOfferFor(LocalFile::missing) == DragOffer::leaveOut, "gone: left out");
    CHECK(dragOfferFor(LocalFile::noAnswer) == DragOffer::promise, "not known: promised");
    CHECK(isMacVolumePath("mac-volume://0123-4567/Album/a.flac"), "a path by the volume's id");
    CHECK(!isMacVolumePath("mac-volumes://x") && !isMacVolumePath("file:///a.flac") && !isMacVolumePath(""), "only that scheme");
}

// A time in the host's units, from seconds and nanoseconds since 1970.
uint64_t hostTime(int64_t seconds, int64_t nanoseconds) {
    return kHostTimeAtUnixEpoch + (uint64_t)seconds * kHostTimeSecond + (uint64_t)nanoseconds / 100;
}

void testHostStatsRule() {
    g_context = "a file against the host's stats for the track";
    const int64_t at = 1700000000;  // 2023
    const HostFileStats host{4096, hostTime(at, 250000000)};
    const struct {
        uint64_t size;
        int64_t seconds;
        int64_t nanoseconds;
        bool match;
        const char *what;
    } rows[] = {
        {4096, at, 250000000, true, "the same size and time, to 100 ns"},
        {4096, at, 250000099, true, "under 100 ns apart is the same in the host's units"},
        {4096, at, 0, true, "a time kept to the second on one side, a quarter second off"},
        {4096, at, 999999999, true, "and just under a second after the host's"},
        {4096, at + 1, 249999999, true, "just under a second either way"},
        {4096, at + 1, 250000000, false, "a second apart is another time"},
        {4096, at - 1, 250000000, false, "either way"},
        {4096, at - 3600, 250000000, false, "an hour before"},
        {4095, at, 250000000, false, "a byte shorter is another file"},
        {8192, at, 250000000, false, "and longer"},
        {0, at, 250000000, false, "and empty"},
    };
    for (const auto &row : rows) {
        CHECK(fileMatchesHostStats(row.size, row.seconds, row.nanoseconds, host) == row.match, row.what);
    }
    CHECK(!fileMatchesHostStats(4096, at, 250000000, HostFileStats{}), "with no stats from the host, no file is the track's");
    CHECK(!fileMatchesHostStats(4096, at, 250000000, HostFileStats{4096, 0}), "nor with no time");
    CHECK(!fileMatchesHostStats(UINT64_MAX, at, 250000000, HostFileStats{UINT64_MAX, host.timestamp}), "nor with no size");
    CHECK(!HostFileStats{}.known(), "the defaults are the host's none");

    // Times as a damaged file or host entry could have them, at the ends of what each side can say.
    const HostFileStats first{4096, 1}, last{4096, UINT64_MAX};
    CHECK(fileMatchesHostStats(4096, -11644473600, 0, first), "1601, a unit from the host's first");
    CHECK(fileMatchesHostStats(4096, -11644473601, 200, first), "and the second before it");
    CHECK(!fileMatchesHostStats(4096, -11644473601, 100, first), "but no further");
    CHECK(fileMatchesHostStats(4096, 1833029933770, 955161500, last), "the host's last");
    CHECK(!fileMatchesHostStats(4096, INT64_MAX, 0, last) && !fileMatchesHostStats(4096, INT64_MIN, 0, first), "a time past it");
}

}  // namespace

int main() {
    testTable();
    testWindowsTable();
    testDragOfferFor();
    testHostStatsRule();
    TEST_MAIN_END();
}
