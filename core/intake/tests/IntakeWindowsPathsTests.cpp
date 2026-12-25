//
//  IntakeWindowsPathsTests.cpp
//  foo_jl_intake
//
//  Drive and share paths through everything between the CLI's reply and a
//  playlist row: keys and their parents, records, members, snapshot, library
//  index and view, the watch set and the events a watcher reports, drives
//  that are shares, and links. The same
//  steps with paths from "/" are in each module's own suite.
//

#include "intake/IntakeAutoScan.h"
#include "intake/IntakeExecutePlan.h"
#include "intake/IntakeExecuteTracker.h"
#include "intake/IntakeFieldState.h"
#include "intake/IntakeGcPlan.h"
#include "intake/IntakeJson.h"
#include "intake/IntakeLoadPolicy.h"
#include "intake/IntakePath.h"
#include "intake/IntakeSwapPlanner.h"
#include "intake/IntakeTagReview.h"
#include "intake/IntakeView.h"
#include "intake/IntakeWatchSet.h"
#include "intake/tests/Suite.h"

#include <map>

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

namespace {

// C: a disk, Z: the share, Y: a folder of it, the share itself, and a disk in a folder.
const std::vector<MountEntry> kMounts = {{"C:\\", "C:\\", "NTFS", true},
                                         {"Z:\\", "\\\\NAS\\Music", "smbfs", false},
                                         {"Y:\\", "\\\\nas\\music\\100% New", "smbfs", false},
                                         {"\\\\nas\\music\\", "\\\\nas\\music", "smbfs", false},
                                         {"C:\\Disks\\Two", "\\\\?\\Volume{1}\\", "NTFS", true}};

std::string keyOf(std::string_view path) {
    std::string out;
    normalizePath(path, out, kWindows);
    return out;
}

// Links by path; every other path is a folder, or missing below "gone".
struct Links {
    std::map<std::string, std::string> targets;
    std::vector<std::string> asked;
    LinkReader reader() {
        return [this](const std::string &path, std::string &target) {
            asked.push_back(path);
            if (path.find("gone") != path.npos) return LinkCheck::Missing;
            const auto it = targets.find(path);
            if (it == targets.end()) return LinkCheck::NotLink;
            target = it->second;
            return LinkCheck::Link;
        };
    }
};

} // anonymous namespace

TEST(sharesAndDrives) {
    g_context = "sources";
    CHECK_EQ(smbShareKey("\\\\nas\\Music"), "music", "a share");
    CHECK_EQ(smbShareKey("\\\\nas\\Music\\100%25 New\\"), "music/100%25 New", "a folder of it, with nothing decoded");
    CHECK(smbShareKey("\\\\nas").empty() && smbShareKey("\\\\nas\\").empty() && smbShareKey("C:\\").empty(), "no share");

    g_context = "aliases";
    const auto aliases = MountAliases::build(kMounts, kWindows);
    CHECK_EQ(aliases->aliasCount(), 3u, "one for each way to the share");
    const auto rewritten = [&](const char *path) { return aliases->rewritten(keyOf(path)); };
    CHECK_EQ(rewritten("Z:\\Album\\01.flac"), "/smbfs:music/Album/01.flac", "through the drive");
    CHECK_EQ(rewritten("z:/Album/01.flac"), "/smbfs:music/Album/01.flac", "in another spelling");
    CHECK_EQ(rewritten("\\\\nas\\music\\Album\\01.flac"), "/smbfs:music/Album/01.flac", "by its own name");
    CHECK_EQ(rewritten("\\\\NAS\\MUSIC\\Album"), "/smbfs:music/Album", "in capitals");
    CHECK_EQ(rewritten("Y:\\Album"), "/smbfs:music/100% New/Album", "through a drive for a folder of it");
    CHECK(rewritten("Z:\\") == "/smbfs:music" && rewritten("\\\\nas\\music") == "/smbfs:music", "the roots");
    CHECK(rewritten("C:\\Album") == "C:/Album" && rewritten("\\\\nas\\music2\\Album") == "//nas/music2/Album", "nothing else");
    CHECK(aliases->hasMountBelow(keyOf("Z:\\")) == false && MountAliases::build(kMounts, kPosix)->aliasCount() == 0,
          "these are no Mac paths");

    g_context = "holding";
    const auto holding = [](const char *path) {
        const MountEntry *m = mountHolding(path, kMounts, kWindows);
        return m ? m->mountPoint : std::string("-");
    };
    CHECK(holding("C:\\Music\\a") == "C:\\" && holding("c:\\disks\\two\\a") == "C:\\Disks\\Two" && holding("C:\\Disks\\Twofold") == "C:\\",
          "the longest one");
    CHECK(holding("Z:\\a") == "Z:\\" && holding("\\\\nas\\music\\a") == "\\\\nas\\music\\" && holding("D:\\a") == "-", "shares, and no drive");
    CHECK(mayResolvePath("C:\\Disks\\Two\\a", kMounts, kWindows) && !mayResolvePath("Z:\\a", kMounts, kWindows) &&
              !mayResolvePath("D:\\a", kMounts, kWindows),
          "only on a disk of this computer");
    CHECK(isSharePath("\\\\nas\\other\\a", kWindows) && isSharePath("\\\\?\\UNC\\nas\\other\\a", kWindows) &&
              !isSharePath("\\\\?\\C:\\a", kWindows) && !isSharePath("C:\\a", kWindows) && !isSharePath("//a/b", kPosix),
          "what names a server");
}

