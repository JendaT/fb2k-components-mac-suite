//
//  IntakeSwapWorkTests.cpp
//  foo_jl_intake
//
//  The work of a swap: which library file each row gets and under which
//  mounts it exists, the reads of the sidecars, and the choice among
//  foobar2000's forms of a path with its budget.
//

#include "intake/IntakeSwapWork.h"

#include <algorithm>
#include <map>
#include <set>

#include "intake/IntakePath.h"
#include "intake/IntakeWatchSet.h"
#include "intake/tests/Suite.h"

using namespace jl;
using namespace jl::intake;

namespace {

struct Files final : SidecarFileAccess {
    std::map<std::string, std::string> texts;
    std::set<std::string> plain, folders, gone;
    std::vector<std::string> asked;

    bool listDirectory(const std::string &, std::vector<std::string> &, jl::Error &) override { return false; }
    bool readFile(const std::string &path, std::string &contents, jl::Error &error) override {
        asked.push_back(path);
        error = {};
        if (gone.contains(path)) error.kind = jl::ErrorKind::Unreachable;
        else if (!texts.contains(path)) error.kind = jl::ErrorKind::NotFound;
        else contents = texts[path];
        return error.kind == jl::ErrorKind::None;
    }
    SwapDisk disk() {
        return {*this, [this](const std::string &path) {
                    asked.push_back(path);
                    if (gone.contains(path)) return FileProbe::Unreachable;
                    if (plain.contains(path)) return FileProbe::Regular;
                    return folders.contains(path) ? FileProbe::Other : FileProbe::Missing;
                }};
    }
};

IntakeRecord placed(const std::string &id, const std::string &root, const std::string &target, path::Style style) {
    IntakeRecord r;
    r.id = id;
    r.rootPath = root;
    normalizePath(root, r.rootKey, style);
    r.status = IntakeStatus::Placed;
    r.hasPlaced = r.placedVerified = true;
    r.placedTargetPath = target;
    return r;
}

std::string sidecar(const std::string &id, const std::string &files) { return "{\"id\":\"" + id + "\",\"files\":[" + files + "]}"; }

// Two albums of a share that is mounted twice.
struct Rig {
    path::Style style;
    std::string sep, in, lib, lib2;
    Files files;
    std::vector<MountEntry> mounts;
    std::vector<IntakeRecord> records;
    SwapWork work;

