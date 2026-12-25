//
//  IntakeViewTests.mm
//  foo_jl_intake_mac
//
//  IntakeView by itself: the defaults for null parts, the row lookup on
//  normalized and aliased paths, the inert visual, and mayHaveRecord, which
//  must never rule out a row that has a record; and the library lookup.
//  Mount points and share links are in IntakeMountAliasesViewTests.
//
// TEST_DEPS: src/Core/IntakeSnapshot.mm
// TEST_DEPS: src/Core/IntakeSwapPlanner.mm src/Core/IntakeSidecarMembers.mm
// TEST_DEPS: src/Core/IntakeEnvelope.mm
// TEST_DEPS: src/Core/IntakeDecorationMap.mm src/Core/IntakeReviewRule.mm src/Core/IntakeGroupBadge.mm
// TEST_DEPS: src/Core/IntakeErrorMap.mm src/Core/IntakeStatusModel.mm
// TEST_DEPS: src/Core/IntakeFields.mm
// TEST_DEPS: src/Core/IntakeLinkReader.mm src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: src/Core/IntakeJsonNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeView.h"
#include "intake/IntakePath.h"
#include "TestHarness.h"

using namespace intake;

static IntakeRecord record(const std::string &id, const std::string &key, IntakeStatus status) {
    IntakeRecord r;
    r.id = id;
    r.rootPath = r.rootKey = key;
    r.status = status;
    r.statusText = intakeStatusName(status);
    return r;
}

static std::shared_ptr<const MountAliases> musicMounts() {
    return MountAliases::build({{"/Volumes/music", "//user@nas.local/music", "smbfs", false},
                                {"/Volumes/music-1", "//user@nas.local/music", "smbfs", false}});
}

static std::shared_ptr<const IntakeSnapshot> snapshot(const MountAliases &aliases) {
    std::vector<IntakeRecord> all = {
        record("itk_00000001", "/income/dump/One", IntakeStatus::Proposed),
        record("itk_00000002", aliases.rewritten("/Volumes/music/income/Caf\xC3\xA9"), IntakeStatus::Rejected),
    };
    return IntakeSnapshot::build(std::move(all), MemberTable());
}

static std::string owner(const IntakeView &view, const char *path) {
    ViewScratch scratch;
    const IntakeRecord *r = view.recordFor(path, scratch);
    return r ? r->id : std::string();
}

static void testEmpty() {
    g_context = "empty";
    auto view = IntakeView::make(nullptr, nullptr);
    ViewScratch scratch;
    CHECK(view->rendersNothing() && view->snapshot().isEmpty() && view->library().isEmpty(), "empty parts for null ones");
    CHECK(!view->aliases().hasAliases() && !view->isInert(), "no aliases, not inert");
    CHECK(view->recordFor("/income/dump/One", scratch) == nullptr, "no record");
    CHECK(!view->mayHaveRecord("/income/dump/One", scratch), "nor may there be one");
    CHECK(view->visualFor("/income/dump/One", scratch) == nullptr, "no visual");
    CHECK(view->libraryRecordFor("/library/One", scratch) == nullptr, "no library record");
    CHECK(!view->underOffShareLink("/income/dump/One", scratch), "no share links");
    auto inert = IntakeView::make(nullptr, nullptr, "why");
    CHECK(inert->isInert() && inert->rendersNothing() && inert->visualFor("/income/dump/One", scratch) == nullptr,
          "inert with no known roots renders nothing");
}

static void testRecord() {
    g_context = "record";
    auto aliases = musicMounts();
    auto view = IntakeView::make(snapshot(*aliases), aliases);
    CHECK(aliases->hasAliases() && !view->rendersNothing(), "two roots, two mounts of a share");
    CHECK(owner(*view, "/income/dump/One/01.flac") == "itk_00000001", "a file under a root");
    CHECK(owner(*view, "/income/dump/One") == "itk_00000001", "the root itself");
    CHECK(owner(*view, "file:///income/dump/x/../One//CD1/./01.flac") == "itk_00000001", "file:// and dots");
    CHECK(owner(*view, "/income/dump/One More/01.flac").empty(), "a folder that begins like a root");
    CHECK(owner(*view, "/income/dump").empty() && owner(*view, "").empty(), "above a root, and no path");
    CHECK(owner(*view, "income/dump/One/01.flac").empty(), "a relative path");
    CHECK(owner(*view, "https://example.com/income/dump/One").empty(), "another scheme");
    CHECK(owner(*view, "/Volumes/music/income/Caf\xC3\xA9/01.flac") == "itk_00000002", "on the share");
    CHECK(owner(*view, "/Volumes/music-1/income/Cafe\xCC\x81/01.flac") == "itk_00000002",
          "through its other mount, decomposed");
    CHECK(owner(*view, "/Volumes/other/income/Caf\xC3\xA9/01.flac").empty(), "the same folder on another volume");
}

