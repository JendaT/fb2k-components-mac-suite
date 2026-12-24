//
//  IntakeMountAliasesViewTests.mm
//  foo_jl_intake_mac
//
//  MountAliases in use: IntakeView's row lookup through two aliases of one
//  share and through share links, the Delete census over a view, and which
//  remounts change rows (remountChangesRows). Synthetic mount lists and link
//  reads only. The table by itself is in the IntakeMountAliases tests of core.
//
// TEST_DEPS: src/Core/IntakeView.mm src/Core/IntakeSnapshot.mm
// TEST_DEPS: src/Core/IntakeDecorationMap.mm
// TEST_DEPS: src/Core/IntakeReviewRule.mm src/Core/IntakeLoadPolicy.mm src/Core/IntakeErrorMap.mm
// TEST_DEPS: src/Core/IntakeEnvelope.mm src/Core/IntakeGroupBadge.mm
// TEST_DEPS: src/Core/IntakeSwapPlanner.mm src/Core/IntakeSidecarMembers.mm
// TEST_DEPS: src/Core/IntakeFields.mm src/Core/IntakeStatusModel.mm
// TEST_DEPS: src/Core/IntakePathNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeLoadPolicy.h"
#include "intake/IntakeMountAliases.h"
#include "intake/IntakePath.h"
#include "../src/Core/IntakeSwapPlanner.h"
#include "../src/Core/IntakeView.h"
#include "intake/IntakeWatchSet.h"
#include "TestHarness.h"

#include <string>
#include <vector>

using namespace intake;

static MountEntry smb(const std::string &mountPoint, const std::string &source) {
    return MountEntry{mountPoint, source, "smbfs"};
}

static MountEntry local(const std::string &mountPoint, const std::string &fsType = "apfs") {
    return MountEntry{mountPoint, "/dev/disk3s1", fsType};
}

// A table as the system shows it: the root volume, the data volume, plus
// the given network mounts.
static std::vector<MountEntry> withSystem(std::vector<MountEntry> extra) {
    std::vector<MountEntry> all = {local("/"), local("/System/Volumes/Data"), local("/dev", "devfs")};
    all.insert(all.end(), extra.begin(), extra.end());
    return all;
}

static std::string key(const std::string &path) {
    std::string out;
    normalizePath(path, out);
    return out;
}

// What readShareLink would report for `link` (synthetic: nothing is read).
static ShareLinkRead linkRead(const std::string &link, const std::string &target,
                              ShareLinkStatus status = ShareLinkStatus::Link) {
    ShareLinkRead r;
    r.status = status;
    r.linkPath = link;
    if (status == ShareLinkStatus::Link) r.rawTarget = target;
    r.resolvedParent = parentDirectory(link);
    return r;
}

static const std::string kLink = "/Users/x/Music/NAS/music";

static std::vector<MountEntry> bothMounts() {
    return withSystem({smb("/Volumes/music", "//user@nas-lan.local/music"), smb("/Volumes/music-1", "//user@10.8.0.1/music")});
}

static IntakeRecord record(const std::string &id, const std::string &rootPath, IntakeStatus status) {
    IntakeRecord r;
    r.id = id;
    r.rootPath = rootPath;
    normalizePath(rootPath, r.rootKey);
    r.status = status;
    return r;
}

static std::shared_ptr<const IntakeSnapshot> aliasedSnapshot(std::vector<IntakeRecord> records,
                                                             const MountAliases &aliases) {
    applyMountAliases(records, aliases);
    return IntakeSnapshot::build(std::move(records), {});
}

