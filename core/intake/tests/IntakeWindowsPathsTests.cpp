//
//  IntakeWindowsPathsTests.cpp
//  foo_jl_intake
//
//  Drive and share paths through everything between the CLI's reply and a
//  playlist row: keys and their parents, records, members, snapshot, library
//  index and view, the watch set and the events a watcher reports. The same
//  steps with paths from "/" are in each module's own suite.
//

#include "intake/IntakeAutoScan.h"
#include "intake/IntakeExecutePlan.h"
#include "intake/IntakeExecuteTracker.h"
#include "intake/IntakeFieldState.h"
#include "intake/IntakeJson.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakePath.h"
#include "intake/IntakeSwapPlanner.h"
#include "intake/IntakeTagReview.h"
#include "intake/IntakeView.h"
#include "intake/IntakeWatchSet.h"
#include "intake/tests/Suite.h"

using namespace jl::intake;

namespace {

IntakeRecord record(const std::string &id, const std::string &rootPath) {
    IntakeRecord r;
    r.id = id;
    r.status = IntakeStatus::Resolved;
    r.rootPath = rootPath;
    normalizePath(rootPath, r.rootKey, kWindows);
    return r;
}

struct Disk final : SidecarFileAccess {
    std::unordered_map<std::string, std::vector<std::string>> folders;
    std::unordered_map<std::string, std::string> files;
    std::vector<std::string> asked;
    bool listDirectory(const std::string &directory, std::vector<std::string> &names, jl::Error &error) override {
        asked.push_back(directory);
        const auto it = folders.find(directory);
        if (it == folders.end()) return missing(error);
        names = it->second;
        return true;
    }
    bool readFile(const std::string &path, std::string &contents, jl::Error &error) override {
        asked.push_back(path);
        const auto it = files.find(path);
        if (it == files.end()) return missing(error);
        contents = it->second;
        return true;
    }
    static bool missing(jl::Error &error) {
        error.kind = jl::ErrorKind::NotFound;
        return false;
    }
};

} // anonymous namespace

TEST(keysAndTheirParents) {
    g_context = "parents";
    const auto chain = [](std::string_view key) {
        std::string out;
        for (; !key.empty(); key = parentKey(key)) out += std::string(key) + "|";
        return out;
    };
    CHECK_EQ(chain("/a/b"), "/a/b|/a|/|", "from /");
    CHECK_EQ(chain("/smbfs:music/A"), "/smbfs:music/A|/smbfs:music|/|", "an alias key");
    CHECK_EQ(chain("D:/Music/A"), "D:/Music/A|D:/Music|D:/|", "a drive");
    CHECK_EQ(chain("//nas/music/A/B"), "//nas/music/A/B|//nas/music/A|//nas/music/|", "a share");
    CHECK_EQ(chain("a/b"), "a/b|a|", "a relative path ends by itself");
    CHECK_EQ(chain("/:/x"), "/:/x|/:|/|", "a folder named \":\" is no drive");

    g_context = "under";
    CHECK(isKeyUnder("D:/Music", "D:/", false) && isKeyUnder("D:/", "D:/", false), "a drive's root holds all of it");
    CHECK(isKeyUnder("//nas/music/A", "//nas/music/", false) && !isKeyUnder("//nas/music2/A", "//nas/music/", false),
          "a share's root");
    CHECK(!isKeyUnder("D:/Music2", "D:/Music", true) && isKeyUnder("d:/MUSIC/a", "D:/Music", true) &&
              !isKeyUnder("d:/MUSIC/a", "D:/Music", false),
          "whole names, in any case only when asked");
    CHECK(isKeyUnder("/a", "/", false) && !isKeyUnder("a", "/", false) && !isKeyUnder("/a", "", false), "from /");

    g_context = "in-folder";
    CHECK_EQ(pathInFolder("D:\\", "a/b.flac", kWindows), "D:\\a\\b.flac", "a drive");
    CHECK_EQ(pathInFolder("\\\\nas\\music", "a.flac", kWindows), "\\\\nas\\music\\a.flac", "a share");
    CHECK_EQ(pathInFolder("/", "a", kPosix) + pathInFolder("/x", "a", kPosix) + pathInFolder("", "a", kPosix),
             "/a/x/a/a", "from /");

    g_context = "parent-folder";
    CHECK_EQ(parentDirectory("D:\\Music\\A", kWindows), "D:\\Music", "a folder's");
    CHECK_EQ(parentDirectory("D:\\Music", kWindows), "D:\\", "the drive");
    CHECK_EQ(parentDirectory("\\\\nas\\music\\A", kWindows), "\\\\nas\\music", "the share");
    CHECK(parentDirectory("D:\\", kWindows).empty() && parentDirectory("\\\\nas\\music", kWindows).empty() &&
              parentDirectory("Music\\A", kWindows).empty(),
          "a root and a relative path have none");
}

