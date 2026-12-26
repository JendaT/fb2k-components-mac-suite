//
//  IntakeLibraryIndexTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeLibraryIndex (B9):
//  every non-shadow file of a placed root under its library path (the same
//  rule as Swap), NFC/NFD and smbfs alias keys,
//  ties (a placed root over a gc_done tombstone, tag plan step 7, then the
//  lowest id).
//  Synthetic paths only.
//

#include "intake/IntakeLibraryIndex.h"
#include "intake/IntakePath.h"
#include "intake/IntakeMountAliases.h"
#include "intake/tests/Suite.h"

#include <algorithm>
#include <string>
#include <vector>

using namespace jl::intake;

namespace {

const std::string kNfc = "Caf\xC3\xA9";
const std::string kNfd = "Cafe\xCC\x81";

std::string key(const std::string &path) {
    std::string out;
    normalizePath(path, out, kPosix);
    return out;
}

PlacedRootFiles placed(const std::string &id, const std::string &rootPath, const std::string &target,
                       std::vector<SidecarFile> files) {
    PlacedRootFiles r;
    r.id = id;
    r.rootPath = rootPath;
    r.rootKey = key(rootPath);
    r.targetPath = target;
    r.files = std::move(files);
    return r;
}

} // namespace

static void testBuild() {
    g_context = "build";
    std::vector<PlacedRootFiles> roots = {
        placed("itk_00000012", "/income/dump/Placed Album", "/Volumes/music/hq/A/Placed Album",
               {{"01 - One.wav", false}, {"02 - Two.wav", false}, {"03 - Shadow.wav", true}}),
        placed("itk_00000016", "/income/shop/Loose Tracks", "/Volumes/music/hq/B/Loose", {{"B - One.wav", false}}),
    };
    auto index = LibraryIndex::build(roots, *MountAliases::none());
    CHECK(index->size() == 3 && index->rootCount() == 2, "three library paths of two roots (the shadow left out)");
    const std::string *hit = index->rootForKey(key("/Volumes/music/hq/A/Placed Album/01 - One.wav"));
    CHECK(hit && *hit == "itk_00000012", "a library path maps to its root");
    hit = index->rootForKey(key("/Volumes/music/hq/B/Loose/B - One.wav"));
    CHECK(hit && *hit == "itk_00000016", "a virtual root's file");
    CHECK(index->rootForKey(key("/Volumes/music/hq/A/Placed Album/03 - Shadow.wav")) == nullptr,
          "a shadow has no library copy");
    CHECK(index->rootForKey(key("/income/dump/Placed Album/01 - One.wav")) == nullptr,
          "income paths are not in the library index");
    CHECK(index->rootForKey(key("/Volumes/music/hq/A/Placed Album")) == nullptr, "the folder itself is not a row");

    // Ties: two roots claim one library path; the lowest id wins, whatever
    // the order.
    std::vector<PlacedRootFiles> tie = {
        placed("itk_00000020", "/income/a", "/lib/X", {{"x.wav", false}}),
        placed("itk_0000001f", "/income/b", "/lib/X", {{"x.wav", false}}),
    };
    auto tieIndex = LibraryIndex::build(tie, *MountAliases::none());
    hit = tieIndex->rootForKey(key("/lib/X/x.wav"));
    CHECK(hit && *hit == "itk_0000001f", "a tie goes to the lowest id");
    std::reverse(tie.begin(), tie.end());
    auto reversed = LibraryIndex::build(tie, *MountAliases::none());
    hit = reversed->rootForKey(key("/lib/X/x.wav"));
    CHECK(hit && *hit == "itk_0000001f", "in either order");

    // Tag plan step 7: a placed root wins a tie over a gc_done tombstone
    // (an album placed again where a cleaned-up one was), whatever the ids
    // and the order; two tombstones go to the lowest id.
    PlacedRootFiles tomb = placed("itk_00000001", "/income/old", "/lib/X", {{"x.wav", false}});
    tomb.tombstone = true;
    std::vector<PlacedRootFiles> overTomb = {tomb, placed("itk_00000099", "/income/new", "/lib/X", {{"x.wav", false}})};
    auto idx1 = LibraryIndex::build(overTomb, *MountAliases::none());
    hit = idx1->rootForKey(key("/lib/X/x.wav"));
    CHECK(hit && *hit == "itk_00000099", "a placed root beats a tombstone with a lower id");
    std::reverse(overTomb.begin(), overTomb.end());
    auto idx2 = LibraryIndex::build(overTomb, *MountAliases::none());
    hit = idx2->rootForKey(key("/lib/X/x.wav"));
    CHECK(hit && *hit == "itk_00000099", "in either order");
    PlacedRootFiles tomb2 = placed("itk_00000000", "/income/older", "/lib/X", {{"x.wav", false}});
    tomb2.tombstone = true;
    std::vector<PlacedRootFiles> tombs = {tomb, tomb2};
    auto idx3 = LibraryIndex::build(tombs, *MountAliases::none());
    hit = idx3->rootForKey(key("/lib/X/x.wav"));
    CHECK(hit && *hit == "itk_00000000", "two tombstones: the lowest id");
    std::vector<PlacedRootFiles> tombOnly = {tomb};
    auto idx4 = LibraryIndex::build(tombOnly, *MountAliases::none());
    hit = idx4->rootForKey(key("/lib/X/x.wav"));
    CHECK(hit && *hit == "itk_00000001", "a tombstone alone is in the index");

    CHECK(LibraryIndex::empty()->isEmpty() && LibraryIndex::empty()->rootForKey("/x") == nullptr, "the empty index");
    std::vector<PlacedRootFiles> noTarget = {placed("itk_00000030", "/income/c", "", {{"a.wav", false}})};
    CHECK(LibraryIndex::build(noTarget, *MountAliases::none())->isEmpty(),
          "a root without a target path adds nothing");
}

static void testKeys() {
    g_context = "keys";
    // NFC sidecar paths, NFD rows (SMB), and the reverse.
    std::vector<PlacedRootFiles> roots = {
        placed("itk_00000012", "/income/" + kNfc, "/lib/" + kNfc, {{kNfc + ".wav", false}}),
    };
    auto index = LibraryIndex::build(roots, *MountAliases::none());
    const std::string *hit = index->rootForKey(key("/lib/" + kNfd + "/" + kNfd + ".wav"));
    CHECK(hit && *hit == "itk_00000012", "an NFD row finds an NFC library path");

    // The library on a share mounted twice: a row on either mount finds it.
    std::vector<MountEntry> mounts = {{"/", "/dev/disk1", "apfs", true},
                                      {"/Volumes/music", "//user@lan-host/music", "smbfs", false},
                                      {"/Volumes/music-1", "//user@vpn-host/music", "smbfs", false}};
    auto aliases = MountAliases::build(mounts, kPosix);
    std::vector<PlacedRootFiles> share = {
        placed("itk_00000012", "/income/a", "/Volumes/music/hq/A/Album", {{"01.wav", false}}),
    };
    auto shared = LibraryIndex::build(share, *aliases);
    hit = shared->rootForKey(aliases->rewritten(key("/Volumes/music-1/hq/A/Album/01.wav")));
    CHECK(hit && *hit == "itk_00000012", "a row on /Volumes/music-1 finds a library path under /Volumes/music");
    hit = shared->rootForKey(aliases->rewritten(key("/Volumes/music/hq/A/Album/01.wav")));
    CHECK(hit && *hit == "itk_00000012", "and one on /Volumes/music");
}

TEST(suite) {
    testBuild();
    testKeys();
}
