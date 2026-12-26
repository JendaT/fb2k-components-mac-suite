//
//  IntakeGcPlanTests.cpp
//  foo_jl_intake
//
//  Unit tests for IntakeGcPlan (B9, Delete local copy…): the local paths
//  (root_path + files[].path, shadows included), the confirmation's title
//  and text (at most 10 paths, then "and N more"; the whole-folder note;
//  unreadable roots; "Swap, then delete" while income rows remain), the
//  log summary, gc's own list (CLI 0.5.0 gc --dry-run: the reply put into
//  the roots, its texts, when a dry run is started), and the recheck of the captured roots on confirm
//  (placed with placed.verified kept; gone, gc_done, rejected and
//  unverified roots dropped with a reason). Synthetic paths only.
//

#include "intake/IntakeGcPlan.h"
#include "intake/tests/Suite.h"

#include <map>
#include <string>
#include <vector>

using namespace jl::intake;

namespace {

ActionRoot actionRoot(const std::string &id, const std::string &album, IntakeStatus status = IntakeStatus::Placed) {
    ActionRoot r;
    r.id = id;
    r.rootPath = "/income/dump/Fixture Artist - " + album;
    r.albumartist = "Fixture Artist";
    r.album = album;
    r.status = status;
    r.placedVerified = status == IntakeStatus::Placed;
    r.placedTargetPath = "/library/A/" + album;
    return r;
}

PlacedRootFiles filesOf(const ActionRoot &root, size_t count, bool wholeFolder = true) {
    PlacedRootFiles f;
    f.id = root.id;
    f.rootPath = root.rootPath;
    f.targetPath = root.placedTargetPath;
    f.wholeFolder = wholeFolder;
    for (size_t i = 1; i <= count; i++) {
        SidecarFile file;
        file.path = (i < 10 ? "0" : "") + std::to_string(i) + " - Track.wav";
        file.shadow = i == count;  // the last one a shadow
        f.files.push_back(file);
    }
    return f;
}

IntakeRecord current(const std::string &id, IntakeStatus status, bool verified) {
    IntakeRecord r;
    r.id = id;
    r.status = status;
    r.hasPlaced = status == IntakeStatus::Placed || status == IntakeStatus::GcDone;
    r.placedVerified = verified;
    r.placedTargetPath = "/library/A/now";
    return r;
}

size_t countOf(const std::string &text, const std::string &needle) {
    size_t n = 0;
    for (size_t at = text.find(needle); at != std::string::npos; at = text.find(needle, at + 1)) n++;
    return n;
}

} // namespace

static void testPaths() {
    g_context = "paths";
    const ActionRoot a = actionRoot("itk_00000012", "Placed Album");
    PlacedRootFiles f = filesOf(a, 3);
    std::vector<std::string> paths = gcLocalPaths(f, kPosix);
    CHECK(paths == std::vector<std::string>({a.rootPath + "/01 - Track.wav", a.rootPath + "/02 - Track.wav",
                                             a.rootPath + "/03 - Track.wav"}),
          "root_path + files[].path for every entry, the shadow included (gc removes every local copy)");
    f.rootPath += "/";
    CHECK(gcLocalPaths(f, kPosix)[0] == a.rootPath + "/01 - Track.wav", "a trailing slash on root_path");

    const GcConfirmRoot known = gcConfirmRoot(a, &f, std::string(), kPosix);
    CHECK(known.filesKnown && known.wholeFolder && known.localPaths.size() == 3, "a root with its file list");
    const GcConfirmRoot unknown = gcConfirmRoot(a, nullptr, "cannot read x (Operation timed out)", kPosix);
    CHECK(!unknown.filesKnown && unknown.localPaths.empty() && unknown.filesError == "cannot read x (Operation timed out)",
          "a root without one keeps the reason");
    CHECK(!gcConfirmRoot(a, nullptr, std::string(), kPosix).filesError.empty(), "a default reason");
}