TEST(rowsMeetTheirRecords) {
    g_context = "status";
    const StatusParseResult parsed = parseStatusRows(
        parseJsonValue("[{\"id\":\"a1\",\"status\":\"resolved\",\"root_path\":\"d:\\\\Income\\\\Album\"}]"), kWindows);
    CHECK_EQ(parsed.records.size(), 1u, "the row is kept");
    CHECK_EQ(parsed.records.at(0).rootKey, "D:/Income/Album", "its key");
    CHECK_EQ(parsed.records.at(0).rootPath, "d:\\Income\\Album", "its path as the CLI wrote it");

    g_context = "snapshot";
    std::vector<IntakeRecord> records = {record("a1", "D:\\Income\\Album"), record("b2", "\\\\nas\\music\\Income"),
                                         record("c3", "\\\\nas\\music\\Income"), record("d4", "E:\\")};
    MemberTable members;
    members["b2"].kind = members["c3"].kind = MemberKind::Members;
    members["b2"].relativePaths = {"one.flac"};
    members["c3"].relativePaths = {"CD1/two.flac"};
    const auto snapshot = IntakeSnapshot::build(records, members, IntakePalette(), kWindows);
    const auto view = IntakeView::make(snapshot, MountAliases::none(), "", nullptr, kWindows);
    ViewScratch scratch;
    const auto idFor = [&](std::string_view path) {
        const IntakeRecord *r = view->recordFor(path, scratch);
        CHECK(r == snapshot->lookup(path), "the snapshot finds the same");
        return r ? r->id : std::string("-");
    };
    CHECK_EQ(idFor("file://D:\\Income\\Album\\CD1\\01 \xC3\xA9.flac"), "a1", "any file in the folder");
    CHECK_EQ(idFor("d:/income/Album/01.flac"), "-", "names match case by case");
    CHECK_EQ(idFor("D:\\Income\\Album 2\\01.flac"), "-", "a name that only starts alike");
    CHECK_EQ(idFor("\\\\nas\\music\\Income\\one.flac"), "b2", "a listed file on a share");
    CHECK_EQ(idFor("file://\\\\nas\\music\\Income\\CD1\\two.flac"), "c3", "one in a subfolder");
    CHECK_EQ(idFor("\\\\nas\\music\\Income\\three.flac"), "-", "a file nobody lists");
    CHECK_EQ(idFor("E:\\loose.flac"), "d4", "a drive's root as the album");
    CHECK(snapshot->mayMatchUnder("D:/") && snapshot->mayMatchUnder("//nas/music/") && !snapshot->mayMatchUnder("F:/"),
          "what may lie under a root");
    std::string key;
    CHECK(view->matchKey("d:\\x\\..\\y", scratch, key) && key == "D:/y", "the key of a row");
    CHECK(!view->matchKey("http://x/y", scratch, key), "a stream has none");

    g_context = "library";
    records[0].status = IntakeStatus::Placed;
    records[0].hasPlaced = records[0].placedVerified = true;
    records[0].placedTargetPath = "\\\\nas\\music\\Library\\Album";
    Disk disk;
    disk.files["D:\\Income\\Album\\.intake.json"] =
        "{\"id\":\"a1\",\"files\":[{\"path\":\"CD1/01.flac\"},{\"path\":\"02.flac\"}]}";
    PlacedRootFiles placed;
    std::string error;
    CHECK(readPlacedRootFiles(records[0], disk, placed, error, nullptr, kWindows), "the sidecar is read");
    CHECK(disk.asked == (std::vector<std::string>{"D:\\Income\\Album\\.intake.a1.json", "D:\\Income\\Album\\.intake.json"}),
          "from the root's folder");
    Disk drive;
    drive.files["D:\\Income\\Album\\.intake.json"] = "{\"id\":\"a1\",\"files\":[{\"path\":\"C:x.flac\"}]}";
    PlacedRootFiles refused;
    CHECK(!readPlacedRootFiles(records[0], drive, refused, error, nullptr, kWindows) &&
              error == "unusable sidecar D:\\Income\\Album\\.intake.json",
          "a name with a drive in it is refused");
    std::vector<SidecarFile> names;
    CHECK(parseSidecarFiles(drive.files.begin()->second, names, nullptr, nullptr, kPosix) && names.size() == 1,
          "elsewhere it is a name");
    const auto library = LibraryIndex::build({placed}, *MountAliases::none(), kWindows);
    const auto withLibrary = IntakeView::make(IntakeSnapshot::build(records, members, IntakePalette(), kWindows),
                                              MountAliases::none(), "", library, kWindows);
    const IntakeRecord *found = withLibrary->libraryRecordFor("\\\\nas\\music\\Library\\Album\\CD1\\01.flac", scratch);
    CHECK(found && found->id == "a1", "its copy in the library");
}

