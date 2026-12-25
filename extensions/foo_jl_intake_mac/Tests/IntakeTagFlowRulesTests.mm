//
//  IntakeTagFlowRulesTests.mm
//  foo_jl_intake_mac
//
//  The tag review flow's decisions (Core/IntakeTagFlowRules.h, tag plan
//  Part 1 step 5):
//   - the request of every call, by id and by --release-dir, with and
//     without --offline (a window opened by Look up by audio leaves it out
//     of every call), each one accepted by IntakeCommandArgs; the class of
//     each (reads ReadOnly, writes TagWrite) and its lane holder;
//   - the write forms and their status bar kinds, the progress phrases;
//   - the error lines by call and code (After Apply, Errors): re-read,
//     every file re-read, tooltip, the E_BAD_STATUS decision by the
//     re-read (stale, placing, other), E_NOT_FOUND_OFFLINE's audio offer,
//     a timeout and a write without a usable envelope;
//   - the end of a write: the status bar result and count, the re-read
//     set, the console line, the tooltip (exit 0 clears the root's), the
//     first-write switch;
//   - the note after an exit 0 (skipped rows, replaced spellings, the
//     target folder change);
//   - Apply blocked by status, the choices file name, write and sweep.
//
// TEST_DEPS: src/Core/IntakeTagReview.mm src/Core/IntakeErrorMap.mm
// TEST_DEPS: src/Core/IntakeExecuteTracker.mm src/Core/IntakeEnvelope.mm src/Core/IntakeProcess.mm
// TEST_DEPS: src/Core/IntakeMutationResult.mm src/Core/IntakeCommandArgs.mm
// TEST_DEPS: src/Core/IntakePathChecks.mm src/Core/IntakePathNS.mm
// TEST_DEPS: src/Core/IntakeJsonNS.mm
//

#import <Foundation/Foundation.h>

#include "intake/IntakeMutationLane.h"
#include "../src/Core/IntakeErrorMap.h"
#include "../src/Core/IntakeTagFlowRules.h"
#include "JsonTestSupport.h"
#include "TestHarness.h"

#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <string>
#include <vector>

using namespace intake;

namespace {

const char *const kId = "itk_000a0009";
const char *const kDir = "/volume1/music/music.hq/Fixture Artist/Fixture Album";
const char *const kMb = "aaaaaaaa-1111-2222-3333-444444444444";

bool has(const std::vector<std::string> &args, const std::string &a) {
    return std::find(args.begin(), args.end(), a) != args.end();
}

std::string after(const std::vector<std::string> &args, const std::string &a) {
    auto it = std::find(args.begin(), args.end(), a);
    return it == args.end() || it + 1 == args.end() ? std::string() : *(it + 1);
}

CliInvocation build(const CliRequest &r) {
    CliConfig config;
    config.cliPath = "/usr/bin/true";
    config.baseEnvironment = std::vector<std::string>{"HOME=/Users/x"};
    config.cliVersion = "0.4.0";
    config.cliListsCommands = true;
    return buildInvocation(config, r);
}

EnvelopeResult failed(const std::string &code, const std::string &msg = "fixture message") {
    EnvelopeResult e;
    e.outcome = CliOutcome::Failed;
    CliError err;
    err.code = code;
    err.msg = msg;
    e.errors.push_back(err);
    return e;
}

EnvelopeResult ok(id data) {
    EnvelopeResult e;
    e.outcome = CliOutcome::Ok;
    e.data = jsonOf(data);
    return e;
}

EnvelopeResult noCli(const std::string &detail = "empty output") {
    EnvelopeResult e;
    e.outcome = CliOutcome::NoCli;
    e.detail = detail;
    CliError err;
    err.code = "E_NO_CLI";
    err.msg = detail;
    e.errors.push_back(err);
    return e;
}

EnvelopeResult timeout() {
    EnvelopeResult e;
    e.outcome = CliOutcome::Timeout;
    e.detail = "killed at 300 s";
    CliError err;
    err.code = "E_CLI_TIMEOUT";
    err.msg = "no answer within 300 s";
    e.errors.push_back(err);
    return e;
}

id json(const char *text) {
    NSData *bytes = [NSData dataWithBytes:text length:strlen(text)];
    return [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
}

const char *kWritten = R"JSON({"id": "itk_000a0009", "root_path": "/x", "release_dir": "/volume1/music/A",
  "mode": "written", "recovered": null, "undo_id": "u_000a00090001",
  "applied": [{"path": "01 One.wav", "field": "TITLE", "scope": "track", "source": "mb", "before": ["one"], "after": ["One"]},
              {"path": "01 One.wav", "field": "ARTIST", "scope": "track", "source": "canonical", "before": ["A"], "after": ["Ä"]},
              {"path": "02 Two.wav", "field": "ALBUM", "scope": "album", "source": "mb", "before": ["a"], "after": ["A"]}],
  "skipped": [{"path": "03 Three.m4a", "field": "TITLE", "reason": "not_writable"},
              {"path": null, "field": "DATE", "reason": "ambiguous"}],
  "target_path": null, "replaced_spellings": ["Fixture Artist"], "issues": []})JSON";