// `rows` income rows, all in the playlist Delete was opened from.
static GcIncomeRows inActive(size_t rows) {
    GcIncomeRows r;
    r.rows = rows;
    r.inFirst = rows;
    r.playlists = rows > 0 ? 1 : 0;
    return r;
}

static void testText() {
    g_context = "text";
    CHECK(gcConfirmTitle(1) == "Delete the local copy of this album?", "title, one album");
    CHECK(gcConfirmTitle(3) == "Delete the local copies of 3 albums?", "title, several");

    const ActionRoot a = actionRoot("itk_00000012", "Placed Album");
    const ActionRoot b = actionRoot("itk_00000016", "Loose");
    const PlacedRootFiles fa = filesOf(a, 8);
    const PlacedRootFiles fb = filesOf(b, 4, false);
    std::vector<GcConfirmRoot> roots = {gcConfirmRoot(a, &fa, "", kPosix), gcConfirmRoot(b, &fb, "", kPosix)};
    const std::string text = gcConfirmText(roots, inActive(0));
    CHECK(countOf(text, ".wav\n") == 10 && text.find(a.rootPath + "/01 - Track.wav") == 0,
          "the paths come first, one per line, ten of them");
    CHECK(text.find(b.rootPath + "/02 - Track.wav") != std::string::npos &&
              text.find(b.rootPath + "/03 - Track.wav") == std::string::npos,
          "at most 10 paths (8 + 2), in root order");
    CHECK(text.find("\nand 2 more") != std::string::npos, "then \"and N more\" (12 paths, 10 listed)");
    CHECK(text.find("(covers, cues, logs) are deleted too") != std::string::npos, "the whole-folder note");
    CHECK(text.find("Swap, then delete") == std::string::npos, "no income rows: no mention of the swap");
    CHECK(text.find("The library copies stay.") != std::string::npos, "the library copies stay");

    const std::string withRows = gcConfirmText(roots, inActive(3));
    CHECK(withRows.find("3 rows in the active playlist still play these files. \"Swap, then delete\" points them at "
                        "the library copies first.") != std::string::npos,
          "income rows: the swap is offered in the text");
    CHECK(gcConfirmText(roots, inActive(1)).find("1 row in the active playlist still plays these files") != std::string::npos,
          "one row: singular");

    std::vector<GcConfirmRoot> exact = {gcConfirmRoot(a, &fa, "", kPosix)};
    CHECK(gcConfirmText(exact, inActive(0)).find("more") == std::string::npos, "8 paths: all listed, no \"more\"");
    std::vector<GcConfirmRoot> virtualOnly = {gcConfirmRoot(b, &fb, "", kPosix)};
    CHECK(gcConfirmText(virtualOnly, inActive(0)).find("covers, cues") == std::string::npos,
          "a virtual root has no artifacts: no whole-folder note");
    std::vector<GcConfirmRoot> unreadable = {gcConfirmRoot(a, nullptr, "no sidecar for itk_00000012", kPosix)};
    ActionRoot loose;
    loose.id = "itk_00000017";
    loose.rootPath = "C:\\income\\Loose";
    GcConfirmRoot unlisted = gcConfirmRoot(loose, nullptr, "gone", kWindows);
    CHECK(gcConfirmText({unlisted}, inActive(0), GcListState(), 10, kWindows).find("The file list of Loose could not be read: gone.") != std::string::npos,
          "a folder on Windows");
    unlisted.listError = "locked";
    CHECK(gcConfirmText({unlisted}, inActive(0), GcListState(), 10, kWindows).find("exact list for Loose could not be read: locked.") != std::string::npos,
          "and for gc's own list");
    const std::string none = gcConfirmText(unreadable, inActive(0));
    CHECK(none.find("No local file list could be read.") == 0 &&
              none.find("The file list of Fixture Artist \xE2\x80\x93 Placed Album could not be read: no sidecar for "
                        "itk_00000012.") != std::string::npos,
          "an unreadable root is named with the reason");
    CHECK(gcConfirmText(roots, inActive(0), GcListState(), 3).find("\nand 9 more") != std::string::npos, "the cap is a parameter");

    // Rows in other playlists too: counted and named, the swap still offered.
    GcIncomeRows spread = inActive(2);
    spread.rows = 5;
    spread.playlists = 3;
    CHECK(gcConfirmText(roots, spread).find("5 rows in 3 playlists still play these files. \"Swap, then delete\" "
                                            "points them at the library copies first.") != std::string::npos,
          "rows outside the active playlist: every playlist is counted");
    CHECK(spread.offerSwap(), "offered across playlists");

    // A row Swap never moves: the swap is not offered, the row is named.
    GcIncomeRows stuck = inActive(3);
    stuck.noLibraryCopy = 1;
    const std::string stuckText = gcConfirmText(roots, stuck);
    CHECK(!stuck.offerSwap() && stuckText.find("3 rows in the active playlist still play these files. 1 of them has "
                                               "no library copy") != std::string::npos &&
              stuckText.find("\"Swap, then delete\" points") == std::string::npos,
          "a shadow or unlisted row: named, and no swap offered (it could never end in gc)");

    // Rows whose volume could not be checked.
    GcIncomeRows unknown = inActive(2);
    unknown.unchecked = 4;
    const std::string unknownText = gcConfirmText(roots, unknown);
    CHECK(unknownText.find("4 playlist rows on a slow volume or under a share link could not be checked. \"Swap, then "
                           "delete\" deletes "
                           "nothing while a row is unchecked.") != std::string::npos,
          "unchecked rows are named");
    CHECK(unknown.offerSwap() && !unknown.clear() && inActive(0).clear() && !inActive(1).clear(),
          "clear only with no income row and nothing unchecked");
    GcIncomeRows onlyUnknown;
    onlyUnknown.unchecked = 1;
    CHECK(!onlyUnknown.offerSwap() && !onlyUnknown.clear() &&
              gcConfirmText(roots, onlyUnknown)
                      .find("1 playlist row on a slow volume or under a share link could not be checked.") !=
                  std::string::npos,
          "unchecked rows alone: named, no swap offered, not clear");
}