TEST(fieldValuesAreRefreshed) {
    g_context = "refresh";
    const auto viewOf = [](IntakeStatus status) {
        std::vector<IntakeRecord> records = {record("a1", "d:\\Income\\Album"), record("b2", "\\\\nas\\music\\Album"),
                                             record("c3", "D:\\Income\\Other")};
        records[0].status = records[1].status = status;
        return IntakeView::make(IntakeSnapshot::build(records, {}, IntakePalette(), kWindows), MountAliases::none(), "",
                                nullptr, kWindows);
    };
    const auto before = viewOf(IntakeStatus::New), after = viewOf(IntakeStatus::Approved);
    const auto volumes = VolumeTable::empty();
    FieldScratch scratch;
    const std::string row = "file://D:\\Income\\Album\\CD1\\01 \xC3\xA9.flac";
    std::string_view was, is;
    const FieldState old(before, volumes), now(after, volumes);
    CHECK(old.value(0, row, scratch, was) && now.value(0, row, scratch, is) && was != is, "its value changes");

    FieldDirtySet changes;
    addViewChanges(before.get(), after.get(), changes);
    CHECK_EQ(changes.keyCount(), 2u, "the two albums that changed");
    CHECK(changes.matches(row, *volumes, scratch), "a row on a drive");
    CHECK(changes.matches("\\\\nas\\music\\Album\\1.flac", *volumes, scratch), "one on a share");
    CHECK(!changes.matches("D:\\Income\\Other\\1.flac", *volumes, scratch), "not one of the third album");
    CHECK(!changes.matches("http://x/y", *volumes, scratch), "nor a stream");
    FieldDirtySet all, gone;
    all.addAllKeys(*after);
    CHECK_EQ(all.keyCount(), 3u, "all of them");
    addViewChanges(after.get(), IntakeView::make(nullptr, nullptr, "", nullptr, kWindows).get(), gone);
    CHECK(gone.keyCount() == 3 && gone.matches(row, *volumes, scratch), "when nothing is left");
}