const char *kRecovered = R"JSON({"id": "itk_000a0009", "release_dir": "/volume1/music/A", "mode": "written",
  "recovered": "finished", "applied": [{"path": "01 One.wav", "field": "TITLE", "scope": "track", "source": "mb",
  "before": ["one"], "after": ["One"]}], "skipped": [], "replaced_spellings": [], "issues": []})JSON";

const char *kStored = R"JSON({"id": "itk_000a0007", "release_dir": null, "mode": "stored", "recovered": null,
  "applied": [{"path": null, "field": "ALBUM", "scope": "album", "source": "mb", "before": ["a"], "after": ["A"]}],
  "skipped": [], "target_path": {"before": "/lib/A/a", "after": "/lib/A/A"}, "replaced_spellings": [], "issues": []})JSON";

} // namespace

static void testRequests() {
    g_context = "requests";
    TagAddress byId{kId, kDir, false};
    TagAddress noId{"", kDir, false};
    TagAddress audio{kId, kDir, true};
    TagCallParams params;
    params.mbRelease = kMb;
    params.discogsRelease = "12345";
    params.filesFrom = "library";
    params.choicesFile = "/Users/x/Library/Caches/foo_jl_intake/tagchoices-1.json";
    params.undoId = "u_000a00090001";
    params.incomeFolders = {"/Volumes/music/fixture-income"};

    struct Case {
        TagCall call;
        const TagAddress *addr;
        CliCommand command;
        bool byDir;
        bool offline;
        bool dryRun;
        CommandClass cls;
    } cases[] = {
        {TagCall::OfflineRead, &byId, CliCommand::Tags, false, true, false, CommandClass::ReadOnly},
        {TagCall::OfflineRead, &noId, CliCommand::Tags, true, true, false, CommandClass::ReadOnly},
        {TagCall::OfflineRead, &audio, CliCommand::Tags, true, false, false, CommandClass::ReadOnly},
        {TagCall::Lookup, &byId, CliCommand::Tags, false, false, false, CommandClass::ReadOnly},
        {TagCall::Lookup, &audio, CliCommand::Tags, true, false, false, CommandClass::ReadOnly},
        {TagCall::FolderRead, &byId, CliCommand::Tags, true, true, false, CommandClass::ReadOnly},
        {TagCall::AudioLookup, &byId, CliCommand::Tags, true, false, false, CommandClass::ReadOnly},
        {TagCall::Preview, &byId, CliCommand::TagApply, false, true, true, CommandClass::ReadOnly},
        {TagCall::Preview, &audio, CliCommand::TagApply, true, false, true, CommandClass::ReadOnly},
        {TagCall::AllBetter, &byId, CliCommand::TagApply, false, true, true, CommandClass::ReadOnly},
        {TagCall::AllBetter, &audio, CliCommand::TagApply, true, false, true, CommandClass::ReadOnly},
        {TagCall::Apply, &byId, CliCommand::TagApply, false, false, false, CommandClass::TagWrite},
        {TagCall::Apply, &audio, CliCommand::TagApply, true, false, false, CommandClass::TagWrite},
        {TagCall::Clear, &byId, CliCommand::TagApply, false, false, false, CommandClass::TagWrite},
        {TagCall::Undo, &byId, CliCommand::TagApply, false, false, false, CommandClass::TagWrite},
        {TagCall::Recover, &noId, CliCommand::TagApply, true, false, false, CommandClass::TagWrite},
    };
    int n = 0;
    for (const Case &c : cases) {
        n++;
        g_context = "requests #" + std::to_string(n);
        const CliRequest r = tagRequest(c.call, *c.addr, params);
        CHECK(r.command == c.command, "the command");
        CHECK(c.byDir ? (r.releaseDir == kDir && r.ids.empty() && r.incomeFolders == params.incomeFolders)
                      : (r.ids == std::vector<std::string>{kId} && r.releaseDir.empty()),
              "one release: by id, or by the folder with the income guard");
        CHECK(r.offline == c.offline, "--offline");
        CHECK(r.dryRun == c.dryRun, "--dry-run");
        CHECK(commandClass(r) == c.cls, "the class");
        CHECK(laneHolderFor(r) == (c.cls == CommandClass::TagWrite ? LaneHolder::TagWrite : LaneHolder::None),
              "only a write takes the lane");
        CHECK(tagCallIsWrite(c.call) == (c.cls == CommandClass::TagWrite), "tagCallIsWrite");
        const CliInvocation inv = build(r);
        CHECK(inv.status == BuildStatus::Ok, ("accepted by IntakeCommandArgs: " + inv.message).c_str());
    }
    g_context = "requests";
    CliRequest lookup = tagRequest(TagCall::Lookup, byId, params);
    CHECK(lookup.mbRelease == kMb && lookup.discogsRelease == "12345", "the lookup names the releases switched to");
    CliInvocation inv = build(lookup);
    CHECK(after(inv.arguments, "--mb") == kMb && after(inv.arguments, "--discogs") == "12345", "--mb and --discogs");
    CliRequest better = tagRequest(TagCall::AllBetter, byId, params);
    inv = build(better);
    CHECK(has(inv.arguments, "--all-better") && after(inv.arguments, "--files-from") == "library" &&
              has(inv.arguments, "--dry-run") && has(inv.arguments, "--offline") && after(inv.arguments, "--mb") == kMb,
          "Pick all better: --all-better --files-from --dry-run --offline with the releases");
    // A switch goes with every read of the comparison, an offline one and
    // one by folder too; never with Apply, Preview or the other writes.
    for (TagCall call : {TagCall::OfflineRead, TagCall::Lookup, TagCall::FolderRead, TagCall::AudioLookup}) {
        for (const TagAddress *addr : {&byId, &noId, &audio}) {
            inv = build(tagRequest(call, *addr, params));
            CHECK(after(inv.arguments, "--mb") == kMb && after(inv.arguments, "--discogs") == "12345",
                  "a switched release goes with every tags call");
        }
    }
    for (TagCall call : {TagCall::Preview, TagCall::Apply, TagCall::Clear, TagCall::Undo, TagCall::Recover}) {
        inv = build(tagRequest(call, byId, params));
        CHECK(!has(inv.arguments, "--mb") && !has(inv.arguments, "--discogs"), "and with no other");
    }
    TagCallParams none = params;
    none.mbRelease.clear();
    none.discogsRelease.clear();
    for (TagCall call : {TagCall::OfflineRead, TagCall::Lookup, TagCall::AllBetter}) {
        inv = build(tagRequest(call, byId, none));
        CHECK(!has(inv.arguments, "--mb") && !has(inv.arguments, "--discogs"), "no switch: the CLI's own release");
    }
    params.rememberArtist = true;
    inv = build(tagRequest(TagCall::Apply, byId, params));
    CHECK(after(inv.arguments, "--choices") == params.choicesFile && has(inv.arguments, "--remember-artist") &&
              !has(inv.arguments, "--dry-run") && !has(inv.arguments, "--offline"),
          "Apply: --choices --remember-artist, no --offline");
    inv = build(tagRequest(TagCall::Undo, byId, params));
    CHECK(after(inv.arguments, "--undo") == "u_000a00090001", "Undo: --undo U");
    inv = build(tagRequest(TagCall::Recover, byId, params));
    CHECK(has(inv.arguments, "--recover"), "Finish: --recover");
    inv = build(tagRequest(TagCall::Clear, byId, params));
    CHECK(has(inv.arguments, "--clear"), "Clear: --clear");
    CHECK(build(tagRequest(TagCall::OfflineRead, TagAddress{}, params)).status == BuildStatus::Refused,
          "no id and no folder: refused");
    CHECK(tagCallOnLookupRunner(TagCall::Lookup) && tagCallOnLookupRunner(TagCall::AudioLookup) &&
              !tagCallOnLookupRunner(TagCall::OfflineRead) && !tagCallOnLookupRunner(TagCall::Preview) &&
              !tagCallOnLookupRunner(TagCall::FolderRead),
          "Stop ends only the lookups");
}