static void testSummary() {
    g_context = "summary";
    const ActionRoot a = actionRoot("itk_00000012", "Placed Album");
    const PlacedRootFiles fa = filesOf(a, 2);
    std::vector<GcConfirmRoot> roots = {gcConfirmRoot(a, &fa, "", kPosix)};
    CHECK(gcConfirmSummary(roots, inActive(2)) == "2 path(s): " + a.rootPath + "/01 - Track.wav | " + a.rootPath +
                                            "/02 - Track.wav; Swap, then delete offered (2 income row(s))",
          "paths, then the swap offered with the income rows");
    CHECK(gcConfirmSummary(roots, inActive(0)).find("; Swap, then delete not offered (no income row)") != std::string::npos,
          "no income row: not offered");
    const PlacedRootFiles many = filesOf(a, 5);
    std::vector<GcConfirmRoot> five = {gcConfirmRoot(a, &many, "", kPosix)};
    CHECK(gcConfirmSummary(five, inActive(0)).find("5 path(s): ") == 0 &&
              gcConfirmSummary(five, inActive(0)).find(" (+2 more)") != std::string::npos,
          "three paths, then (+N more)");
    std::vector<GcConfirmRoot> mixed = {gcConfirmRoot(a, &fa, "", kPosix), gcConfirmRoot(actionRoot("itk_00000016", "X"), nullptr, "e", kPosix)};
    CHECK(gcConfirmSummary(mixed, inActive(0)).find("; 1 root(s) without a file list") != std::string::npos,
          "roots without a file list are counted");
    CHECK(gcAllPaths(mixed).size() == 2, "all paths, in order");

    GcIncomeRows spread = inActive(2);
    spread.rows = 3;
    spread.playlists = 2;
    CHECK(gcConfirmSummary(roots, spread).find("; Swap, then delete offered (3 income row(s) in 2 playlist(s))") !=
              std::string::npos,
          "rows in other playlists: the playlists are counted");
    GcIncomeRows stuck = inActive(2);
    stuck.noLibraryCopy = 1;
    CHECK(gcConfirmSummary(roots, stuck).find("; Swap, then delete not offered (2 income row(s), 1 without a library "
                                              "copy)") != std::string::npos,
          "rows Swap never moves: not offered");
    GcIncomeRows unknown = inActive(2);
    unknown.unchecked = 3;
    CHECK(gcConfirmSummary(roots, unknown)
                  .find("offered (2 income row(s)); 3 row(s) not checked (slow volume or share link)") != std::string::npos,
          "unchecked rows are counted");
}