    explicit Rig(path::Style s) : style(s) {
        const bool windows = s == kWindows;
        sep = windows ? "\\" : "/";
        in = windows ? "D:\\Income\\" : "/in/";
        lib = windows ? "Z:\\" : "/Volumes/music/";
        lib2 = windows ? "Y:\\" : "/Volumes/music-1/";
        const auto mount = [&](std::string point) {
            if (!windows) point.pop_back();
            mounts.push_back({point, windows ? "\\\\nas\\music" : "//me@nas/music", "smbfs"});
        };
        mount(lib);
        mount(lib2);
        mounts.push_back({windows ? "D:\\" : "/", "disk", windows ? "NTFS" : "apfs"});
        records = {placed("itk_00000001", in + "One", lib + "One", s), placed("itk_00000002", in + "Two", lib + "Two", s)};
        files.texts[in + "One" + sep + ".intake.json"] =
            sidecar("itk_00000001", R"({"path":"01.wav"},{"path":"Caf\u00e9.wav"},{"path":"03.wav","quality_shadow":true})");
        files.texts[in + "Two" + sep + ".intake.json"] = sidecar("itk_00000002", R"({"path":"01.wav"})");
        for (const IntakeRecord &r : records) work.records.emplace(r.id, r);
        view({});
    }
    void view(const std::vector<ShareLinkRead> &links) {
        work.view = IntakeView::make(IntakeSnapshot::build(records, MemberTable(), {}, style),
                                     MountAliases::build(mounts, links, style), {}, nullptr, style);
    }
    size_t row(const std::string &album, const std::string &file) {
        SwapWorkRow r;
        r.native = in + album + sep + file;
        r.rootId = album == "One" ? "itk_00000001" : "itk_00000002";
        work.rows.push_back(r);
        return work.rows.size() - 1;
    }
    void plan() { planSwapWork(work, mounts, files.disk(), style); }
    const SwapWorkRow &at(size_t i) const { return work.rows.at(i); }
};

void libraryFiles(path::Style style) {
    Rig rig(style);
    const std::string one = rig.lib + "One" + rig.sep, other = rig.lib2 + "One" + rig.sep;
    const std::string nfd = "Cafe\xCC\x81.wav";
    rig.files.plain = {one + "01.wav", other + "01.wav", other + nfd};
    const size_t first = rig.row("One", "01.wav"), cafe = rig.row("One", "Caf\xC3\xA9.wav"), shadow = rig.row("One", "03.wav"),
                 unknown = rig.row("One", "04.wav"), missing = rig.row("Two", "01.wav"), noRoot = rig.row("Two", "01.wav");
    rig.work.rows[noRoot].rootId = "itk_00000009";
    rig.files.folders = {rig.lib + "Two" + rig.sep + "01.wav"};
    rig.plan();
    const SwapWorkRow &a = rig.at(first);
    CHECK(a.skip == SwapSkip::None && a.libraryPath == one + "01.wav" && a.linkPath.empty(), "the file");
    CHECK(a.candidates.size() == 2 && a.candidates[0].path == one + "01.wav" && a.candidates[1].path == other + "01.wav",
          "under both mounts");
    CHECK(a.candidates.size() == 2 && a.candidates[0].mount == rig.mounts[0].mountPoint && a.candidates[1].mount == rig.mounts[1].mountPoint,
          "each with its mount");
    CHECK(rig.at(cafe).libraryPath == other + nfd && rig.at(cafe).candidates.size() == 1, "the other form, under the other mount");
    CHECK(rig.at(shadow).skip == SwapSkip::Shadow && rig.at(unknown).skip == SwapSkip::NotInSidecar, "what was not placed");
    CHECK(rig.at(missing).skip == SwapSkip::LibraryMissing, "a folder is no file");
    CHECK(rig.at(noRoot).skip == SwapSkip::NotPlaced, "no qualifying root");
}

void aShareThatIsGone(path::Style style) {
    Rig rig(style);
    const std::string one = rig.lib + "One" + rig.sep;
    rig.files.gone = {one + "01.wav"};
    rig.files.plain = {rig.lib + "Two" + rig.sep + "01.wav"};
    rig.row("One", "01.wav");
    rig.row("Two", "01.wav");
    rig.plan();
    CHECK(rig.at(0).skip == SwapSkip::ShareUnreachable && rig.at(1).skip == SwapSkip::ShareUnreachable, "the rest too");
    CHECK_EQ(rig.files.asked.back(), one + "01.wav", "and nothing more is asked");

    // Only one of the mounts: asked once in the whole swap.
    Rig half(style);
    const std::string here = half.lib + "One" + half.sep, there = half.lib2 + "One" + half.sep;
    half.files.plain = {here + "01.wav", here + "Caf\xC3\xA9.wav", there + "Caf\xC3\xA9.wav"};
    half.files.gone = {there + "01.wav"};
    half.row("One", "01.wav");
    half.row("One", "Caf\xC3\xA9.wav");
    half.plan();
    CHECK(half.at(0).candidates.size() == 1 && half.at(1).candidates.size() == 1, "the mount that answers");
    CHECK_EQ(std::count(half.files.asked.begin(), half.files.asked.end(), there + "Caf\xC3\xA9.wav"), 0, "not asked again");

    // The sidecars' share.
    Rig sidecars(style);
    sidecars.files.gone = {sidecars.in + "One" + sidecars.sep + ".intake.itk_00000001.json",
                           sidecars.in + "Two" + sidecars.sep + ".intake.itk_00000002.json"};
    sidecars.row("One", "01.wav");
    sidecars.row("Two", "01.wav");
    sidecars.plan();
    CHECK(sidecars.at(0).skip == SwapSkip::SidecarUnreadable && sidecars.at(1).skip == SwapSkip::SidecarUnreadable, "no files");
    const size_t planned = sidecars.files.asked.size();
    sidecars.files.asked.clear();
    const auto replies = readPlacedFiles(sidecars.records, sidecars.files, style);
    CHECK(replies.size() == 2 && !replies[0].ok && replies[1].error == "the share stopped answering", "said of the second");
    CHECK_EQ(sidecars.files.asked.size(), planned, "which neither tried");
}

} // namespace

TEST(rows) {
    g_context = "rows";
    libraryFiles(kPosix);
    g_context = "rows on Windows";
    libraryFiles(kWindows);
}

TEST(unreachable) {
    g_context = "unreachable";
    aShareThatIsGone(kPosix);
    g_context = "unreachable on Windows";
    aShareThatIsGone(kWindows);
}