static void testMatchKey() {
    g_context = "match key";
    auto aliases = musicMounts();
    auto view = IntakeView::make(snapshot(*aliases), aliases);
    ViewScratch scratch;
    std::string a, b = "old";
    CHECK(view->matchKey("/Volumes/music/a//Cafe\xCC\x81/", scratch, a) &&
              view->matchKey("file:///Volumes/music-1/a/Caf\xC3\xA9", scratch, b) && a == b,
          "one key for both mounts and forms");
    CHECK(a.rfind(kSmbAliasPrefix, 0) == 0, "under the share's alias");
    CHECK(view->matchKey("/local/x", scratch, a) && a == "/local/x", "a local path is its own key");
    CHECK(!view->matchKey("mac-volume://X/a", scratch, a) && a.empty(), "none for another scheme");
    CHECK(!view->matchKey("", scratch, a), "none for no path");
}

static void testVisual() {
    g_context = "visual";
    auto aliases = MountAliases::none();
    auto snap = snapshot(*aliases);
    auto view = IntakeView::make(snap, aliases);
    ViewScratch scratch;
    const IntakeRowVisual *v = view->visualFor("/income/dump/One/01.flac", scratch);
    CHECK(v != nullptr && v == &snap->recordForId("itk_00000001")->visual, "the record's own visual");
    CHECK(view->visualFor("/elsewhere/01.flac", scratch) == nullptr, "none without a record");

    auto inert = IntakeView::make(snap, aliases, "version: too old");
    const IntakeRowVisual *w = inert->visualFor("/income/dump/One/01.flac", scratch);
    CHECK(inert->isInert() && inert->inertReason() == "version: too old", "inert with its reason");
    CHECK(w != nullptr && w->tooltip == "intake inactive: version: too old", "its tooltip names it");
    IntakeRowVisual bare;
    bare.tooltip = w ? w->tooltip : std::string();
    CHECK(w != nullptr && *w == bare, "and nothing but the tooltip");
    CHECK(inert->visualFor("/elsewhere/01.flac", scratch) == nullptr, "still none without a record");
}

// Every row built from these parts: when mayHaveRecord says no, there is none.
static void testMayHaveRecord() {
    g_context = "may have record";
    auto aliases = musicMounts();
    auto view = IntakeView::make(snapshot(*aliases), aliases);
    const char *heads[] = {"/income/dump/", "/income/", "/", "/Volumes/music/income/", "/Volumes/music-1/income/",
                           "/Volumes/music/", "/Volumes/other/", "/elsewhere/", "file:///Volumes/music/income/", ""};
    const char *middles[] = {"One", "Caf\xC3\xA9", "Cafe\xCC\x81", "\xD0\x9E", "x/../One", ""};
    const char *tails[] = {"", "/01.flac", "/\xC3\xA9.flac", "/CD1/\xFF.flac"};
    ViewScratch scratch, other;
    int ruledOut = 0, wrong = 0, asciiRuledOut = 0;
    for (const char *head : heads) {
        for (const char *middle : middles) {
            for (const char *tail : tails) {
                const std::string path = std::string(head) + middle + tail;
                if (view->mayHaveRecord(path, scratch)) continue;
                bool ascii = !path.empty();
                for (const char c : path) ascii = ascii && (unsigned char)c < 0x80;
                ruledOut++;
                if (ascii) asciiRuledOut++;
                std::string key;
                if (view->matchKey(path, other, key) && view->snapshot().lookupKey(key) != nullptr) wrong++;
            }
        }
    }
    CHECK(ruledOut > 0, "some rows are ruled out");
    CHECK_EQ(asciiRuledOut, 0, "no ASCII one");
    CHECK_EQ(wrong, 0, "none of them has a record");
    CHECK(!view->mayHaveRecord("/elsewhere/Caf\xC3\xA9.flac", scratch), "far from every root");
    CHECK(view->mayHaveRecord("/income/dump/Caf\xC3\xA9.flac", scratch), "beside a root");
}

// --- the library lookup (libraryRecordFor) ---

