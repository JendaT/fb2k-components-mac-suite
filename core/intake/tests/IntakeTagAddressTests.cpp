//
//  IntakeTagAddressTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeTagAddress (tag plan Part 1, step 1): the budgets of
//  the tag calls (every read killed at 5 min, the 60 s report only for an
//  offline read by a listed id, a tag write reported at 10 s), the release
//  dir mapped into the CLI's namespace (share link, second mount, NFC) and
//  refused in an income folder, the income guard list, and when Find intake
//  record for this folder… is offered.
//  Synthetic paths only.
//

#include "intake/IntakeTagAddress.h"
#include "intake/tests/CliFilesFake.h"
#include "intake/tests/Suite.h"

#include <string>
#include <vector>

using namespace jl::intake;

namespace {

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

// The share mounted twice (LAN and VPN).
CliPathMapping twoMounts() {
    CliPathMapping m;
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
    byDir.releaseDir = "/Volumes/music/music.hq/A";
    CHECK_FLOAT_EQ(tagReportSeconds(byDir, true), 0, "by release dir: no line (hashed even offline)");
    CHECK_FLOAT_EQ(tagReportSeconds(preview, true), 60, "Preview offline by a listed id: the 60 s line");
    CHECK_FLOAT_EQ(tagReportSeconds(write, true), 0, "a tag write: never");
}

static void testReleaseDir() {
    g_context = "release-dir";
    const CliPathMapping m = twoMounts();
    CHECK(mapped("/Volumes/music/music.hq/Test Collection A/UAT Artist/Album", m) ==
              "/Volumes/music/music.hq/Test Collection A/UAT Artist/Album",
          "a folder on the share's first mount: as it is");
    CHECK(mapped("/Volumes/music-1/music.hq/A/B", m) == "/Volumes/music/music.hq/A/B",
          "a second mount: the first mount");
    CHECK(mapped("/volumes/MUSIC-1/music.hq/A", m) == "/Volumes/music/music.hq/A",
          "the mount point matched ignoring ASCII case");
    CHECK(mapped("file:///Volumes/music/music.hq/A/", m) == "/Volumes/music/music.hq/A", "file:// and a trailing /");
    CHECK(mapped("/Volumes/music/music.hq/./A/../B", m) == "/Volumes/music/music.hq/B", "lexically cleaned");
    CHECK(mapped("/Volumes/music/music.hq/Bjo\xCC\x88rk", m) == "/Volumes/music/music.hq/Bj\xC3\xB6rk", "NFC");
    CHECK(mapped("/Users/x/Music/Other/Album", m) == "/Users/x/Music/Other/Album", "on no share: unchanged");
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
    CHECK(mapped("/Users/x/Music/NAS/music/music.hq/A", linked) == "/Volumes/music/music.hq/A",
          "a share link: its target, then the first mount");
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
}

static void testIncomeGuard() {
    g_context = "income-guard";
    const CliPathMapping m = twoMounts();
    std::vector<std::string> guard = incomeGuardFolders(
        {"/Volumes/music-1/income", "/Users/x/Music/fixture-income/", "income", "/Volumes/music-1/income"}, m);
    CHECK(guard == std::vector<std::string>({"/Volumes/music-1/income", "/Volumes/music/income",
                                             "/Users/x/Music/fixture-income"}),
          "each income as spelled and on the first mount, cleaned, once; a relative entry dropped");
    ReleaseDirResult r = releaseDirForCli("/Volumes/music-1/income/Artist - Album", m, guard);
    CHECK(r.status == ReleaseDirStatus::InIncome && r.dir.empty(), "a folder in the income folder: refused");
    CHECK(releaseDirForCli("/Volumes/music/income", m, guard).status == ReleaseDirStatus::InIncome,
          "the income folder itself: refused");
    CHECK(releaseDirForCli("/Users/x/Music/fixture-income/a", m, guard).status == ReleaseDirStatus::InIncome,
          "a local income: refused");
    CHECK(releaseDirForCli("/Volumes/music/income2/a", m, guard).status == ReleaseDirStatus::Ok,
          "a sibling with a longer name: allowed");
    // The income spelled through a share link only.
    CliPathMapping linked = m;
    MountAliases::LinkEntry link;
    link.linkKey = link.rawLink = "/Users/x/Music/NAS/music";
    link.rawTarget = "/Volumes/music";
    link.onShare = true;
    linked.links = {link};
    std::vector<std::string> linkGuard = incomeGuardFolders({"/Users/x/Music/NAS/music/income"}, linked);
    CHECK(releaseDirForCli("/Volumes/music/income/a", linked, linkGuard).status == ReleaseDirStatus::InIncome,
          "an income folder spelled through a link catches the share's spelling too");
    CHECK(releaseDirForCli("/Users/x/Music/NAS/music/income/a", linked, {"/Users/x/Music/NAS/music/income"}).status ==
              ReleaseDirStatus::InIncome,
          "and a folder is compared as it is spelled, before the link is resolved");
    // The guard list is what IntakeCommandArgs checks again.
    CliRequest req;
    req.command = CliCommand::Tags;
    req.releaseDir = "/Volumes/music/income/a";
    req.incomeFolders = guard;
    CliConfig config;
    config.cliPath = "/opt/intake/bin/intake";
    config.baseEnvironment = std::vector<std::string>{"PATH=/usr/bin:/bin"};
    config.bunSearchDirs = {"/nonexistent-bun-dir"};
    CHECK(buildInvocation(config, req, filesOf()).status == BuildStatus::Refused, "IntakeCommandArgs refuses it too");
    req.releaseDir = mapped("/Volumes/music/music.hq/A", m);
    CHECK(buildInvocation(config, req, filesOf()).status == BuildStatus::Ok, "a library folder passes");
}

static void testFindRecordOffered() {
    g_context = "find-record";
    const std::vector<std::string> income = {"/Volumes/music/income", "/Users/x/Music/fixture-income"};
    CHECK(findRecordOffered("/Volumes/music/music.hq/A/B", income), "a library folder on the share: offered");
    CHECK(findRecordOffered("/Users/x/Music/Other/Album", income), "any other folder of this Mac: offered");
    CHECK(findRecordOffered("file:///Volumes/music/music.hq/A/", income), "file:// spelling");
    CHECK(!findRecordOffered("/Volumes/music/income/Artist - Album", income), "in an income folder: not offered");
    CHECK(!findRecordOffered("/Users/x/Music/fixture-income/A", income), "in a local income folder: not offered");
    CHECK(!findRecordOffered("/Users/x/Music/fixture-income", income), "the income folder itself: not offered");
    CHECK(findRecordOffered("/Users/x/Music/fixture-income2/A", income), "a sibling with a longer name: offered");
    CHECK(findRecordOffered("/Users/x/Music/fixture-income/A", {}), "no income folders known: offered");
    CHECK(!findRecordOffered("relative/dir", income), "a relative path: never");

    // With the mount aliases, a second mount of the share counts as the same
    // place on both sides.
    std::shared_ptr<const MountAliases> aliases = MountAliases::build(twoMounts().mounts);
    CHECK(findRecordOffered("/Volumes/music-1/income/A", income), "byte for byte, the second mount misses the income");
    CHECK(!findRecordOffered("/Volumes/music-1/income/A", income, aliases.get()),
          "through the aliases its income folder is still income");
    CHECK(findRecordOffered("/Volumes/music-1/music.hq/A", income, aliases.get()), "and its library folders are offered");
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

// Refused today. Whether the CLI takes drive and share paths is not decided.
static void testDrivePaths() {
    g_context = "drive";
    for (const std::string path : {"C:\\Music\\A", "C:/Music/A", "\\\\nas\\music\\A"}) {
        const ReleaseDirResult r = releaseDirForCli(path, {}, {});
        CHECK(r.status == ReleaseDirStatus::Unusable && r.dir.empty(), "no release dir");
        CHECK(incomeGuardFolders({path}, {}).empty(), "no income folder");
        CHECK(!findRecordOffered(path, {}), "no record to find");
        CHECK(tagAlbumFolder({path + "/01.wav"}).empty(), "no album folder");
    }
}

TEST(suite) {
    testBudgets();
    testReleaseDir();
    testIncomeGuard();
    testFindRecordOffered();
    testAlbumFolder();
    testDrivePaths();
}