// A reply of `gc <ids> --dry-run --json`.
static EnvelopeResult reply(const char *text, int exitCode) {
    return parseEnvelope(text, exitCode);
}

static std::vector<MutationRoot> namedRoots(const std::vector<ActionRoot> &roots) {
    std::vector<MutationRoot> out;
    for (const ActionRoot &r : roots) out.push_back({r.id, r.rootPath, r.status, r.placedTargetPath});
    return out;
}

static bool has(const std::string &text, const std::string &needle) {
    return text.find(needle) != std::string::npos;
}

// gc's own list (CLI 0.5.0). The rows mirror the CLI's: audio and shadows
// first, then the artifacts.
static void testDryRunList() {
    g_context = "gc-list";
    const ActionRoot a = actionRoot("itk_00000012", "Placed Album");
    const ActionRoot b = actionRoot("itk_00000016", "Loose");
    const PlacedRootFiles fa = filesOf(a, 3);
    const PlacedRootFiles fb = filesOf(b, 2, false);
    const std::vector<GcConfirmRoot> records = {gcConfirmRoot(a, &fa, "", kPosix), gcConfirmRoot(b, &fb, "", kPosix)};
    const std::vector<MutationRoot> named = namedRoots({a, b});

    std::vector<GcConfirmRoot> roots = records;
    GcListState state = applyGcDryRun(roots, named, reply(R"({"ok":true,"data":[
        {"id":"itk_00000012","root_path":"/income/dump/Fixture Artist - Placed Album","dry_run":true,"action":"delete","files":2,
         "paths":[{"path":"/other/mount/01 - Track.wav","kind":"audio","to":null},
                  {"path":"/other/mount/01 - Track.mp3","kind":"shadow","to":null},
                  {"path":"/other/mount/cover.jpg","kind":"artifact","to":null}]},
        {"id":"itk_00000016","root_path":"/income/dump/Fixture Artist - Loose","dry_run":true,"action":"relocate_dj","files":1,
         "paths":[{"path":"/other/mount/02 - Track.wav","kind":"audio","to":"/dj/02 - Track.wav"},
                  {"path":"/other/mount/02.mp3","kind":"shadow","to":"/dj/02.mp3"},
                  {"path":"/other/mount/x.bin","kind":"something_new","to":null}]}],"errors":[]})", 0));
    CHECK(state.list == GcList::Replied && state.error.empty() && roots[0].listed && roots[1].listed, "both listed");
    CHECK(gcAllPaths(roots) == std::vector<std::string>({"/other/mount/01 - Track.wav",
                                                         "/other/mount/01 - Track.mp3 (lower-quality copy)",
                                                         "/other/mount/cover.jpg (other file)",
                                                         "/other/mount/02 - Track.wav (moved to /dj/02 - Track.wav)",
                                                         "/other/mount/02.mp3 (lower-quality copy, moved to /dj/02.mp3)",
                                                         "/other/mount/x.bin"}),
          "the paths as given, with their marks; an unknown kind has none");
    std::string text = gcConfirmText(roots, inActive(0), state);
    CHECK(has(text, "/other/mount/cover.jpg (other file)\n") && !has(text, "covers, cues") && !has(text, "exact list"),
          "no whole-folder note any more: the other files are listed");
    CHECK(has(gcConfirmText(roots, inActive(0), state, 4), "\nand 2 more"), "the cap spans the roots");
    CHECK(has(gcConfirmSummary(roots, inActive(0), state), "6 path(s): /other/mount/01 - Track.wav | ") &&
              has(gcConfirmSummary(roots, inActive(0), state), "; gc's list for 2 of 2 root(s); Swap"),
          "the log summary says whose list it is");

    // A root in errors[], one left out, one without `paths`: each on its
    // record, with the reason.
    g_context = "gc-list-partial";
    roots = records;
    state = applyGcDryRun(roots, named, reply(R"({"ok":false,"data":[
        {"id":"itk_00000012","paths":[{"path":"/m/01.wav","kind":"audio","to":null}]}],
        "errors":[{"code":"E_VERIFY","msg":"target re-verification failed: missing: 01 - Track.wav","path":"/library/A/Loose"}]})", 1));
    CHECK(state.list == GcList::Replied && roots[0].listed && !roots[1].listed, "one of two");
    text = gcConfirmText(roots, inActive(0), state);
    CHECK(text.find("/m/01.wav\n" + b.rootPath + "/01 - Track.wav\n" + b.rootPath + "/02 - Track.wav\n\n") == 0,
          "gc's list for one, the record's for the other");
    CHECK(has(text, "Intake's exact list for Fixture Artist \xE2\x80\x93 Loose could not be read: ") &&
              has(text, "target re-verification failed: missing: 01 - Track.wav") &&
              has(text, "; its files are listed from its record."),
          "with the reason");
    CHECK(!has(text, "gc dry run"), "without the command's name in it");
    CHECK(has(gcConfirmSummary(roots, inActive(0), state), "; gc's list for 1 of 2 root(s)"), "1 of 2 in the log");

    roots = records;
    state = applyGcDryRun(roots, named, reply(R"({"ok":true,"data":[
        {"id":"itk_00000012","skipped":"too_young"},{"id":"itk_00000016","paths":[]}],"errors":[]})", 0));
    CHECK(!roots[0].listed && roots[0].listError == "it lists no files for this album", "a row without paths");
    CHECK(roots[1].listed && roots[1].gcFiles.empty(), "an empty list is gc's answer: nothing left");
    CHECK(has(gcConfirmText(roots, inActive(0), state), "covers, cues"),
          "a whole-folder root on its record keeps the note");
    roots = {gcConfirmRoot(b, &fb, "", kPosix)};
    state = applyGcDryRun(roots, named, reply(R"({"ok":true,"data":[{"id":"itk_00000016","paths":[]}],"errors":[]})", 0));
    CHECK(gcConfirmText(roots, inActive(0), state).find("Intake finds no local files left to delete.\n\n") == 0,
          "nothing left at all");

    // A list with an entry that names no path is no list.
    for (const char *bad : {R"([{"kind":"audio"}])", R"(["/m/01.wav"])", R"([{"path":""}])", R"({"path":"/m"})", "null"}) {
        roots = {gcConfirmRoot(a, &fa, "", kPosix)};
        const std::string body = std::string(R"({"ok":true,"data":[{"id":"itk_00000012","paths":)") + bad + R"(}],"errors":[]})";
        state = applyGcDryRun(roots, named, reply(body.c_str(), 0));
        CHECK(!roots[0].listed && gcAllPaths(roots).size() == 3, bad);
    }

    // The whole call failed: one line.
    g_context = "gc-list-failed";
    roots = records;
    state = applyGcDryRun(roots, named, reply(R"({"ok":false,"data":null,"errors":[{"code":"E_BAD_RULES","msg":"structure.yaml does not parse","path":null}]})", 2));
    CHECK(state.list == GcList::Failed && has(state.error, "structure.yaml does not parse"), "one reason for all");
    text = gcConfirmText(roots, inActive(0), state);
    CHECK(has(text, "\n\nIntake's exact list could not be read: ") &&
              has(text, "; this list comes from the albums' records.") && countOf(text, "could not be read") == 1,
          "one line, not one per album");
    CHECK(has(gcConfirmSummary(roots, inActive(0), state), "; from the records: gc's list failed: "), "in the log");
    roots = records;
    state = applyGcDryRun(roots, named, hostNoCli("no output"));
    CHECK(state.list == GcList::Failed && !state.error.empty(), "no usable reply");
    roots = {gcConfirmRoot(a, &fa, "", kPosix)};
    state = applyGcDryRun(roots, named, reply(R"({"ok":true,"data":[],"errors":[]})", 0));
    CHECK(state.list == GcList::Failed && state.error == "it leaves this album out", "an empty reply");
    CHECK(has(gcConfirmText(roots, inActive(0), state), "; this list comes from the album's record."), "one album");
    // Two albums, two reasons: each with its own.
    roots = records;
    state = applyGcDryRun(roots, named, reply(R"({"ok":false,"data":null,"errors":[
        {"code":"E_NO_JOURNAL","msg":"journal record missing","path":"/income/dump/Fixture Artist - Placed Album"},
        {"code":"E_VERIFY","msg":"target re-verification failed","path":"/library/A/Loose"}]})", 2));
    CHECK(state.list == GcList::Replied && has(roots[0].listError, "journal record missing") &&
              has(roots[1].listError, "target re-verification failed"),
          "two reasons stay apart");

    // Late, and another album's dry run.
    g_context = "gc-list-none";
    roots = {gcConfirmRoot(a, &fa, "", kPosix)};
    state.list = GcList::Late;
    text = gcConfirmText(roots, inActive(0), state);
    CHECK(has(text, "\n\nIntake's exact list did not come within 10 s; this list comes from the album's record.\n\n"), "late");
    CHECK(text.find(a.rootPath + "/01 - Track.wav\n") == 0 && has(text, "covers, cues"), "the record's list, as before");
    CHECK(has(gcConfirmSummary(roots, inActive(0), state), "; from the records: gc's list is late"), "in the log");
    state.list = GcList::OtherAlbum;
    CHECK(has(gcConfirmText(roots, inActive(0), state),
              "Intake is still checking another album; this list comes from the album's record."),
          "another album's dry run");
    state.list = GcList::Late;
    std::vector<GcConfirmRoot> unreadable = {gcConfirmRoot(a, nullptr, "no sidecar", kPosix)};
    text = gcConfirmText(unreadable, inActive(0), state);
    CHECK(has(text, "did not come within 10 s.\n") && has(text, "could not be read: no sidecar."),
          "no record either: no claim about where a list comes from");
    CHECK(gcUnreadErrors(unreadable) == std::vector<std::string>({"no sidecar"}), "a root with neither list");

    // gc's list makes up for a sidecar that could not be read.
    state = applyGcDryRun(unreadable, named, reply(R"({"ok":true,"data":[{"id":"itk_00000012","paths":[
        {"path":"/m/01.wav","kind":"audio","to":null}]}],"errors":[]})", 0));
    text = gcConfirmText(unreadable, inActive(0), state);
    CHECK(text.find("/m/01.wav\n\n") == 0 && !has(text, "could not be read") && gcUnreadErrors(unreadable).empty(),
          "listed, and no error left to name");
    CHECK(!has(gcConfirmSummary(unreadable, inActive(0), state), "without a file list"), "nor in the log");

    // A late reply replaces what an earlier one left.
    roots = records;
    applyGcDryRun(roots, named, hostNoCli("no output"));
    state = applyGcDryRun(roots, named, reply(R"({"ok":true,"data":[{"id":"itk_00000012","paths":[]},{"id":"itk_00000016","paths":[]}],"errors":[]})", 0));
    CHECK(state.list == GcList::Replied && roots[0].listError.empty() && roots[1].listed, "the later one counts");

    // The reply of a dry run that named more albums than these: the other
    // album's error is not theirs.
    roots = {gcConfirmRoot(b, &fb, "", kPosix)};
    state = applyGcDryRun(roots, named, reply(R"({"ok":false,"data":null,"errors":[
        {"code":"E_VERIFY","msg":"target re-verification failed","path":"/library/A/Placed Album"}]})", 2));
    CHECK(!has(state.error, "re-verification"), "an error of an album not asked about");
}