// The CLI may spell one folder in two ways, in an error and in `status`.
TEST(twoSpellingsOfAFolder) {
    g_context = "errors";
    EnvelopeResult failed;
    failed.outcome = CliOutcome::Failed;
    CliError folder;
    folder.code = "E_BAD_STATUS";
    folder.msg = "not approved";
    folder.hasPath = true;
    folder.path = "D:/Income/Album/";
    CliError target = folder;
    target.msg = "exists";
    target.path = "\\\\nas/music\\Library/B";
    failed.errors = {folder, target};
    const std::vector<MutationRoot> roots = {{"a1", "d:\\Income\\Album", IntakeStatus::Approved, ""},
                                             {"b2", "D:\\Income\\B", IntakeStatus::Approved, "\\\\nas\\music\\Library\\B"}};
    const auto errorsOf = [](const MutationOutcome &outcome) {
        std::string out;
        for (const auto &[id, text] : outcome.rootErrors) out += id + (text.find("exists") != std::string::npos ? " target|" : " folder|");
        return out;
    };
    CHECK_EQ(errorsOf(summarizeMutation(CliCommand::Execute, roots, failed, {}, kWindows)), "a1 folder|b2 target|", "each its own");
    CHECK_EQ(errorsOf(summarizeRun(CliCommand::Execute, roots, failed, kWindows).outcome), "a1 folder|b2 target|", "after a run");

    g_context = "recheck";
    ExecutePlan plan;
    ActionRoot root;
    root.id = "b2";
    plan.placeable = {root};
    plan.rows.resize(1);
    plan.rows[0].id = "b2";
    plan.rows[0].targetPath = "\\\\nas\\music\\Library\\B";
    IntakeRecord current = record("b2", "D:\\Income\\B");
    current.status = IntakeStatus::Approved;
    current.hasProposal = true;
    current.proposal.targetPathState = TargetPathState::Set;
    const auto lookup = [&](const std::string &) { return &current; };
    current.proposal.targetPath = "\\\\nas/music/Library/B";
    CHECK_EQ(recheckPlaceable(plan, lookup, kWindows).keep.size(), 1u, "the same target");
    current.proposal.targetPath = "\\\\nas/music/Library/C";
    CHECK_EQ(recheckPlaceable(plan, lookup, kWindows).dropped.size(), 1u, "another one");

    g_context = "tags";
    const TagsParseResult tags = parseTagsReply(
        parseJsonValue("[{\"id\":\"\",\"release_dir\":\"D:\\\\Library\\\\A\"},{\"id\":\"\",\"release_dir\":\"D:\\\\Library\\\\B\"}]"),
        {"", "d:/Library/B/"}, kWindows);
    CHECK(tags.error.find("no entry") == std::string::npos && tags.error.find("entries for") == std::string::npos,
          "a release is found by its folder");
}

TEST(membersAndPolicy) {
    g_context = "members";
    const std::vector<IntakeRecord> records = {record("b2", "E:\\"), record("c3", "E:\\")};
    Disk disk;
    disk.folders["E:\\"] = {".intake.b2.json", ".intake.c3.json"};
    disk.files["E:\\.intake.b2.json"] = "{\"files\":[{\"path\":\"CD1/one.flac\"}]}";
    disk.files["E:\\.intake.c3.json"] = "{\"files\":[{\"path\":\"C:one.flac\"}]}";
    const MemberTable members = loadMembers(records, disk, nullptr, nullptr, nullptr, {}, {}, kWindows);
    CHECK(members.at("b2").kind == MemberKind::Members && members.at("b2").relativePaths.at(0) == "CD1/one.flac",
          "a member list");
    CHECK(members.at("c3").kind == MemberKind::None, "a name with a drive in it is refused");

    g_context = "aliases";
    std::vector<IntakeRecord> rows = {record("a1", "d:\\Income"), record("b2", "d:\\Income\\Album")};
    rows[0].rootKey = rows[1].rootKey = "";
    applyMountAliases(rows, *MountAliases::none(), kWindows);
    CHECK_EQ(rows[1].rootKey, "D:/Income/Album", "the key is made again");
    IncomeFolder income;
    income.name = "dump";
    income.path = "D:\\Income\\";
    const auto dropped = dropIncomeFolderRoots(rows, {income}, *MountAliases::none(), kWindows);
    CHECK(dropped.size() == 1 && dropped[0].id == "a1" && rows.size() == 1, "an income folder is no album");

    g_context = "unreadable";
    CliError broken;
    broken.code = "E_PARSE";
    broken.hasPath = true;
    broken.path = "D:\\Income\\Album\\.intake.json";
    CliError named = broken;
    named.path = "D:\\.intake.C3.json";
    std::vector<IntakeRecord> loaded;
    const UnreadableSidecars kept = carryOverUnreadable(
        loaded, {broken, named}, {record("b2", "D:/Income/Album"), record("c3", "D:\\")}, kWindows);
    CHECK(kept.directories == (std::vector<std::string>{"D:\\Income\\Album", "D:\\"}), "their folders");
    CHECK(kept.carriedIds == (std::vector<std::string>{"b2", "c3"}) && loaded.size() == 2, "their last records");
}