static void testForms() {
    g_context = "forms";
    CHECK(tagWriteFormFor(TagCall::Apply, TagFilesFrom::Income) == TagWriteForm::Store, "Apply before placement stores");
    CHECK(tagWriteFormFor(TagCall::Apply, TagFilesFrom::Library) == TagWriteForm::Write, "after it writes");
    CHECK(tagWriteFormFor(TagCall::Clear, TagFilesFrom::Income) == TagWriteForm::Clear &&
              tagWriteFormFor(TagCall::Undo, TagFilesFrom::Library) == TagWriteForm::Undo &&
              tagWriteFormFor(TagCall::Recover, TagFilesFrom::Library) == TagWriteForm::Recover,
          "the other forms");
    CHECK(tagFormIsLibrary(TagWriteForm::Write) && tagFormIsLibrary(TagWriteForm::Undo) &&
              tagFormIsLibrary(TagWriteForm::Recover) && !tagFormIsLibrary(TagWriteForm::Store) &&
              !tagFormIsLibrary(TagWriteForm::Clear),
          "library forms");
    CHECK(tagActivityKind(TagWriteForm::Store) == ActivityKind::TagStore &&
              tagActivityKind(TagWriteForm::Write) == ActivityKind::TagWrite &&
              tagActivityKind(TagWriteForm::Undo) == ActivityKind::TagUndo &&
              tagActivityKind(TagWriteForm::Clear) == ActivityKind::TagClear &&
              tagActivityKind(TagWriteForm::Recover) == ActivityKind::TagRecover,
          "status bar kinds");
    CHECK(tagProgressActivity(TagCall::OfflineRead, TagFilesFrom::Income) == "Reading the files\xE2\x80\xA6", "reading");
    CHECK(tagProgressActivity(TagCall::Lookup, TagFilesFrom::Income) ==
              "Looking up MusicBrainz and Discogs\xE2\x80\xA6",
          "the lookup");
    CHECK(tagProgressActivity(TagCall::Apply, TagFilesFrom::Library) == "Writing tags\xE2\x80\xA6" &&
              tagProgressDetail(TagCall::Apply, TagFilesFrom::Library) == "(a library write takes a few minutes)",
          "a library write");
    CHECK(tagProgressActivity(TagCall::Apply, TagFilesFrom::Income) == "Storing tag picks\xE2\x80\xA6" &&
              tagProgressDetail(TagCall::Apply, TagFilesFrom::Income).empty(),
          "a store");
    CHECK(tagLaneBusyLine("a background scan") ==
              "Another intake command is running (a background scan): try again when it ends",
          "the lane busy line");
}