TEST(links) {
    g_context = "link";
    Links disk;
    disk.targets = {{"C:\\Links\\nas", "Z:\\Music"},      {"C:\\Links\\share", "\\\\nas\\music\\Albums"},
                    {"C:\\Links\\near", "..\\Local\\.\\A"}, {"C:\\Links\\root", "\\Local"},
                    {"C:\\Links\\loop", "C:\\Links\\loop"}, {"C:\\Users\\x", "C:\\Links"},
                    {"C:\\Links\\drive", "D:\\"},          {"C:\\Links\\deep", "C:\\Links\\near\\B"}};
    const auto read = [&](const char *path) { return readShareLink(path, kMounts, disk.reader(), kWindows); };
    const auto target = [&](const char *path) {
        const ShareLinkRead r = read(path);
        return r.status == ShareLinkStatus::Link ? r.rawTarget : std::string(shareLinkStatusText(r.status));
    };
    CHECK_EQ(target("C:\\Links\\nas\\"), "Z:\\Music", "to a drive that is a share");
    CHECK_EQ(target("C:\\Links\\share"), "\\\\nas\\music\\Albums", "to a share");
    CHECK_EQ(target("C:\\Links\\near"), "C:\\Local\\A", "from where it lies");
    CHECK_EQ(target("C:\\Links\\root"), "C:\\Local", "from the drive's root");
    CHECK_EQ(target("C:\\Links\\deep"), "C:\\Local\\A\\B", "through another");
    CHECK_EQ(read("C:\\Users\\x\\nas").resolvedParent, "C:\\Links", "in a folder that is one");
    CHECK_EQ(target("C:\\Links\\drive"), "D:\\", "to a drive that is not there");
    CHECK(read("C:\\Links\\loop").status == ShareLinkStatus::Loop && read("C:\\Links\\gone").status == ShareLinkStatus::Missing &&
              read("C:\\Local").status == ShareLinkStatus::NotLink && read("C:\\").status == ShareLinkStatus::NotLink &&
              read("Links\\nas").status == ShareLinkStatus::Missing,
          "a loop, nothing, a folder, a root, a relative path");
    disk.asked.clear();
    CHECK(read("Z:\\Links\\nas").status == ShareLinkStatus::OnNetwork && read("\\\\nas\\music\\x").status == ShareLinkStatus::OnNetwork &&
              read("D:\\x").status == ShareLinkStatus::OnNetwork && disk.asked.empty(),
          "nothing on a share or an unknown drive is examined");

    g_context = "link table";
    const auto table = MountAliases::build(kMounts, {read("C:\\Links\\nas"), read("C:\\Links\\near"), read("C:\\Links\\gone")}, kWindows);
    CHECK_EQ(table->rewritten("C:/Links/nas/One/01.flac"), "/smbfs:music/Music/One/01.flac", "its rows are the share's");
    CHECK_EQ(table->rewritten("C:/Links/near/01.flac"), "C:/Local/A/01.flac", "or the folder's");
    CHECK(!table->underOffShareLink("C:/Links/nas/a") && table->underOffShareLink("C:/Links/near/a") && table->notes().size() == 2,
          "which of them leave the share");
    ShareLinkRead toRoot = read("C:\\Links\\nas");
    toRoot.rawTarget = "C:\\";
    CHECK_EQ(MountAliases::build(kMounts, {toRoot}, kWindows)->rewritten("C:/Links/nas/a"), "C:/a", "a link to a drive's root");
    toRoot.linkPath = "C:\\";
    CHECK(MountAliases::build(kMounts, {toRoot}, kWindows)->links().empty(), "a root is no link");
    CHECK_EQ(summarizeShareLink(read("C:\\Links\\nas"), kMounts, kWindows).text, "\xE2\x86\x92 Z:\\Music (share music)", "in the preferences");
}

