//
//  IntakeTagAddressTests.mm
//  foo_jl_intake_mac
//
//  Unit tests for IntakeTagAddress (tag plan Part 1, step 1): the budgets of
//  the tag calls (every read killed at 5 min, the 60 s report only for an
//  offline read by a listed id, a tag write reported at 10 s), the release
//  dir mapped into the CLI's namespace (share link, second mount, prefix
//  pair backwards, NFC) and refused in an income folder, the income guard
//  list, and when Find intake record for this folder… is offered.
//  Synthetic paths only.
//
//  Compiled standalone under ASan+UBSan; see Scripts/run_tests.sh.
//
// TEST_DEPS: src/Core/IntakePath.mm src/Core/IntakeMountAliases.mm src/Core/IntakeWatchSet.mm
// TEST_DEPS: src/Core/IntakeSettingsParse.mm src/Core/IntakeCommandArgs.mm src/Core/IntakeSemver.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeTagAddress.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace intake;

namespace {

LibraryPrefix pair(const char *from, const char *to) {
    LibraryPrefix p;
    p.from = from;
    p.to = to;
    p.check = PrefixPairCheck::Ok;
    return p;
}

MountEntry smb(const char *point, const char *source) {
    MountEntry m;
    m.mountPoint = point;
    m.source = source;
    m.fsType = "smbfs";
    m.local = false;
    return m;
}

MountEntry local(const char *point) {
    MountEntry m;
    m.mountPoint = point;
    m.source = "/dev/disk3s1";
    m.fsType = "apfs";
    return m;
}

// The share mounted twice (LAN and VPN), the library pair on its first mount.
CliPathMapping twoMounts() {
    CliPathMapping m;
    m.prefix = pair("/volume1/music", "/Volumes/music");
    m.mounts = {local("/"), smb("/Volumes/music", "//user@server.example/music"),
                smb("/Volumes/music-1", "//user@10.0.0.2/music")};
    return m;
}

CliRequest tagsReq(bool offline, std::vector<std::string> ids = {"itk_000a0003"}) {
    CliRequest r;
    r.command = CliCommand::Tags;
    r.ids = std::move(ids);
    r.offline = offline;
    return r;
}

std::string mapped(const std::string &dir, const CliPathMapping &m, const std::vector<std::string> &income = {}) {
    ReleaseDirResult r = releaseDirForCli(dir, m, income);
    return r.status == ReleaseDirStatus::Ok ? r.dir : std::string("<") + r.why + ">";
}

} // namespace

static void testBudgets() {
    g_context = "budgets";
    ProcessLimits base;
    base.budgetSeconds = 7;
    base.termGraceSeconds = 10;
    CHECK_FLOAT_EQ(tagCallLimits(tagsReq(true), base).budgetSeconds, 300, "tags --offline: killed at 5 min");
    CHECK_FLOAT_EQ(tagCallLimits(tagsReq(false), base).budgetSeconds, 300, "tags online: killed at 5 min");
    CliRequest preview;
    preview.command = CliCommand::TagApply;
    preview.ids = {"itk_000a0003"};
    preview.choicesFile = "/tmp/c.json";
    preview.dryRun = true;
    preview.offline = true;
    CHECK_FLOAT_EQ(tagCallLimits(preview, base).budgetSeconds, 300, "tag-apply --dry-run: killed at 5 min");
    CliRequest write = preview;
    write.dryRun = false;
    write.offline = false;
    CHECK_FLOAT_EQ(tagCallLimits(write, base).budgetSeconds, 10, "a real tag-apply: reported at 10 s");
    CliRequest status;
    status.command = CliCommand::Status;
    CHECK_FLOAT_EQ(tagCallLimits(status, base).budgetSeconds, 7, "other commands keep the base budget");
    CHECK_FLOAT_EQ(tagCallLimits(tagsReq(true), base).termGraceSeconds, 10, "the kill graces are kept");
    CHECK_FLOAT_EQ(kTagWriteDeadlineSeconds, 1800, "the tag write's status bar deadline: 30 min");

    CHECK_FLOAT_EQ(tagReportSeconds(tagsReq(true), true), 60, "offline by a listed id: the 60 s line");
    CHECK_FLOAT_EQ(tagReportSeconds(tagsReq(true), false), 0, "an id status no longer lists: no line");
    CHECK_FLOAT_EQ(tagReportSeconds(tagsReq(false), true), 0, "online: no line");
    CliRequest byDir = tagsReq(true, {});
    byDir.releaseDir = "/volume1/music/music.hq/A";
    CHECK_FLOAT_EQ(tagReportSeconds(byDir, true), 0, "by release dir: no line (hashed even offline)");
    CHECK_FLOAT_EQ(tagReportSeconds(preview, true), 60, "Preview offline by a listed id: the 60 s line");
    CHECK_FLOAT_EQ(tagReportSeconds(write, true), 0, "a tag write: never");
}