static void testErrors() {
    g_context = "errors";
    // Writes, library form.
    TagErrorPlan p = tagErrorPlan(TagCall::Apply, TagWriteForm::Write, failed("E_TAG_CONFLICT"), true);
    CHECK(p.line == "The tags changed since this window read them. Nothing was written." && p.error, "conflict line");
    CHECK(p.reread && p.rereadAllFiles && p.rootTooltip && p.detail.find("fixture message") != std::string::npos,
          "conflict: re-read, every file re-read, tooltip, msg under Details");
    p = tagErrorPlan(TagCall::Undo, TagWriteForm::Undo, failed("E_UNDO_CONFLICT"), true);
    CHECK(p.line == "The tags changed since this window read them. Nothing was written.", "undo conflict");
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Write, failed("E_NO_CHANGES"), true);
    CHECK(p.line == "Nothing to change: none of the picked changes applies. Nothing was written." && !p.rootTooltip &&
              p.reread,
          "E_NO_CHANGES: no tooltip, re-read");
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Write, failed("E_LOCKED"), true);
    CHECK(p.line == "Album busy: another intake command is working on it; try again when it ends." && !p.reread &&
              !p.rereadAllFiles && p.rootTooltip,
          "E_LOCKED: no re-read of any kind");
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Write, failed("E_BAD_ARGS"), true);
    CHECK(p.reread && !p.rereadAllFiles, "E_BAD_ARGS: no file re-read");
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Store, failed("E_TAG_WRITER"), false);
    CHECK(p.line == "The tag helper could not run or failed. Nothing was changed." &&
              p.detail.find("It needs a Python with mutagen (beets' Python).") != std::string::npos &&
              !p.rereadAllFiles && p.reread,
          "E_TAG_WRITER: the hint under the msg; a store re-reads no files");
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Write, failed("E_NO_TARGET"), true);
    CHECK(p.line == "The library volume is not mounted, or the album's folder is outside the library.", "E_NO_TARGET");
    p = tagErrorPlan(TagCall::OfflineRead, TagWriteForm::Write, failed("E_NO_TARGET"), true);
    CHECK(p.line == "The library volume is not mounted, or the album's folder is outside the library." && !p.reread &&
              !p.rootTooltip,
          "E_NO_TARGET on open: the line, nothing else");
    p = tagErrorPlan(TagCall::OfflineRead, TagWriteForm::Write, failed("E_NOT_FOUND"), true);
    CHECK(p.line.find("isn't where intake placed it") != std::string::npos, "an id-addressed library album moved");
    p = tagErrorPlan(TagCall::FolderRead, TagWriteForm::Write, failed("E_NOT_FOUND"), false);
    CHECK(p.line == "Intake has no record of this folder. Albums placed before intake are not covered.",
          "a folder lookup's E_NOT_FOUND");
    p = tagErrorPlan(TagCall::FolderRead, TagWriteForm::Write, failed("E_NOT_FOUND_OFFLINE"), false);
    CHECK(p.button == TagNoticeButton::LookUpByAudio && !p.error &&
              p.line.find("compare the audio of every file") != std::string::npos,
          "E_NOT_FOUND_OFFLINE offers Look up by audio");
    p = tagErrorPlan(TagCall::OfflineRead, TagWriteForm::Write, failed("E_NO_JOURNAL"), true);
    CHECK(p.line == "Intake's journal is not configured: library albums can't be read.", "E_NO_JOURNAL");
    p = tagErrorPlan(TagCall::OfflineRead, TagWriteForm::Write, failed("E_BAD_RULES", "artist-spelling.yaml: bad"),
                     false);
    CHECK(p.line == "The artist spelling list can't be read: artist-spelling.yaml: bad", "E_BAD_RULES on a read");
    p = tagErrorPlan(TagCall::Recover, TagWriteForm::Recover, failed("E_VERIFY"), true);
    CHECK(p.line.find("The write may be complete") == 0 && p.reread && p.rereadAllFiles, "E_VERIFY");
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Write, failed("E_INTERNAL", "EIO"), true);
    CHECK(p.line == renderError(failed("E_INTERNAL", "EIO").errors[0]) && p.line.find("EIO") != std::string::npos &&
              p.detail == p.line && p.reread && p.rereadAllFiles,
          "E_INTERNAL: renderError's text");
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Write, failed("E_SOMETHING_NEW", "new thing"), true);
    CHECK(p.line == "new thing", "an unknown code: as given");

    // E_BAD_STATUS waits for the re-read (writes and dry runs).
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Store, failed("E_BAD_STATUS"), false);
    CHECK(p.decideByReread && p.reread && !p.rootTooltip && !p.rereadAllFiles, "a store's E_BAD_STATUS waits");
    p = tagErrorPlan(TagCall::Preview, TagWriteForm::Store, failed("E_BAD_STATUS"), false);
    CHECK(p.decideByReread && p.reread && !p.rootTooltip, "Preview's too");
    p = tagErrorPlan(TagCall::AllBetter, TagWriteForm::Store, failed("E_BAD_STATUS"), false);
    CHECK(p.decideByReread, "and Pick all better's");
    p = tagErrorPlan(TagCall::OfflineRead, TagWriteForm::Store, failed("E_BAD_STATUS"), false);
    CHECK(!p.decideByReread && p.line == "Intake is placing this album now. Nothing was stored or written." &&
              p.placing && p.button == TagNoticeButton::Reopen,
          "a read's E_BAD_STATUS: being placed, Reopen offered");

    // Dry runs: E_NO_CHANGES is a note.
    p = tagErrorPlan(TagCall::AllBetter, TagWriteForm::Store, failed("E_NO_CHANGES"), false);
    CHECK(p.line == "No better values to pick" && !p.error && !p.reread && !p.rootTooltip &&
              p.detail.find("fixture message") != std::string::npos,
          "Pick all better: no better values, the msg under Details");
    p = tagErrorPlan(TagCall::Preview, TagWriteForm::Store, failed("E_TAG_CONFLICT"), false);
    CHECK(!p.reread && !p.rootTooltip, "a dry run re-reads nothing and sets no tooltip");

    // Timeouts and no envelope.
    p = tagErrorPlan(TagCall::OfflineRead, TagWriteForm::Store, timeout(), true);
    CHECK(p.line == "Reading the files took over 5 min; waiting for the full lookup" && p.startLookup && !p.error,
          "the offline read killed at 5 min: the lookup starts");
    p = tagErrorPlan(TagCall::Preview, TagWriteForm::Store, timeout(), true);
    CHECK(p.line == "Intake did not answer within 5 min." && !p.startLookup, "Preview killed at 5 min");
    p = tagErrorPlan(TagCall::Apply, TagWriteForm::Write, noCli(), true);
    CHECK(p.line.find("The CLI ended without a reply") == 0 && p.reread && p.rereadAllFiles && p.rootTooltip,
          "a library write without an envelope: every file, then tags --offline");
    p = tagErrorPlan(TagCall::Clear, TagWriteForm::Clear, noCli(), false);
    CHECK(p.reread && !p.rereadAllFiles, "a clear without an envelope: tags --offline only");
    EnvelopeResult cancelled;
    cancelled.outcome = CliOutcome::Cancelled;
    CHECK(tagErrorPlan(TagCall::Lookup, TagWriteForm::Store, cancelled, true).line.empty(), "cancelled: dropped");
    CHECK(tagErrorPlan(TagCall::Lookup, TagWriteForm::Store, ok(nil), true).line.empty(), "ok: no plan");
}