static void testViewThroughAliases() {
    g_context = "view-aliases";
    std::vector<MountEntry> both = withSystem({smb("/Volumes/share", "//user@nas-lan.local/share"),
                                               smb("/Volumes/share-1", "//user@10.8.0.1/share")});
    auto aliases = MountAliases::build(both);
    // The CLI reports roots under the LAN mount; foobar2000 resolved its
    // items to the VPN mount (S0).
    std::vector<IntakeRecord> records = {
        record("itk_00000001", "/Volumes/share/income/dump/Fixture Artist - New Album", IntakeStatus::New),
        record("itk_00000002", "/Volumes/share/income/dump/Fixture Artist - Rejected Album", IntakeStatus::Rejected),
        record("itk_00000003", "/Users/someone/Music/income/Fixture Artist - Local Album", IntakeStatus::Resolved),
    };
    auto snapshot = aliasedSnapshot(records, *aliases);
    auto view = IntakeView::make(snapshot, aliases);
    ViewScratch scratch;
    const IntakeRowVisual *vpn =
        view->visualFor("/Volumes/share-1/income/dump/Fixture Artist - New Album/01 - Test Track One.wav", scratch);
    CHECK(vpn && vpn->icon == IntakeIcon::CircleOpen, "a row on the other mount point of the share matches");
    const IntakeRowVisual *lan =
        view->visualFor("file:///Volumes/share/income/dump/Fixture Artist - New Album/02.wav", scratch);
    CHECK(lan && lan->icon == IntakeIcon::CircleOpen, "a file:// row on the CLI's mount point matches");
    const IntakeRowVisual *rejected =
        view->visualFor("/Volumes/share-1/income/dump/Fixture Artist - Rejected Album/01.wav", scratch);
    CHECK(rejected && rejected->strikethrough, "another root through the alias");
    const IntakeRowVisual *localRow =
        view->visualFor("/Users/someone/Music/income/Fixture Artist - Local Album/01.wav", scratch);
    CHECK(localRow && localRow->icon == IntakeIcon::CircleOpen, "a local root needs no alias");
    CHECK(view->visualFor("/Volumes/share-1/income/dump/Other/01.wav", scratch) == nullptr, "no root: nothing");
    CHECK(view->visualFor("mac-volume://0000/income/x.wav", scratch) == nullptr, "an unconverted scheme: nothing");
    CHECK(view->visualFor("relative/x.wav", scratch) == nullptr, "a relative path: nothing");

    // NFD row path under the alias (SMB names are often stored decomposed).
    std::vector<IntakeRecord> unicode = {record("itk_00000004", "/Volumes/share/income/M\xC3\xBAsica Album",
                                                IntakeStatus::Approved)};
    auto uview = IntakeView::make(aliasedSnapshot(unicode, *aliases), aliases);
    const IntakeRowVisual *nfdRow = uview->visualFor("/Volumes/share-1/income/Mu\xCC\x81sica Album/01.wav", scratch);
    CHECK(nfdRow && nfdRow->icon == IntakeIcon::CircleRightHalf, "an NFD row path through the alias");

    g_context = "lose-one-mount";
    // Off the LAN only the VPN mount stays. The CLI (configured on the VPN
    // mount here) reports roots there; rows under the lost mount point stop
    // matching, rows under the remaining one keep matching.
    std::vector<IntakeRecord> vpnRoots = {
        record("itk_00000005", "/Volumes/share-1/income/dump/Fixture Artist - Proposed Album", IntakeStatus::Proposed)};
    auto bothView = IntakeView::make(aliasedSnapshot(vpnRoots, *aliases), aliases);
    const std::string lanRow = "/Volumes/share/income/dump/Fixture Artist - Proposed Album/01.wav";
    const std::string vpnRow = "/Volumes/share-1/income/dump/Fixture Artist - Proposed Album/01.wav";
    CHECK(bothView->visualFor(lanRow, scratch) && bothView->visualFor(vpnRow, scratch),
          "with both mounts, rows under either mount point match");
    auto vpnOnly = MountAliases::build(withSystem({smb("/Volumes/share-1", "//user@10.8.0.1/share")}));
    CHECK(!vpnOnly->sameAs(*aliases), "losing a mount changes the table");
    auto lostView = IntakeView::make(aliasedSnapshot(vpnRoots, *vpnOnly), vpnOnly);
    CHECK(lostView->visualFor(lanRow, scratch) == nullptr, "rows under the lost mount point stop matching");
    const IntakeRowVisual *kept = lostView->visualFor(vpnRow, scratch);
    CHECK(kept && kept->icon == IntakeIcon::CircleLeftHalf, "rows under the remaining mount point keep matching");
    auto noneView = IntakeView::make(aliasedSnapshot(vpnRoots, *MountAliases::none()), MountAliases::none());
    CHECK(noneView->visualFor(vpnRow, scratch) != nullptr && noneView->visualFor(lanRow, scratch) == nullptr,
          "with no mount table the plain path still matches itself");
}