static void testDryRunUse() {
    g_context = "gc-dry-run-use";
    const std::vector<std::string> one = {"itk_00000012"};
    const std::vector<std::string> two = {"itk_00000012", "itk_00000016"};
    CHECK(gcDryRunUse(one, {}) == GcDryRunUse::Start, "none running: start one");
    CHECK(gcDryRunUse(one, one) == GcDryRunUse::Wait, "one for the same album running: wait for it");
    CHECK(gcDryRunUse(one, two) == GcDryRunUse::Wait, "it covers the album");
    CHECK(gcDryRunUse(two, one) == GcDryRunUse::Without, "it covers only one of the two");
    CHECK(gcDryRunUse({"itk_00000016"}, one) == GcDryRunUse::Without, "it is for another album");
}

static void testRecheck() {
    g_context = "recheck";
    std::map<std::string, IntakeRecord> now = {
        {"itk_00000012", current("itk_00000012", IntakeStatus::Placed, true)},
        {"itk_00000013", current("itk_00000013", IntakeStatus::GcDone, true)},
        {"itk_00000014", current("itk_00000014", IntakeStatus::Rejected, false)},
        {"itk_00000020", current("itk_00000020", IntakeStatus::Placed, false)},
    };
    auto lookup = [&now](const std::string &id) -> const IntakeRecord * {
        auto it = now.find(id);
        return it == now.end() ? nullptr : &it->second;
    };
    std::vector<ActionRoot> captured = {actionRoot("itk_00000012", "A"), actionRoot("itk_00000013", "B"),
                                        actionRoot("itk_00000014", "C"), actionRoot("itk_00000020", "D"),
                                        actionRoot("itk_00000099", "E")};
    const GcRecheck r = recheckGcRoots(captured, lookup);
    CHECK(r.keep.size() == 1 && r.keep[0].id == "itk_00000012" && r.keep[0].placedTargetPath == "/library/A/now",
          "the root still placed and verified is kept, with the current target");
    CHECK(r.dropped.size() == 4, "the others are dropped");
    CHECK(r.dropped[0] == std::make_pair(std::string("itk_00000013"), std::string("now gc_done, not placed")),
          "gc_done meanwhile (deleted already)");
    CHECK(r.dropped[1].first == "itk_00000014" && r.dropped[1].second == "now rejected, not placed",
          "rejected is never collected");
    CHECK(r.dropped[2].first == "itk_00000020" && r.dropped[2].second == "placed.verified is no longer true",
          "placed without placed.verified");
    CHECK(r.dropped[3].first == "itk_00000099" && r.dropped[3].second == "no longer listed by intake status",
          "gone from status");
    CHECK(recheckGcRoots({}, lookup).keep.empty() && recheckGcRoots(captured, nullptr).keep.empty(),
          "nothing captured, or no lookup: nothing kept");
}

TEST(suite) {
    testPaths();
    testText();
    testSummary();
    testDryRunList();
    testDryRunUse();
    testRecheck();
}