namespace library {

static std::string key(const std::string &path) {
    std::string out;
    normalizePath(path, out);
    return out;
}

static PlacedRootFiles placed(const std::string &id, const std::string &rootPath, const std::string &target,
                       std::vector<SidecarFile> files) {
    PlacedRootFiles r;
    r.id = id;
    r.rootPath = rootPath;
    r.rootKey = key(rootPath);
    r.targetPath = target;
    r.files = std::move(files);
    return r;
}

static IntakeRecord record(const std::string &id, const std::string &rootPath, IntakeStatus status, bool verified,
                    const std::string &target) {
    IntakeRecord r;
    r.id = id;
    r.rootPath = rootPath;
    r.rootKey = key(rootPath);
    r.status = status;
    r.statusText = intakeStatusName(status);
    r.hasPlaced = !target.empty();
    r.placedVerified = verified;
    r.placedTargetPath = target;
    return r;
}

static void testViewLookup() {
    g_context = "view-lookup";
    const std::string income = "/income/dump/Placed Album";
    const std::string target = "/lib/hq/A/Placed Album";
    std::vector<IntakeRecord> records = {
        record("itk_00000012", income, IntakeStatus::Placed, true, target),
        record("itk_00000020", "/income/dump/Unverified", IntakeStatus::Placed, false, "/lib/hq/A/Unverified"),
        record("itk_00000013", "/income/dump/Collected", IntakeStatus::GcDone, true, "/lib/hq/C/Collected"),
        record("itk_00000014", "/income/dump/Approved", IntakeStatus::Approved, false, ""),
    };
    // The index as the loader builds it: placed and verified roots and
    // gc_done tombstones. The unverified and approved roots are given here
    // anyway, to check that the view still refuses them.
    std::vector<PlacedRootFiles> files = {
        placed("itk_00000012", income, target, {{"01.wav", false}, {"02.wav", true}}),
        placed("itk_00000020", "/income/dump/Unverified", "/lib/hq/A/Unverified", {{"01.wav", false}}),
        placed("itk_00000013", "/income/dump/Collected", "/lib/hq/C/Collected", {{"01.wav", false}}),
        placed("itk_00000014", "/income/dump/Approved", "/lib/hq/D/Approved", {{"01.wav", false}}),
    };
    files[2].tombstone = true;
    auto index = LibraryIndex::build(files, *MountAliases::none());
    auto view = IntakeView::make(IntakeSnapshot::build(records, MemberTable()), MountAliases::none(), std::string(), index);
    ViewScratch scratch;

    const IntakeRecord *swapped = view->libraryRecordFor(target + "/01.wav", scratch);
    CHECK(swapped && swapped->id == "itk_00000012", "a row swapped to its library path maps to its root");
    CHECK(view->libraryRecordFor("file://" + target + "/01.wav", scratch) == swapped, "file:// rows too");
    CHECK(view->recordFor(target + "/01.wav", scratch) == nullptr, "recordFor (decorate) never uses the library index");
    CHECK(view->visualFor(target + "/01.wav", scratch) == nullptr, "a library row gets no visual");
    CHECK(view->libraryRecordFor(target + "/02.wav", scratch) == nullptr, "a shadow's would-be path: nothing");
    CHECK(view->libraryRecordFor("/lib/hq/A/Unverified/01.wav", scratch) == nullptr,
          "a placed root without placed.verified is absent");
    const IntakeRecord *collected = view->libraryRecordFor("/lib/hq/C/Collected/01.wav", scratch);
    CHECK(collected && collected->id == "itk_00000013", "a gc_done root's library row maps to it (tag plan step 7)");
    CHECK(view->libraryRecordFor("/lib/hq/D/Approved/01.wav", scratch) == nullptr,
          "a root neither placed nor gc_done is absent, whatever the index holds");
    CHECK(view->libraryRecordFor(income + "/01.wav", scratch) == nullptr, "an income row is not a library row");
    CHECK(view->recordFor(income + "/01.wav", scratch) != nullptr, "while recordFor still finds the income row");
    CHECK(view->libraryRecordFor("mac-volume://UUID/x.wav", scratch) == nullptr, "other schemes: nothing");

    auto plain = IntakeView::make(IntakeSnapshot::build(records, MemberTable()), MountAliases::none());
    CHECK(plain->library().isEmpty() && plain->libraryRecordFor(target + "/01.wav", scratch) == nullptr,
          "a view without an index");

    std::string matched;
    CHECK(view->matchKey("file:///lib//hq/./A/x.wav", scratch, matched) && matched == "/lib/hq/A/x.wav",
          "matchKey: the normalized key");
    CHECK(!view->matchKey("relative/x.wav", scratch, matched) && matched.empty(), "matchKey refuses relative paths");
}

} // namespace library

int main() {
    @autoreleasepool {
        testEmpty();
        testRecord();
        testMatchKey();
        testVisual();
        testMayHaveRecord();
        library::testViewLookup();
    }
    TEST_MAIN_END();
}