static void testViewInert() {
    g_context = "view-inert";
    auto aliases = MountAliases::none();
    std::vector<IntakeRecord> records = {
        record("itk_00000001", "/income/dump/Fixture Artist - New Album", IntakeStatus::New),
        record("itk_00000002", "/income/dump/Fixture Artist - Collected Album", IntakeStatus::GcDone)};
    auto snapshot = aliasedSnapshot(records, *aliases);
    auto inert = IntakeView::make(snapshot, aliases, "version: Intake CLI not available");
    CHECK(inert->isInert() && !inert->rendersNothing(), "an inert view over known roots");
    ViewScratch scratch;
    const IntakeRowVisual *v = inert->visualFor("/income/dump/Fixture Artist - New Album/01.wav", scratch);
    CHECK(v && v->bgTint == 0 && v->icon == IntakeIcon::None && !v->strikethrough &&
              v->tooltip == "intake inactive: version: Intake CLI not available",
          "rows under a known root get a tooltip-only visual naming the reason");
    const IntakeRowVisual *gc = inert->visualFor("/income/dump/Fixture Artist - Collected Album/01.wav", scratch);
    CHECK(gc && gc->tooltip == v->tooltip, "also under a root that renders nothing");
    CHECK(inert->visualFor("/elsewhere/01.wav", scratch) == nullptr, "other rows get nothing");
    auto inertEmpty = IntakeView::make(nullptr, nullptr, "status: Intake rules not configured");
    CHECK(inertEmpty->rendersNothing() && inertEmpty->visualFor("/income/dump/x.wav", scratch) == nullptr,
          "inert with no successful load renders nothing");
    auto normal = IntakeView::make(snapshot, aliases);
    CHECK(!normal->isInert(), "no reason, not inert");
    CHECK(normal->visualFor("/income/dump/Fixture Artist - Collected Album/01.wav", scratch) == nullptr,
          "gc_done renders nothing when not inert");
    const IntakeRecord *r = normal->recordFor("/income/dump/Fixture Artist - Collected Album/01.wav", scratch);
    CHECK(r && r->id == "itk_00000002", "recordFor still finds the root");
    CHECK(inertVisual("x").tooltip == std::string(kInertTooltipPrefix) + "x", "inertVisual");
}

static void testViewMountPointCase() {
    g_context = "view-mount-case";
    // The CLI config names /Volumes/music; the share is mounted at
    // /Volumes/Music, where foobar2000 resolves its rows.
    auto aliases = MountAliases::build(withSystem({smb("/Volumes/Music", "//user@host/Music")}));
    std::vector<IntakeRecord> records = {
        record("itk_00000001", "/Volumes/music/income/dump/Fixture Artist - New Album", IntakeStatus::New)};
    auto view = IntakeView::make(aliasedSnapshot(records, *aliases), aliases);
    ViewScratch scratch;
    const IntakeRowVisual *row =
        view->visualFor("/Volumes/Music/income/dump/Fixture Artist - New Album/01 - Test Track One.wav", scratch);
    CHECK(row && row->icon == IntakeIcon::CircleOpen, "a row under the mount point as mounted matches");
    CHECK(view->visualFor("/Volumes/Music/Income/dump/Fixture Artist - New Album/01.wav", scratch) == nullptr,
          "a case difference past the mount point still matches nothing");
}