static void testBadStatus() {
    g_context = "bad status";
    TagRelease placed;
    placed.filesFrom = TagFilesFrom::Library;
    TagRelease income;
    income.filesFrom = TagFilesFrom::Income;
    const EnvelopeResult original = failed("E_BAD_STATUS", "files_from income no longer matches");
    TagBadStatusPlan p = tagBadStatusPlan(TagCall::Apply, TagFilesFrom::Income, original, ok(nil), &placed);
    CHECK(p.line == "This album was placed after the comparison was opened. Nothing was stored or written." &&
              p.button == TagNoticeButton::Reopen && !p.rootTooltip && !p.applyBlocked && p.reopenFirst &&
              p.detail.find("no longer matches") != std::string::npos,
          "stale: Reopen first, no tooltip");
    p = tagBadStatusPlan(TagCall::Preview, TagFilesFrom::Income, original, ok(nil), &placed);
    CHECK(p.button == TagNoticeButton::Reopen && !p.rootTooltip, "Preview gets the same line and button");
    p = tagBadStatusPlan(TagCall::Apply, TagFilesFrom::Income, original, failed("E_BAD_STATUS"), nullptr);
    CHECK(p.line == "Intake is placing this album now. Nothing was stored or written." &&
              p.button == TagNoticeButton::Reopen && p.rootTooltip && p.applyBlocked && !p.reopenFirst,
          "the re-read refused too: being placed, Apply off, tooltip");
    p = tagBadStatusPlan(TagCall::Apply, TagFilesFrom::Income, original, ok(nil), &income);
    CHECK(p.button == TagNoticeButton::None && p.rootTooltip && p.line.find("no longer matches") != std::string::npos,
          "files_from unchanged: another refusal, its text and a tooltip");
    p = tagBadStatusPlan(TagCall::AllBetter, TagFilesFrom::Income, original, ok(nil), &income);
    CHECK(!p.rootTooltip, "a dry run never sets a tooltip");
}