static void testReleaseDir() {
    g_context = "release-dir";
    const CliPathMapping m = twoMounts();
    CHECK(mapped("/Volumes/music/music.hq/Test Collection A/UAT Artist/Album", m) ==
              "/volume1/music/music.hq/Test Collection A/UAT Artist/Album",
          "the prefix pair backwards");
    CHECK(mapped("/Volumes/music-1/music.hq/A/B", m) == "/volume1/music/music.hq/A/B",
          "a second mount: the first mount, then the pair");
    CHECK(mapped("/volumes/MUSIC-1/music.hq/A", m) == "/volume1/music/music.hq/A",
          "the mount point matched ignoring ASCII case");
    CHECK(mapped("file:///Volumes/music/music.hq/A/", m) == "/volume1/music/music.hq/A", "file:// and a trailing /");
    CHECK(mapped("/Volumes/music/music.hq/./A/../B", m) == "/volume1/music/music.hq/B", "lexically cleaned");
    CHECK(mapped("/Volumes/music/music.hq/Bjo\xCC\x88rk", m) == "/volume1/music/music.hq/Bj\xC3\xB6rk", "NFC");
    CHECK(mapped("/Users/x/Music/Other/Album", m) == "/Users/x/Music/Other/Album", "outside the pair: unchanged");
    CHECK(releaseDirForCli("music.hq/A", m, {}).status == ReleaseDirStatus::Unusable, "relative: unusable");
    CHECK(releaseDirForCli("", m, {}).status == ReleaseDirStatus::Unusable, "empty: unusable");
    CHECK(releaseDirForCli("mac-volume://1234/x", m, {}).status == ReleaseDirStatus::Unusable,
          "another scheme: unusable (converted to a native path first)");
    CHECK(releaseDirForCli("/", m, {}).status == ReleaseDirStatus::Unusable, "the root folder: unusable");

    // A share link (B11) whose target is the second mount.
    CliPathMapping linked = m;
    MountAliases::LinkEntry link;
    link.linkKey = link.rawLink = "/Users/x/Music/NAS/music";
    link.rawTarget = "/Volumes/music-1";
    link.onShare = true;
    linked.links = {link};
    CHECK(mapped("/Users/x/Music/NAS/music/music.hq/A", linked) == "/volume1/music/music.hq/A",
          "a share link: its target, the first mount, the pair");
    CHECK(mapped("/Users/x/Music/NAS/musicbox/A", linked) == "/Users/x/Music/NAS/musicbox/A",
          "a sibling of the link: not through it");

    // The second mount only, the first not mounted: the first mount point.
    CliPathMapping vpnOnly;
    vpnOnly.mounts = {local("/"), smb("/Volumes/music-1", "//user@10.0.0.2/music")};
    CHECK(mapped("/Volumes/music-1/music.hq/A", vpnOnly) == "/Volumes/music/music.hq/A",
          "the first mount point even when it is not mounted");
    // The first mount point belongs to another share: left alone.
    CliPathMapping otherShare;
    otherShare.mounts = {smb("/Volumes/music", "//h/other"), smb("/Volumes/music-1", "//h/music")};
    CHECK(mapped("/Volumes/music-1/x", otherShare) == "/Volumes/music-1/x", "another share at the first point: kept");
    // A share whose own name ends in "-1".
    CliPathMapping named;
    named.mounts = {smb("/Volumes/music-1", "//h/music-1")};
    CHECK(mapped("/Volumes/music-1/x", named) == "/Volumes/music-1/x", "a share named music-1: not a second mount");
    // A local disk that happens to end in "-2".
    CliPathMapping disk;
    disk.mounts = {local("/"), local("/Volumes/Backup-2")};
    CHECK(mapped("/Volumes/Backup-2/x", disk) == "/Volumes/Backup-2/x", "not smbfs: kept");
    // The pair's Mac side spelled with the second mount.
    CliPathMapping vpnPair = m;
    vpnPair.prefix = pair("/volume1/music", "/Volumes/music-1");
    CHECK(mapped("/Volumes/music/music.hq/A", vpnPair) == "/volume1/music/music.hq/A",
          "the pair's Mac side goes through the same first-mount step");
    // An unusable pair maps nothing.
    CliPathMapping halfPair = m;
    halfPair.prefix.check = PrefixPairCheck::ToMissing;
    CHECK(mapped("/Volumes/music/music.hq/A", halfPair) == "/Volumes/music/music.hq/A", "an unusable pair: no rewrite");
}