TEST(watching) {
    g_context = "candidates";
    const std::vector<std::string> candidates =
        watchCandidates({"D:\\Income\\", "Music"}, {"D:\\Income\\Shop", "\\\\nas\\music"},
                        {"D:\\Income\\Album", "E:\\Album", "\\\\nas\\music\\Album", "F:\\"}, kWindows);
    CHECK(candidates == (std::vector<std::string>{"D:\\Income", "D:\\Income\\Shop", "\\\\nas\\music", "E:\\"}),
          "each once, no relative path, no parent for a root");

    g_context = "set";
    int reads = 0;
    const WatchSet set = WatchSet::build(candidates, {{"/", "/dev/disk1", "apfs", true}},
                                         [&](const std::string &, std::string &) { ++reads; return LinkCheck::NotLink; },
                                         kWindows);
    CHECK(set.streamPaths() == (std::vector<std::string>{"D:\\Income", "E:\\", "\\\\nas\\music"}), "the outermost folders");
    CHECK_EQ(reads, 0, "no links are looked for");
    std::vector<std::string> keys;
    CHECK(set.mapEventDirectory("d:\\income\\Album", *MountAliases::none(), keys) &&
              set.mapEventDirectory("E:\\Album", *MountAliases::none(), keys) &&
              set.mapEventDirectory("\\\\NAS\\music\\Album", *MountAliases::none(), keys),
          "folders in the set");
    CHECK(keys == (std::vector<std::string>{"D:/Income/Album", "E:/Album", "//nas/music/Album"}),
          "in the set's spelling");
    CHECK(!set.mapEventDirectory("D:\\Other", *MountAliases::none(), keys), "one outside");

    g_context = "incomes";
    IncomeFolder shop;
    shop.name = "shop";
    shop.path = "d:\\Income\\Shop\\";
    const std::vector<AutoScanIncome> incomes = autoScanIncomes({shop}, set, kWindows);
    CHECK(incomes.size() == 1 && incomes[0].fsKey == "D:/Income/Shop", "an income's key");

    g_context = "events";
    WatchBatchBuilder builder(kWindows);
    CHECK(builder.addPath("D:\\Income\\Album\\.intake.a1.json") && builder.addPath("D:\\.intake.json"), "sidecars");
    CHECK(!builder.addPath("D:\\Income\\Album\\01.flac") && !builder.addDirectory("Album") && !builder.addDirectory(""),
          "nothing else");
    CHECK(builder.addDirectory("D:\\Income\\Album\\") && builder.addDirectory("E:\\"), "folders");
    CHECK(builder.take().directories == (std::vector<std::string>{"D:\\Income\\Album", "D:\\", "E:\\"}), "each once");
    CHECK(builder.addDirectory("D:/") && builder.addDirectory("E:/Album/"), "with \"/\"");
    CHECK(builder.take().directories == (std::vector<std::string>{"D:\\", "E:\\Album"}), "a drive stays a drive");
    std::string directory;
    CHECK(!sidecarEventDirectory("D:\\Income\\.intake.json", directory, kPosix), "\"\\\" is part of a name elsewhere");
}