TEST(replies) {
    g_context = "replies";
    Rig rig(kPosix);
    rig.files.texts.erase("/in/One/.intake.json");
    const auto replies = readPlacedFiles(rig.records, rig.files, kPosix);
    CHECK(replies.size() == 2 && !replies[0].ok && !replies[0].error.empty() && replies[0].id == "itk_00000001", "one fails");
    CHECK(replies.size() == 2 && replies[1].ok && replies[1].files.files.size() == 1 && replies[1].id == "itk_00000002",
          "the next is read");
}

TEST(links) {
    g_context = "links";
    for (const bool leads : {true, false}) {
        Rig rig(kPosix);
        ShareLinkRead link;
        link.status = ShareLinkStatus::Link;
        link.linkPath = "/Users/u/Music";
        link.resolvedParent = "/Users/u";
        link.rawTarget = leads ? "/Volumes/music" : "/Volumes/music/Else";
        rig.view({link});
        std::string buffer;
        noteLinkForm(rig.work.linkForms, rig.work.view->aliases().links(), "file:///Users/u/Music/Two/01.wav", buffer, kPosix);
        rig.files.plain = {"/Volumes/music/One/01.wav"};
        rig.row("One", "01.wav");
        rig.plan();
        if (leads) CHECK(rig.at(0).skip == SwapSkip::None && rig.at(0).linkPath == "file:///Users/u/Music/One/01.wav", "the link form");
        else CHECK(rig.at(0).skip == SwapSkip::LinkOffShare && rig.at(0).linkPath.empty(), "never the volume form");
    }
}

TEST(qualifying) {
    g_context = "qualifying";
    IntakeRecord r = placed("itk_00000001", "/in/One", "/lib/One", kPosix);
    CHECK(swapQualifies(r), "placed and verified");
    r.placedVerified = false;
    CHECK(!swapQualifies(r), "not verified");
    r.placedVerified = true;
    r.status = IntakeStatus::Approved;
    CHECK(!swapQualifies(r), "not placed");
}

TEST(conversions) {
    using std::chrono::milliseconds;
    g_context = "conversions";
    std::chrono::steady_clock::time_point now;
    milliseconds each{1};
    std::vector<std::string> asked;
    std::string resolves = "/Volumes/music-1";  // where foobar2000 says the volume is
    SwapConversions c;
    c.now = [&] { return now; };
    c.canonical = [&](const std::string &path) {
        asked.push_back(path);
        now += each;
        return "mac-volume://" + std::string(path.starts_with("/Volumes/music-1/") ? "B" : "A") + path.substr(path.find('/', 9));
    };
    c.native = [&](const std::string &canonical) {
        now += each;
        return resolves + canonical.substr(14);
    };
    const auto row = [](const std::string &file) {
        SwapWorkRow r;
        r.libraryPath = "/Volumes/music/" + file;
        r.candidates = {{r.libraryPath, "/Volumes/music"}, {"/Volumes/music-1/" + file, "/Volumes/music-1"}};
        return r;
    };
    SwapSkip skip = SwapSkip::None;
    SwapConverter used({"mac-volume://a/"}, c, kPosix);
    CHECK_EQ(used.canonicalFor(row("x.wav"), skip), "mac-volume://A/x.wav", "the volume the playlist uses");
    CHECK_EQ(asked.size(), 2u, "each mount's form");
    CHECK_EQ(used.canonicalFor(row("y.wav"), skip), "mac-volume://A/y.wav", "the next row");
    CHECK_EQ(asked.size(), 3u, "converts only itself");
    SwapConverter fresh({}, c, kPosix);
    CHECK_EQ(fresh.canonicalFor(row("x.wav"), skip), "mac-volume://B/x.wav", "else the one that leads back to its mount");
    resolves = "/Volumes/else";
    SwapConverter none({"file://"}, c, kPosix);
    CHECK(none.canonicalFor(row("x.wav"), skip).empty() && skip == SwapSkip::NoMatchingMount, "no mount");
    SwapConversions noWayBack = c;
    noWayBack.native = [](const std::string &) { return std::string(); };
    SwapConverter lost({}, noWayBack, kPosix);
    CHECK(lost.canonicalFor(row("x.wav"), skip).empty(), "nor one foobar2000 can't resolve");

    resolves = "/Volumes/music-1";
    each = milliseconds(50);
    SwapConverter slow({}, c, kPosix);
    skip = SwapSkip::None;
    CHECK(!slow.canonicalFor(row("x.wav"), skip).empty() && !slow.spent(), "200 ms are within the budget");
    CHECK(!slow.canonicalFor(row("y.wav"), skip).empty() && slow.spent(), "the one that passes it still counts");
    asked.clear();
    CHECK(slow.canonicalFor(row("x.wav"), skip).empty() && skip == SwapSkip::SlowConversion && asked.empty(), "then no other");
}
