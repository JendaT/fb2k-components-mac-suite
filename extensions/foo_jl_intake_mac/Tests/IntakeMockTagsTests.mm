//
//  IntakeMockTagsTests.mm
//  foo_jl_intake_mac
//
//  Tests for the mock CLI's tag commands (tag plan Part 1 step 3,
//  Tests/mock-cli/README.md "Tag review"), scenario `tags`:
//   - version 0.4.0 lists tags and tag-apply;
//   - tags: the offline reply (no lookup sources) and the online one, by id
//     and by --release-dir, with the CLI's refusals (placing, unknown id,
//     an income folder, a folder with no record); every canned entry parses
//     through IntakeTagReview whole;
//   - tag-apply: each form's canned reply, the choices file copied into the
//     state folder, the refusals that need no tag reading (forms, status,
//     the stale comparison);
//   - mode files by form (<cmd>.dry-run.mode, .offline.mode, .online.mode
//     before <cmd>.mode), exit2 with every tag error code, garbage, empty;
//   - the stale mode: E_BAD_STATUS once the album is placed meanwhile, the
//     later replies placed;
//   - tags.next (applied before the reply), the issues recovery_pending and
//     write_in_progress;
//   - a write state that retitles a library WAV and keeps its mtime, then
//     the undo state;
//   - a choices file the model writes, sent through tag-apply as is.
//  Every directory is a fresh temp state (MockCliSupport), nothing real is
//  touched.
//
// TEST_DEPS: src/Core/IntakeTagReview.mm
// TEST_DEPS: src/Core/IntakePathNS.mm
// TEST_DEPS: src/Core/IntakeJsonNS.mm
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakeTagReview.h"
#include "MockCliSupport.h"
#include "JsonTestSupport.h"
#include "TestHarness.h"

#include <sys/stat.h>

#include <string>
#include <vector>

using namespace intake;