static void testWriteEnd() {
    g_context = "write end";
    TagWriteEnd e = tagWriteEnd(TagWriteForm::Write, ok(json(kWritten)), "Fixture Artist \xE2\x80\x93 A");
    CHECK(e.activity.succeeded && e.count == 3 && e.activity.skipped == 2, "the count is the applied rows; 2 skipped");
    CHECK(e.reread == TagReread::Applied && e.rereadPaths == std::vector<std::string>({"01 One.wav", "02 Two.wav"}),
          "re-read the applied files, each once");
    CHECK(e.releaseDir == "/volume1/music/A" && e.firstWriteDone && e.refreshStatus && e.rereadTags && !e.noReply,
          "the release dir from the reply; a by-audio window goes by id after it");
    CHECK(e.consoleLine == "tag-apply (write) on Fixture Artist \xE2\x80\x93 A: done, 3 applied, 2 skipped" &&
              !e.consoleError && e.rootTooltip.empty(),
          "the console line");
    e = tagWriteEnd(TagWriteForm::Recover, ok(json(kRecovered)), "A");
    CHECK(e.reread == TagReread::AllFiles && e.activity.succeeded && !e.activity.kind, "Finish re-reads every file");
    NSMutableDictionary *rolled = [json(kRecovered) mutableCopy];
    rolled[@"recovered"] = @"rolled_back";
    e = tagWriteEnd(TagWriteForm::Recover, ok(rolled), "A");
    CHECK(e.activity.kind == ActivityKind::TagRecoverRolledBack, "rolled back");
    rolled[@"recovered"] = [NSNull null];
    e = tagWriteEnd(TagWriteForm::Recover, ok(rolled), "A");
    CHECK(e.activity.kind == ActivityKind::TagRecoverNothing && e.consoleLine.find("nothing owed") != std::string::npos,
          "nothing to finish");
    NSMutableDictionary *writeAfterRecovery = [json(kWritten) mutableCopy];
    writeAfterRecovery[@"recovered"] = @"finished";
    e = tagWriteEnd(TagWriteForm::Write, ok(writeAfterRecovery), "A");
    CHECK(e.reread == TagReread::AllFiles, "a write that ran a recovery first re-reads every file");
    e = tagWriteEnd(TagWriteForm::Store, ok(json(kStored)), "A");
    CHECK(e.reread == TagReread::None && e.count == 1 && !e.firstWriteDone && e.refreshStatus,
          "a store re-reads no files and refreshes the status");

    e = tagWriteEnd(TagWriteForm::Write, failed("E_NO_CHANGES"), "A");
    CHECK(!e.activity.succeeded && e.activity.reason == "nothing to change" && e.rootTooltip.empty() &&
              !e.consoleError && e.reread == TagReread::AllFiles,
          "E_NO_CHANGES: failed in its own words, no tooltip");
    e = tagWriteEnd(TagWriteForm::Write, failed("E_TAG_WRITER", "helper"), "A");
    CHECK(e.activity.reason == "Tag helper failed" && e.rootTooltip == "tag-apply: Tag helper failed: helper" &&
              e.consoleError && e.reread == TagReread::AllFiles && e.rereadTags,
          "E_TAG_WRITER: tooltip, every file re-read");
    e = tagWriteEnd(TagWriteForm::Write, failed("E_LOCKED"), "A");
    CHECK(e.reread == TagReread::None && !e.rereadTags, "E_LOCKED: no re-read");
    e = tagWriteEnd(TagWriteForm::Store, failed("E_BAD_STATUS"), "A");
    CHECK(e.rootTooltip.empty(), "E_BAD_STATUS waits for the re-read");
    CHECK(e.unseenTooltip.find("tag-apply: ") == 0, "its tooltip when no window is there to re-read");
    CHECK(tagWriteEnd(TagWriteForm::Store, failed("E_LOCKED"), "A").unseenTooltip.empty() &&
              tagWriteEnd(TagWriteForm::Store, failed("E_NO_CHANGES"), "A").unseenTooltip.empty(),
          "no other code has one");
    e = tagWriteEnd(TagWriteForm::Write, noCli("cut-off output"), "Fixture \xE2\x80\x93 A");
    CHECK(e.noReply && !e.activity.succeeded && e.activity.reason == "the CLI ended without a reply" &&
              e.reread == TagReread::AllFiles && e.rootTooltip == "tag-apply: the CLI ended without a reply" &&
              e.activity.detail.find("cut-off output") != std::string::npos,
          "no envelope: failed, every file re-read");
    e = tagWriteEnd(TagWriteForm::Store, noCli(), "A");
    CHECK(e.noReply && e.reread == TagReread::None && e.rereadTags, "a store without an envelope re-reads only tags");

    // The root's earlier error: gone after exit 0 of every form, and only then.
    for (TagWriteForm form : {TagWriteForm::Store, TagWriteForm::Write, TagWriteForm::Undo, TagWriteForm::Clear,
                              TagWriteForm::Recover}) {
        e = tagWriteEnd(form, ok(json(form == TagWriteForm::Recover ? kRecovered : kWritten)), "A");
        CHECK(e.clearsRootError && e.rootTooltip.empty(), "exit 0 clears the root's error");
        for (const char *code : {"E_NO_CHANGES", "E_BAD_STATUS", "E_LOCKED", "E_TAG_WRITER"}) {
            CHECK(!tagWriteEnd(form, failed(code), "A").clearsRootError, "a failure doesn't");
        }
        CHECK(!tagWriteEnd(form, noCli(), "A").clearsRootError && !tagWriteEnd(form, ok(@{}), "A").clearsRootError,
              "nor does an end without a reply");
    }

    // Exit 0 with data that is no tag-apply reply: files may be written.
    for (id data in @[ @{}, @[], @"x", @{@"id" : @"itk_000a0009", @"applied" : @[]} ]) {
        e = tagWriteEnd(TagWriteForm::Write, ok(data), "A");
        CHECK(e.noReply && !e.activity.succeeded && e.activity.reason == "the CLI ended without a reply" &&
                  e.reread == TagReread::AllFiles && e.rereadTags && !e.firstWriteDone &&
                  e.rootTooltip == "tag-apply: the CLI ended without a reply",
              "an unreadable reply ends like no envelope");
    }
    CHECK(tagWriteEnvelope(ok(json(kWritten))).outcome == CliOutcome::Ok &&
              tagWriteEnvelope(failed("E_LOCKED")).outcome == CliOutcome::Failed,
          "a readable reply and a failure stay as they are");
    const EnvelopeResult unread = tagWriteEnvelope(ok(@{}));
    CHECK(unread.outcome == CliOutcome::NoCli &&
              tagErrorPlan(TagCall::Apply, TagWriteForm::Write, unread, true).rereadAllFiles,
          "and the window's line is the one of a missing reply");

    CHECK(tagWriteReportLine(TagWriteForm::Write) ==
              "tag-apply: still writing after 10 s (library writes take minutes); not stopped",
          "the 10 s line");
    CHECK(tagWriteDeadlineResult().reason == "no answer within 30 min" && !tagWriteDeadlineResult().succeeded,
          "the 30 min deadline");
    CHECK(tagWriteStuckLine("A", 1234) ==
              "tag-apply on A still running after 30 min (pid 1234); intake actions stay disabled until it ends. "
              "End that process to free them.",
          "the stuck line names the pid");
    CHECK(tagWriteNoReplyLine("A") ==
              "tag-apply on A ended without a reply; open Edit library tags\xE2\x80\xA6 to check it and finish it",
          "the adopted dead run's line");
}