TEST(incomeFolders) {
    g_context = "presence";
    Links disk;
    disk.targets = {{"C:\\Income", "Z:\\Income"}, {"C:\\Drive", "Z:\\"}, {"C:\\Share", "\\\\nas\\music"}};
    const auto check = [&](const char *path) { return classifyIncome(path, kMounts, disk.reader(), kWindows).presence; };
    CHECK(check("C:\\Music\\Income") == IncomePresence::Local && check("C:\\gone") == IncomePresence::Missing, "on a disk");
    CHECK(check("C:\\Income\\a") == IncomePresence::Network && check("Z:\\Income") == IncomePresence::Network, "on a share");
    CHECK(check("C:\\Drive") == IncomePresence::Network && check("C:\\Share") == IncomePresence::Network, "a link to the root of one");
    CHECK(check("\\\\other\\share\\Income") == IncomePresence::Network, "a share that no drive stands for");
    CHECK(check("D:\\Income") == IncomePresence::Missing && check("Income") == IncomePresence::Missing, "nowhere");

    g_context = "archives";
    CHECK(autoScanDeferredKeys({"C:\\In\\b.zip", "c:/In/a.zip", "C:\\In\\.\\b.zip"}, kWindows) ==
              (std::vector<std::string>{"C:/In/a.zip", "C:/In/b.zip"}),
          "each once, however it is spelled");

    g_context = "mutes";
    const auto income = [](const char *name, const char *path, const char *fsPath) {
        return AutoScanIncome{name, path, fsPath, keyOf(fsPath)};
    };
    const std::vector<AutoScanIncome> incomes = {income("local", "C:\\In", "D:\\Real\\In"), income("drive", "E:\\", "E:\\")};
    CHECK(autoScanMutePaths({"c:\\in\\Placed", "E:\\Other", "F:\\Else"}, incomes, kWindows) ==
              (std::vector<std::string>{"D:/Real/In/Placed", "E:/Other"}),
          "in the spelling of the events");
    AutoScanEvent event;
    event.path = "D:\\Real\\In\\Placed\\01.flac";
    event.flags = fsevent::kItemIsFile | fsevent::kItemRenamed;
    event.id = 5;
    AutoScanMute mute;
    mute.id = 1;
    mute.startId = 1;
    mute.paths = {"D:/Real/In/Placed"};
    CHECK(autoScanHits({event}, incomes, {mute}, kWindows).incomes.empty(), "a muted folder");
    mute.paths = {"D:/"};
    CHECK_EQ(autoScanHits({event}, incomes, {mute}, kWindows).incomes.size(), 1u, "a root is never muted");
}

TEST(shownPaths) {
    g_context = "names";
    TagTrack track;
    track.path = "D:\\Music\\Album\\01 One.flac";
    CHECK_EQ(tagTrackLabel(track, kWindows), "01 One.flac", "a track without a title");
    TagRelease release;
    release.releaseDir = "\\\\nas\\music\\Album\\";
    CHECK_EQ(tagReleaseTitle(release, kWindows), "Album", "a release without one");
    PlacedRootFiles files;
    files.rootPath = "D:\\Income\\Album";
    files.files.resize(1);
    files.files[0].path = "CD1/01.wav";
    CHECK(gcLocalPaths(files, kWindows) == std::vector<std::string>{"D:\\Income\\Album\\CD1\\01.wav"}, "what a gc deletes");
}