static void testShareLinkRootAndView() {
    g_context = "link-view";
    const std::vector<MountEntry> mounts = bothMounts();
    auto aliases = MountAliases::build(mounts, {linkRead(kLink, "/Volumes/music-1")});
    std::vector<IntakeRecord> records = {
        record("itk_00000001", "/Volumes/music/income/dump/Fixture Artist - New Album", IntakeStatus::New),
        // A root the CLI spelled through the link (pure test: the CLI keeps /Volumes roots).
        record("itk_00000002", kLink + "/income/dump/Fixture Artist - Linked Album", IntakeStatus::Rejected),
    };
    auto snapshot = aliasedSnapshot(records, *aliases);
    auto view = IntakeView::make(snapshot, aliases);
    ViewScratch scratch;
    const IntakeRowVisual *linked =
        view->visualFor("file://" + kLink + "/income/dump/Fixture Artist - New Album/01 - Test Track One.wav", scratch);
    CHECK(linked && linked->icon == IntakeIcon::CircleOpen, "a link-form row matches the /Volumes-form root");
    const IntakeRowVisual *rejected =
        view->visualFor("/Volumes/music/income/dump/Fixture Artist - Linked Album/01.wav", scratch);
    CHECK(rejected && rejected->strikethrough, "a link-form root matches a /Volumes row");
    CHECK(snapshot->recordForId("itk_00000002") &&
              snapshot->recordForId("itk_00000002")->rootKey == "/smbfs:music/income/dump/Fixture Artist - Linked Album",
          "its root key is the share key");
    auto unlinked = IntakeView::make(aliasedSnapshot(records, *MountAliases::build(mounts)), MountAliases::build(mounts));
    CHECK(unlinked->visualFor("file://" + kLink + "/income/dump/Fixture Artist - New Album/01.wav", scratch) == nullptr,
          "without the link entry the same row matches nothing (negative control)");
}

// The Delete census decision for one row of `view` (IntakeSwap matchRow's
// census rule): the root ids are those of `view`'s snapshot.
static CensusEntry census(const IntakeView &view, const std::string &path) {
    ViewScratch scratch;
    const IntakeRecord *record = view.recordFor(path, scratch);
    return censusEntry(false, view.underOffShareLink(path, scratch), record != nullptr);
}