static void testIncomeGuard() {
    g_context = "income-guard";
    const CliPathMapping m = twoMounts();
    std::vector<std::string> guard =
        incomeGuardFolders({"/Volumes/music/income", "/Users/x/Music/fixture-income/", "income", "/Volumes/music/income"}, m);
    CHECK(guard == std::vector<std::string>({"/Volumes/music/income", "/volume1/music/income",
                                             "/Users/x/Music/fixture-income"}),
          "each income in both forms, cleaned, once; a relative entry dropped");
    ReleaseDirResult r = releaseDirForCli("/Volumes/music-1/income/Artist - Album", m, guard);
    CHECK(r.status == ReleaseDirStatus::InIncome && r.dir.empty(), "a folder in the income folder: refused");
    CHECK(releaseDirForCli("/Volumes/music/income", m, guard).status == ReleaseDirStatus::InIncome,
          "the income folder itself: refused");
    CHECK(releaseDirForCli("/Users/x/Music/fixture-income/a", m, guard).status == ReleaseDirStatus::InIncome,
          "a local income: refused");
    CHECK(releaseDirForCli("/Volumes/music/income2/a", m, guard).status == ReleaseDirStatus::Ok,
          "a sibling with a longer name: allowed");
    // The income spelled on the NAS side only.
    std::vector<std::string> nasGuard = incomeGuardFolders({"/volume1/music/income"}, m);
    CHECK(releaseDirForCli("/Volumes/music/income/a", m, nasGuard).status == ReleaseDirStatus::InIncome,
          "a NAS-spelled income folder catches the Mac spelling too");
    // The guard list is what IntakeCommandArgs checks again.
    CliRequest req;
    req.command = CliCommand::Tags;
    req.releaseDir = "/volume1/music/income/a";
    req.incomeFolders = guard;
    CliConfig config;
    config.cliPath = "/opt/intake/bin/intake";
    config.baseEnvironment = std::vector<std::string>{"PATH=/usr/bin:/bin"};
    config.bunSearchDirs = {"/nonexistent-bun-dir"};
    CHECK(buildInvocation(config, req).status == BuildStatus::Refused, "IntakeCommandArgs refuses it too");
    req.releaseDir = mapped("/Volumes/music/music.hq/A", m);
    CHECK(buildInvocation(config, req).status == BuildStatus::Ok, "a library folder passes");
}

static void testFindRecordOffered() {
    g_context = "find-record";
    const LibraryPrefix p = pair("/volume1/music", "/Volumes/music");
    const std::vector<std::string> income = {"/Volumes/music/income", "/Users/x/Music/fixture-income"};
    CHECK(findRecordOffered("/Volumes/music/music.hq/A/B", p, income), "under the library side: offered");
    CHECK(!findRecordOffered("/Users/x/Music/Other/Album", p, income), "outside the library side: not offered");
    CHECK(!findRecordOffered("/Volumes/music/income/Artist - Album", p, income), "in an income folder: not offered");
    CHECK(!findRecordOffered("/Users/x/Music/fixture-income/A", p, income), "in a local income folder: not offered");
    CHECK(findRecordOffered("file:///Volumes/music/music.hq/A/", p, income), "file:// spelling");
    LibraryPrefix none;
    CHECK(findRecordOffered("/Users/x/Music/Other/Album", none, income), "no pair: any folder outside income");
    CHECK(!findRecordOffered("/Users/x/Music/fixture-income/A", none, income), "no pair: still not in income");
    CHECK(!findRecordOffered("relative/dir", none, income), "a relative path: never");

    // With the mount aliases, a second mount of the share counts as the same
    // place on both sides.
    std::shared_ptr<const MountAliases> aliases = MountAliases::build(twoMounts().mounts);
    CHECK(!findRecordOffered("/Volumes/music-1/music.hq/A", p, income), "byte for byte, the second mount misses");
    CHECK(findRecordOffered("/Volumes/music-1/music.hq/A", p, income, aliases.get()),
          "through the aliases it is under the library side");
    CHECK(!findRecordOffered("/Volumes/music-1/income/A", p, income, aliases.get()),
          "and its income folder is still income");
}

static void testAlbumFolder() {
    g_context = "album folder";
    const std::string album = "/Volumes/music/Library/Artist/Album";
    CHECK(tagAlbumFolder({album + "/01.flac", album + "/02.flac"}) == album, "files of one folder");
    CHECK(tagAlbumFolder({album + "/CD1/01.flac", album + "/CD2/01.flac"}) == album, "CD1 and CD2: their parent");
    CHECK(tagAlbumFolder({album + "/Disc 1/01.flac", album + "/disk02/01.flac", album + "/cover.flac"}) == album,
          "Disc 1, disk02 and the album folder itself");
    CHECK(tagAlbumFolder({album + "/CD-3/01.flac"}) == album && tagAlbumFolder({album + "/cd_4/01.flac"}) == album,
          "CD-3, cd_4");
    CHECK(tagAlbumFolder({album + "/Bonus/01.flac", album + "/02.flac"}).empty(), "another subfolder: two albums");
    CHECK(tagAlbumFolder({album + "/CD123/01.flac"}) == album + "/CD123", "three digits: not a disc folder");
    CHECK(tagAlbumFolder({album + "/CDs/01.flac"}) == album + "/CDs", "no digits: not a disc folder");
    CHECK(tagAlbumFolder({album + "/01.flac", "/Volumes/music/Library/Artist/Other/01.flac"}).empty(), "two albums");
    CHECK(tagAlbumFolder({"relative/01.flac"}).empty() && tagAlbumFolder({}).empty() && tagAlbumFolder({"/01.flac"}).empty(),
          "relative, none, a file at the root");
    CHECK(tagAlbumFolder({"file://" + album + "/01.flac"}) == album, "file:// paths");
}

int main(void) {
    @autoreleasepool {
        testBudgets();
        testReleaseDir();
        testIncomeGuard();
        testFindRecordOffered();
        testAlbumFolder();
    }
    TEST_MAIN_END();
}