static void testAppliedPlan() {
    g_context = "applied";
    TagErrorPlan p = tagAppliedPlan(TagWriteForm::Write, parseTagApplyReply(jsonOf(json(kWritten))));
    CHECK(p.line == "Wrote 3 tag changes. 2 changes were skipped:" && !p.error, "the write's line");
    CHECK(p.lines.size() == 3 && p.lines[0].find("TITLE on 03 Three.m4a: ") == 0 &&
              p.lines[1].find("DATE on the album: ") == 0 && p.lines[2] == "Replaced in your spelling list: Fixture Artist",
          "skipped rows in words, then the replaced spellings");
    p = tagAppliedPlan(TagWriteForm::Store, parseTagApplyReply(jsonOf(json(kStored))));
    CHECK(p.line.find("Stored 1 tag pick: intake writes them") == 0 &&
              p.lines == std::vector<std::string>({"The target folder changes from /lib/A/a to /lib/A/A"}),
          "a store: written at Execute, the target folder change");
    p = tagAppliedPlan(TagWriteForm::Clear, TagApplyReply());
    CHECK(p.line == "Cleared the stored picks.", "clear");
}

static void testStatusAndFiles() {
    g_context = "status";
    CHECK(!tagApplyBlockedByStatus("placing").empty() && !tagApplyBlockedByStatus("new").empty() &&
              !tagApplyBlockedByStatus("rejected").empty(),
          "Apply off on placing, new, rejected");
    CHECK(tagApplyBlockedByStatus("approved").empty() && tagApplyBlockedByStatus("placed").empty() &&
              tagApplyBlockedByStatus("gc_done").empty(),
          "on");

    g_context = "choices file";
    CHECK(tagChoicesFileName(42) == "tagchoices-42.json" && isTagChoicesFileName("tagchoices-42.json"), "the name");
    CHECK(!isTagChoicesFileName("tagchoices-.json") && !isTagChoicesFileName("tagchoices-4x.json") &&
              !isTagChoicesFileName("execute-1.json") && !isTagChoicesFileName("tagwrite-1.json") &&
              !isTagChoicesFileName("intake-1-2-3.out"),
          "no other pattern matches");
    char tmpl[] = "/tmp/intake-tagflow-XXXXXX";
    const std::string root = mkdtemp(tmpl) ? std::string(tmpl) : std::string();
    CHECK(!root.empty(), "temp dir");
    const std::string dir = root + "/cache";
    std::string error;
    CHECK(writeTagChoicesFile(dir, tagChoicesFileName(1), "{\"changes\":[]}", error), "written, dir created");
    struct stat st;
    CHECK(stat((dir + "/tagchoices-1.json").c_str(), &st) == 0 && (st.st_mode & 0777) == 0600, "mode 0600");
    CHECK(stat(dir.c_str(), &st) == 0 && (st.st_mode & 0777) == 0700, "the dir 0700");
    CHECK(!writeTagChoicesFile(dir, "other.json", "{}", error), "only its own names");
    CHECK(writeTagChoicesFile(dir, tagChoicesFileName(2), "{}", error), "a second one");
    FILE *f = fopen((dir + "/execute-1.json").c_str(), "w");
    if (f) fclose(f);
    mkdir((dir + "/tagchoices-3.json").c_str(), 0700);  // not a regular file
    CHECK_EQ(sweepTagChoicesFiles(dir), 2, "the sweep deletes the two choices files");
    CHECK(stat((dir + "/execute-1.json").c_str(), &st) == 0 && stat((dir + "/tagchoices-3.json").c_str(), &st) == 0,
          "and nothing else");
    rmdir((dir + "/tagchoices-3.json").c_str());
    unlink((dir + "/execute-1.json").c_str());
    rmdir(dir.c_str());
    rmdir(root.c_str());
}

int main() {
    @autoreleasepool {
        testRequests();
        testForms();
        testErrors();
        testBadStatus();
        testWriteEnd();
        testAppliedPlan();
        testStatusAndFiles();
    }
    TEST_MAIN_END();
}