static void testShareLinkCensus() {
    g_context = "link-census";
    const std::vector<MountEntry> mounts = bothMounts();
    const std::string rootPath = "/Volumes/music/income/dump/Fixture Artist - Placed Album";
    const std::vector<IntakeRecord> records = {record("itk_00000001", rootPath, IntakeStatus::Placed)};
    auto viewWith = [&](const std::vector<MountEntry> &m, const std::vector<ShareLinkRead> &links) {
        auto aliases = MountAliases::build(m, links);
        return IntakeView::make(aliasedSnapshot(records, *aliases), aliases);
    };
    const std::string linkRow = "file://" + kLink + "/income/dump/Fixture Artist - Placed Album/01.wav";
    const std::string volumeRow = "/Volumes/music-1/income/dump/Fixture Artist - Placed Album/01.wav";
    const std::string libraryRow = "file://" + kLink + "/library/Fixture Artist/Placed Album/01.wav";

    auto onShare = viewWith(mounts, {linkRead(kLink, "/Volumes/music-1")});
    CHECK(census(*onShare, linkRow) == CensusEntry::Income, "link on the share: a link-form income row counts as income");
    CHECK(census(*onShare, libraryRow) == CensusEntry::Clear, "and a link-form library row is clear");
    // share_links spelled /Users/x/Music/NAS/music, the items .../music/NAS/...:
    // the same link on a case-insensitive volume, yet rewrite() maps no item.
    const std::string otherCaseRow = "file:///Users/x/music/NAS/music/income/dump/Fixture Artist - Placed Album/01.wav";
    ViewScratch caseScratch;
    CHECK(onShare->recordFor(otherCaseRow, caseScratch) == nullptr &&
              census(*onShare, otherCaseRow) == CensusEntry::Unchecked,
          "a row spelling the link in another letter case matches nothing, and counts as unchecked, never clear");

    auto mirror = viewWith(mounts, {linkRead(kLink, "/Users/x/mirror/music")});
    CHECK(census(*mirror, linkRow) == CensusEntry::Unchecked,
          "link -> mirror: the row matches nothing now, but counts as unchecked, never clear");
    CHECK(census(*mirror, libraryRow) == CensusEntry::Unchecked, "every row under that link, a library row too");
    CHECK(census(*mirror, volumeRow) == CensusEntry::Income, "a /Volumes-form income row is still an income row");
    CHECK(census(*mirror, "file:///Users/x/Music/other/01.wav") == CensusEntry::Clear, "a local row elsewhere: clear");
    CHECK(census(*mirror, "file://" + kLink + "2/01.wav") == CensusEntry::Clear,
          "a name that only starts like the link: clear");

    // Unmounted: the agent points the link at /Volumes/music; the last
    // snapshot's roots stay unaliased, so the row still matches its root.
    auto placeholder = viewWith(withSystem({}), {linkRead(kLink, "/Volumes/music")});
    ViewScratch scratch;
    CHECK(placeholder->recordFor(linkRow, scratch) != nullptr, "the placeholder: the row keeps matching (last tint)");
    CHECK(census(*placeholder, linkRow) == CensusEntry::Unchecked, "but the census counts it unchecked");

    auto noLinks = viewWith(mounts, {});
    CHECK(!noLinks->underOffShareLink(linkRow, scratch) && census(*noLinks, linkRow) == CensusEntry::Clear,
          "no link configured: the row matches nothing and is clear, as before B11");
    CHECK(!mirror->underOffShareLink("mac-volume://U1/income/01.wav", scratch) &&
              !mirror->underOffShareLink("", scratch) && !mirror->underOffShareLink("relative/01.wav", scratch),
          "another scheme, an empty or relative path: not under a link");
}

static void testRemountRows() {
    const std::vector<MountEntry> mounts = withSystem({smb("/Volumes/music", "//user@host/music")});
    auto onShare = MountAliases::build(mounts, {linkRead(kLink, "/Volumes/music")});
    auto repointed = MountAliases::build(mounts, {linkRead(kLink, "/Users/x/mirror/music")});
    auto removed = MountAliases::build(mounts);
    g_context = "link-remount-rows";
    std::vector<IntakeRecord> records = {
        record("itk_00000001", "/Volumes/music/income/dump/Fixture Artist - New Album", IntakeStatus::New)};
    auto before = aliasedSnapshot(records, *onShare);
    CHECK(remountChangesRows(*before, *onShare, *aliasedSnapshot(records, *repointed), *repointed),
          "a re-point off the share changes rows under a share root");
    CHECK(remountChangesRows(*before, *onShare, *aliasedSnapshot(records, *removed), *removed),
          "removing the link does too");
    auto other = MountAliases::build(bothMounts(), {linkRead(kLink, "/Volumes/music")});
    auto otherVpn = MountAliases::build(bothMounts(), {linkRead(kLink, "/Volumes/music-1")});
    CHECK(!remountChangesRows(*aliasedSnapshot(records, *other), *other, *aliasedSnapshot(records, *otherVpn), *otherVpn),
          "a move between two mounts of one share changes no row");
}

int main() {
    @autoreleasepool {
        testViewThroughAliases();
        testViewInert();
        testViewMountPointCase();
        testShareLinkRootAndView();
        testShareLinkCensus();
        testRemountRows();
    }
    TEST_MAIN_END();
}