namespace {

const char *const kResolved = "itk_000a0003";
const char *const kApproved = "itk_000a0007";
const char *const kPlacing = "itk_000a0008";
const char *const kPlaced = "itk_000a0009";
const char *const kLib09 = "/root/library/music.hq/Test Collection A/UAT Artist/UAT Artist - 2026 - 09 Placed";
const char *const kLib07 = "/root/library/music.hq/Test Collection A/UAT Artist/UAT Artist - 2026 - 07 Approved";

int runMock(const std::string &state, const std::vector<std::string> &args, std::string &out) {
    std::vector<std::string> argv = {mock::mockPath()};
    argv.insert(argv.end(), args.begin(), args.end());
    return mock::runCapture(argv, mock::mockEnv(state), out);
}

NSDictionary *parse(const std::string &out) {
    NSData *data = [NSData dataWithBytes:out.data() length:out.size()];
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    return [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : nil;
}

std::string str(id value) {
    return [value isKindOfClass:[NSString class]] ? std::string([(NSString *)value UTF8String]) : std::string();
}

std::string firstCode(NSDictionary *envelope) {
    NSArray *errors = envelope[@"errors"];
    if (![errors isKindOfClass:[NSArray class]] || errors.count == 0) return std::string();
    return str(errors[0][@"code"]);
}

// A call whose envelope is exit 2, data null, the one error `code`.
bool failsWith(const std::string &state, const std::vector<std::string> &args, const std::string &code) {
    std::string out;
    const int rc = runMock(state, args, out);
    NSDictionary *env = parse(out);
    const bool ok = rc == 2 && env && env[@"data"] == [NSNull null] && firstCode(env) == code;
    if (!ok) printf("  wanted %s, got exit %d: %s\n", code.c_str(), rc, out.c_str());
    return ok;
}

TagsParseResult tagsReply(const std::string &state, const std::string &id, bool offline) {
    std::string out;
    std::vector<std::string> args = {"tags", id};
    if (offline) args.push_back("--offline");
    args.push_back("--json");
    runMock(state, args, out);
    NSDictionary *env = parse(out);
    return parseTagsReply(jsonOf(env[@"data"]), TagReleaseRef{id, ""});
}

TagApplyReply applyReply(const std::string &state, const std::vector<std::string> &args, int *rc = nullptr) {
    std::string out;
    const int code = runMock(state, args, out);
    if (rc) *rc = code;
    return parseTagApplyReply(jsonOf(parse(out)[@"data"]));
}

std::string choicesFile(const std::string &dir, const char *filesFrom) {
    const std::string path = dir + "/choices-" + filesFrom + ".json";
    mock::writeFile(path, std::string("{\"files_from\": \"") + filesFrom +
                              "\", \"releases\": {\"mb\": null, \"discogs\": null}, \"changes\": [{\"path\": \"01 - Test "
                              "Track One.wav\", \"field\": \"TITLE\", \"source\": \"user\", \"value\": [\"x\"], "
                              "\"expect\": [\"01 - Test Track One\"]}]}\n");
    return path;
}

bool mtimeOf(const std::string &path, struct timespec &out) {
    struct stat st;
    if (stat(path.c_str(), &st) != 0) return false;
    out = st.st_mtimespec;
    return true;
}

} // namespace

static void testVersionAndTags() {
    g_context = "tags";
    const std::string state = mock::setupState("tags");
    CHECK(!state.empty(), "scenario tags sets up");
    std::string out;
    CHECK(runMock(state, {"version", "--json"}, out) == 0, "version answers");
    NSDictionary *v = parse(out)[@"data"];
    CHECK([v[@"cli"] isEqual:@"0.4.0"] && [v[@"commands"] containsObject:@"tags"] &&
              [v[@"commands"] containsObject:@"tag-apply"],
          "CLI 0.4.0 with both tag commands listed");

    TagsParseResult offline = tagsReply(state, kResolved, true);
    CHECK(offline.ok && offline.skipped == 0 && !offline.release.mb.present && !offline.release.discogs.present &&
              offline.release.issues.size() == 2 && offline.release.filesFrom == TagFilesFrom::Income,
          "tags --offline: no lookup sources, the offline misses as issues");
    TagsParseResult online = tagsReply(state, kResolved, false);
    CHECK(online.ok && online.skipped == 0 && online.release.mb.present && online.release.discogs.present &&
              online.release.canonical && online.release.discogsAlignment == TagAlignment::Partial,
          "tags online: MusicBrainz, Discogs (partial) and the spelling list");
    CHECK(online.release.rootPath == state + "/root/income/uat/UAT Artist - 03 Resolved", "@ROOT@ replaced");
    TagsParseResult placed = tagsReply(state, kPlaced, true);
    CHECK(placed.ok && placed.release.filesFrom == TagFilesFrom::Library && placed.release.releaseDir == state + kLib09,
          "a placed root: the library files, release_dir its target");

    // Every canned entry, online and offline, parses whole.
    int whole = 0, total = 0;
    for (int n = 1; n <= 15; n++) {
        char id[16];
        snprintf(id, sizeof id, "itk_000a00%02x", n);
        if (std::string(id) == kPlacing) continue;
        for (bool off : {true, false}) {
            total++;
            TagsParseResult r = tagsReply(state, id, off);
            if (r.ok && r.skipped == 0 && r.release.tracks.size() >= 2 && r.release.album.size() == 7) whole++;
            else printf("  %s offline=%d: %s skipped %zu\n", id, off, r.error.c_str(), r.skipped);
        }
    }
    CHECK_EQ(whole, total, "every tags fixture parses through the model whole");

    CHECK(failsWith(state, {"tags", kPlacing, "--json"}, "E_BAD_STATUS"), "placing: E_BAD_STATUS");
    CHECK(failsWith(state, {"tags", "itk_000a0099", "--json"}, "E_NOT_FOUND"), "unknown id: E_NOT_FOUND");
    CHECK(failsWith(state, {"tags", "--json"}, "E_BAD_ARGS"), "no release: E_BAD_ARGS");
    runMock(state, {"tags", kResolved, kPlaced, "--offline", "--json"}, out);
    NSArray *two = parse(out)[@"data"];
    CHECK([two isKindOfClass:[NSArray class]] && two.count == 2, "two refs: two entries");

    const std::string lib = state + kLib09;
    CHECK(runMock(state, {"tags", "--release-dir", lib + "/", "--json"}, out) == 0 &&
              [parse(out)[@"data"][0][@"id"] isEqual:@"itk_000a0009"],
          "--release-dir: the root placed there");
    CHECK(failsWith(state, {"tags", "--release-dir", state + "/root/income/uat/UAT Artist - 03 Resolved", "--json"},
                    "E_BAD_ARGS"),
          "--release-dir in an income folder: E_BAD_ARGS");
    CHECK(failsWith(state, {"tags", "--release-dir", state + "/root/library/elsewhere", "--json"}, "E_NOT_FOUND"),
          "--release-dir with no record: E_NOT_FOUND");
    CHECK(failsWith(state, {"tags", "--release-dir", "library/x", "--json"}, "E_BAD_ARGS"), "a relative dir: E_BAD_ARGS");
    CHECK(failsWith(state, {"tags", kResolved, "--release-dir", lib, "--json"}, "E_BAD_ARGS"), "both forms: E_BAD_ARGS");
    CHECK(failsWith(state, {"tags", kResolved, "--json", "--mb"}, "E_BAD_ARGS"), "--mb without its value: E_BAD_ARGS");
}

static void testTagApplyForms() {
    g_context = "tag-apply";
    const std::string state = mock::setupState("tags");
    const std::string scratch = mock::newDir("choices");
    const std::string income = choicesFile(scratch, "income");
    int rc = -1;
    TagApplyReply store = applyReply(state, {"tag-apply", kResolved, "--choices", income, "--json"}, &rc);
    CHECK(rc == 0 && store.ok && store.mode == "stored" && !store.applied.empty(), "--choices before placement: stored");
    CHECK(mock::readFile(state + "/tag-apply.choices.json") == mock::readFile(income),
          "the choices file is copied into the state folder");
    TagApplyReply preview =
        applyReply(state, {"tag-apply", kApproved, "--choices", income, "--dry-run", "--offline", "--json"}, &rc);
    CHECK(rc == 0 && preview.mode == "stored" && preview.hasTargetPath &&
              preview.targetAfter.find("(Remastered)") != std::string::npos,
          "Preview of the approved root: the target folder changes");
    CHECK(mock::fileExists(state + "/tag-apply.dry-run.choices.json"), "a dry run's copy has its own name");
    TagApplyReply better = applyReply(
        state, {"tag-apply", kResolved, "--all-better", "--files-from", "income", "--dry-run", "--offline", "--json"}, &rc);
    CHECK(rc == 0 && better.applied.size() > 10 && better.skipped.size() == 1 && better.skipped[0].reason == "ambiguous" &&
              better.skipped[0].pathNull,
          "Pick all better: the better rows, DATE ambiguous");
    TagApplyReply clear = applyReply(state, {"tag-apply", kResolved, "--clear", "--json"}, &rc);
    CHECK(rc == 0 && clear.mode == "cleared", "--clear before placement");

    const std::string library = choicesFile(scratch, "library");
    TagApplyReply write = applyReply(state, {"tag-apply", kPlaced, "--choices", library, "--json"}, &rc);
    CHECK(rc == 0 && write.mode == "written" && write.undoId == "u_000a00090001" && write.releaseDir == state + kLib09,
          "--choices after placement: written, with its undo id");
    TagApplyReply undo = applyReply(state, {"tag-apply", kPlaced, "--undo", "u_000a00090001", "--json"}, &rc);
    CHECK(rc == 0 && undo.mode == "undone" && undo.applied.size() == 1 && undo.applied[0].source == "undo", "--undo");
    TagApplyReply recover = applyReply(state, {"tag-apply", kPlaced, "--recover", "--json"}, &rc);
    CHECK(rc == 0 && recover.mode == "recovered" && recover.recovered == "finished", "--recover");
    TagApplyReply byDir = applyReply(state, {"tag-apply", "--release-dir", state + kLib09, "--choices", library,
                                             "--dry-run", "--json"},
                                     &rc);
    CHECK(rc == 0 && byDir.mode == "written" && byDir.undoId.empty(), "by --release-dir: the root placed there");

    struct Refusal {
        std::vector<std::string> args;
        const char *code;
        const char *what;
    } refusals[] = {
        {{"tag-apply", kResolved, "--json"}, "E_BAD_ARGS", "no form"},
        {{"tag-apply", kResolved, "--clear", "--recover", "--json"}, "E_BAD_ARGS", "two forms"},
        {{"tag-apply", "--choices", income, "--json"}, "E_BAD_ARGS", "no release"},
        {{"tag-apply", kResolved, kPlaced, "--choices", income, "--json"}, "E_BAD_ARGS", "two releases"},
        {{"tag-apply", kResolved, "--all-better", "--files-from", "nas", "--dry-run", "--json"}, "E_BAD_ARGS",
         "a bad --files-from"},
        {{"tag-apply", kResolved, "--choices", scratch + "/missing.json", "--json"}, "E_BAD_ARGS", "a missing file"},
        {{"tag-apply", kResolved, "--clear", "--remember-artist", "--json"}, "E_BAD_ARGS", "--remember-artist alone"},
        {{"tag-apply", "itk_000a0001", "--choices", income, "--json"}, "E_BAD_STATUS", "a new root"},
        {{"tag-apply", "itk_000a000e", "--choices", income, "--json"}, "E_BAD_STATUS", "a rejected root"},
        {{"tag-apply", kPlacing, "--choices", income, "--json"}, "E_BAD_STATUS", "a placing root"},
        {{"tag-apply", kPlaced, "--choices", income, "--json"}, "E_BAD_STATUS", "income stated, placed: stale"},
        {{"tag-apply", kResolved, "--choices", library, "--json"}, "E_BAD_STATUS", "library stated, not placed"},
        {{"tag-apply", kPlaced, "--all-better", "--files-from", "income", "--dry-run", "--json"}, "E_BAD_STATUS",
         "--files-from income on a placed root"},
        {{"tag-apply", kPlaced, "--clear", "--json"}, "E_BAD_STATUS", "--clear after placement"},
        {{"tag-apply", kResolved, "--undo", "u1", "--json"}, "E_BAD_STATUS", "--undo before placement"},
        {{"tag-apply", "itk_000a0099", "--choices", income, "--json"}, "E_NOT_FOUND", "an unknown id"},
    };
    int refused = 0;
    for (const Refusal &r : refusals) {
        if (failsWith(state, r.args, r.code)) refused++;
        else printf("  (%s)\n", r.what);
    }
    CHECK_EQ(refused, (int)(sizeof refusals / sizeof refusals[0]), "the CLI's refusals, exit 2 with data null");
    std::string out;
    runMock(state, {"tag-apply", kPlaced, "--choices", income, "--json"}, out);
    CHECK(out.find("placed meanwhile") != std::string::npos && out.find("reopen the comparison") != std::string::npos,
          "the stale refusal says so, as 0.4.0 does");
}

static void testModesByForm() {
    g_context = "modes";
    const std::string state = mock::setupState("tags");
    const std::string scratch = mock::newDir("choices");
    const std::string income = choicesFile(scratch, "income");
    mock::writeFile(state + "/tags.offline.mode", "exit2 E_TAG_WRITER\n");
    CHECK(failsWith(state, {"tags", kResolved, "--offline", "--json"}, "E_TAG_WRITER"), "tags.offline.mode: the offline read");
    CHECK(tagsReply(state, kResolved, false).ok, "the lookup still answers");
    remove((state + "/tags.offline.mode").c_str());
    mock::writeFile(state + "/tags.online.mode", "exit2 E_NO_TARGET\n");
    CHECK(failsWith(state, {"tags", kResolved, "--json"}, "E_NO_TARGET") && tagsReply(state, kResolved, true).ok,
          "tags.online.mode: only the lookup");
    mock::writeFile(state + "/tags.mode", "exit2 E_BAD_RULES\n");
    CHECK(failsWith(state, {"tags", kResolved, "--json"}, "E_NO_TARGET") &&
              failsWith(state, {"tags", kResolved, "--offline", "--json"}, "E_BAD_RULES"),
          "a form's file wins over <cmd>.mode, which covers the rest");
    remove((state + "/tags.online.mode").c_str());
    remove((state + "/tags.mode").c_str());

    mock::writeFile(state + "/tag-apply.offline.mode", "exit2 E_LOCKED\n");
    mock::writeFile(state + "/tag-apply.dry-run.mode", "exit2 E_NO_CHANGES\n");
    CHECK(failsWith(state, {"tag-apply", kResolved, "--choices", income, "--dry-run", "--offline", "--json"},
                    "E_NO_CHANGES"),
          "tag-apply --dry-run --offline: the dry-run file first");
    int rc = -1;
    CHECK(applyReply(state, {"tag-apply", kResolved, "--choices", income, "--json"}, &rc).ok && rc == 0,
          "the real call (online) answers");
    remove((state + "/tag-apply.dry-run.mode").c_str());
    CHECK(failsWith(state, {"tag-apply", kResolved, "--choices", income, "--dry-run", "--offline", "--json"}, "E_LOCKED"),
          "then the offline file");
    remove((state + "/tag-apply.offline.mode").c_str());

    const char *codes[] = {"E_TAG_WRITER", "E_TAG_CONFLICT", "E_UNDO_CONFLICT", "E_NO_CHANGES", "E_NOT_FOUND_OFFLINE",
                           "E_BAD_RULES",  "E_BAD_STATUS",   "E_LOCKED",        "E_NO_TARGET",  "E_NOT_FOUND",
                           "E_NO_JOURNAL", "E_VERIFY",       "E_INTERNAL",      "E_BAD_ARGS"};
    int forced = 0;
    for (const char *code : codes) {
        mock::setMode(state, "tag-apply", std::string("exit2 ") + code);
        if (failsWith(state, {"tag-apply", kPlaced, "--recover", "--json"}, code)) forced++;
    }
    CHECK_EQ(forced, (int)(sizeof codes / sizeof codes[0]), "exit2 forces every code the window handles");
    mock::setMode(state, "tag-apply", "garbage");
    std::string out;
    CHECK(runMock(state, {"tag-apply", kPlaced, "--recover", "--json"}, out) == 0 && !parse(out), "garbage");
    mock::setMode(state, "tag-apply", "empty");
    CHECK(runMock(state, {"tag-apply", kPlaced, "--recover", "--json"}, out) == 0 && out.empty(), "empty");
}

static void testStale() {
    g_context = "stale";
    const std::string state = mock::setupState("tags");
    const std::string scratch = mock::newDir("choices");
    mock::setMode(state, "tag-apply", "stale");
    CHECK(tagsReply(state, kApproved, true).release.filesFrom == TagFilesFrom::Income, "before: the income files");
    CHECK(failsWith(state, {"tag-apply", kApproved, "--choices", choicesFile(scratch, "income"), "--json"}, "E_BAD_STATUS"),
          "the comparison of the income files: E_BAD_STATUS");
    TagsParseResult after = tagsReply(state, kApproved, true);
    CHECK(after.ok && after.release.status == "placed" && after.release.filesFrom == TagFilesFrom::Library &&
              after.release.releaseDir == state + kLib07,
          "later tags replies show the album placed");
    const std::string wav = state + kLib07 + "/01 - Test Track One.wav";
    struct timespec before {}, later {};
    CHECK(mtimeOf(wav, before), "its library copy exists");
    int rc = -1;
    TagApplyReply write =
        applyReply(state, {"tag-apply", kApproved, "--choices", choicesFile(scratch, "library"), "--json"}, &rc);
    CHECK(rc == 0 && write.mode == "written", "a reopened comparison (library) writes");
    CHECK(mtimeOf(wav, later) && later.tv_sec == before.tv_sec && later.tv_nsec == before.tv_nsec,
          "the placement state is applied once");
    CHECK(failsWith(state, {"tag-apply", kApproved, "--clear", "--json"}, "E_BAD_STATUS"), "--clear now refused");
}

static void testStatesAndIssues() {
    g_context = "states";
    const std::string state = mock::setupState("tags");
    mock::writeFile(state + "/tags.next", "tags-09-recovery-pending\ntags-09-write-in-progress\ntags-09-clean\n");
    TagsParseResult owed = tagsReply(state, kPlaced, true);
    CHECK(owed.ok && owed.release.recoveryPending && !owed.release.writeInProgress,
          "tags.next applies before the reply: recovery_pending at once");
    TagReviewModel m;
    m.open(owed.release);
    CHECK(!m.picksEnabled() && !m.applyState().enabled, "the model: no picks, no Apply");
    TagsParseResult running = tagsReply(state, kPlaced, false);
    CHECK(running.ok && running.release.writeInProgress && !running.release.recoveryPending, "then write_in_progress");
    TagsParseResult clean = tagsReply(state, kPlaced, true);
    CHECK(clean.ok && !clean.release.writeInProgress && !clean.release.recoveryPending, "then clean");
    CHECK(tagsReply(state, kPlaced, true).ok && !mock::fileExists(state + "/tags.next"), "the queue is used up");

    mock::writeFile(state + "/tags.next", "tags-03-stored\n");
    TagsParseResult stored = tagsReply(state, kResolved, true);
    TagReviewModel s;
    s.open(stored.release);
    CHECK(stored.ok && stored.release.choices.present && s.picks().size() == 2 && !s.hasUnappliedPicks(),
          "tags-03-stored: the stored choices become applied picks");
}

static void testWriteState() {
    g_context = "write-state";
    const std::string state = mock::setupState("tags");
    const std::string scratch = mock::newDir("choices");
    const std::string wav = state + kLib09 + "/01 - Test Track One.wav";
    struct timespec before {}, after {};
    CHECK(mtimeOf(wav, before), "the library copy exists");
    const std::string oldBytes = mock::readFile(wav);
    CHECK(oldBytes.find("INAM") != std::string::npos && oldBytes.find("01 - Test Track One") != std::string::npos,
          "its INFO title is the file name");
    mock::writeFile(state + "/tag-apply.next", "tags-09-written\n");
    int rc = -1;
    TagApplyReply write = applyReply(state, {"tag-apply", kPlaced, "--choices", choicesFile(scratch, "library"), "--json"}, &rc);
    CHECK(rc == 0 && write.mode == "written", "the write answers");
    const std::string newBytes = mock::readFile(wav);
    CHECK(newBytes.find("Test Track One") != std::string::npos && newBytes.find("01 - Test Track One") == std::string::npos,
          "the WAV's INFO title is rewritten");
    CHECK(mtimeOf(wav, after) && after.tv_sec == before.tv_sec && after.tv_nsec == before.tv_nsec,
          "its mtime is put back, to the nanosecond (touch -r)");
    TagsParseResult reread = tagsReply(state, kPlaced, true);
    CHECK(reread.ok && reread.release.row("01 - Test Track One.wav", "TITLE")->current[0].value == TagValue({"Test Track One"}) &&
              tagUndoMenu(reread.release).size() == 1,
          "tags shows the new title and the write's undo record");

    mock::writeFile(state + "/tag-apply.next", "tags-09-undone\n");
    TagApplyReply undo = applyReply(state, {"tag-apply", kPlaced, "--undo", "u_000a00090001", "--json"}, &rc);
    CHECK(rc == 0 && undo.mode == "undone", "the undo answers");
    struct timespec undone {};
    CHECK(mock::readFile(wav).find("01 - Test Track One") != std::string::npos && mtimeOf(wav, undone) &&
              undone.tv_sec == before.tv_sec && undone.tv_nsec == before.tv_nsec,
          "the old title is back, the mtime kept");
    TagsParseResult back = tagsReply(state, kPlaced, true);
    std::vector<TagUndoRecord> menu = tagUndoMenu(back.release);
    CHECK(menu.size() == 2 && menu[0].undoId == "u_000a00090002", "the undo list: the undo's own record first");
    mock::writeFile(state + "/tag-apply.next", "tags-09-written\n");
    applyReply(state, {"tag-apply", kPlaced, "--choices", choicesFile(scratch, "library"), "--dry-run", "--json"}, &rc);
    CHECK(rc == 0 && mock::fileExists(state + "/tag-apply.next") &&
              mock::readFile(wav).find("01 - Test Track One") != std::string::npos,
          "a dry run takes no .next line");
}

static void testModelRoundTrip() {
    g_context = "round-trip";
    const std::string state = mock::setupState("tags");
    TagsParseResult online = tagsReply(state, kResolved, false);
    TagReviewModel m;
    m.open(online.release);
    CHECK(m.pickCandidate("", "ALBUMARTIST", TagSource::Mb) == TagPickStatus::Ok &&
              m.pickTyped("01 - Test Track One.wav", "TITLE", "Test Track One (Live)") == TagPickStatus::Ok,
          "picks on the mock's reply");
    TagChoicesFile file = m.choicesFile();
    CHECK(file.ok && file.changes == 2, "the model writes the choices");
    const std::string path = mock::newDir("model") + "/tagchoices-1.json";
    mock::writeFile(path, file.json, 0600);
    int rc = -1;
    TagApplyReply preview = applyReply(state, {"tag-apply", kResolved, "--choices", path, "--dry-run", "--offline", "--json"}, &rc);
    CHECK(rc == 0 && preview.ok && preview.mode == "stored", "the mock takes it");
    CHECK(mock::readFile(state + "/tag-apply.dry-run.choices.json") == file.json, "and keeps an exact copy");
    std::string log = mock::lastLine(mock::callsLog(state));
    CHECK(log == std::string("tag-apply\t") + kResolved + "\t--choices\t" + path + "\t--dry-run\t--offline\t--json",
          "calls.log has the argv");
}

int main(void) {
    @autoreleasepool {
        mock::trackedMutex();
        mock::tracked();
        atexit([] { mock::killLeftovers(); });
        testVersionAndTags();
        testTagApplyForms();
        testModesByForm();
        testStale();
        testStatesAndIssues();
        testWriteState();
        testModelRoundTrip();
        mock::killLeftovers();
        mock::removeTempRoot();
    }
    TEST_MAIN_END();
}
