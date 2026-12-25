//
//  MirrorIndexTests.cpp
//  foo_plorg
//
//  Unit tests for MirrorIndex (%plorg_mirror_status%: path keys, prefixes,
//  settings validation, value table).
//

#include "plorg/MirrorIndex.h"

#include <algorithm>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

using namespace jl::plorg;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

#define CHECK_STR(got, want, what)                                               \
    do {                                                                         \
        g_checks++;                                                              \
        std::string _g = (got), _w = (want);                                     \
        if (_g != _w) {                                                          \
            g_failures++;                                                        \
            printf("FAIL [%s] %s: got \"%s\", expected \"%s\"\n",                \
                   g_context.c_str(), what, _g.c_str(), _w.c_str());             \
        }                                                                        \
    } while (0)

using jl::path::Style;
static const Style kPosix = Style::Posix, kWindows = Style::Windows;
static const std::string kHome = "/Users/test";
static const std::string kShare = "/Users/test/Music/NAS/music";

static uint64_t relKey(const std::string &rel) {
    return keyForRelativePath(rel.data(), rel.size());
}

static bool trackKey(const std::string &path, const std::vector<MirrorPrefix> &prefixes, uint64_t &key) {
    return keyForTrackPath(path.data(), path.size(), prefixes, key);
}

static MirrorPrefix prefixFor(const std::string &folder, Style style = kPosix) {
    MirrorPrefix p;
    bool ok = makePrefix(folder, p, style);
    CHECK(ok, ("makePrefix accepts " + folder).c_str());
    return p;
}

static MirrorValue valueFor(const MirrorSnapshot *snap, const std::string &path) {
    return mirrorValueForPath(snap, path.data(), path.size());
}

static std::shared_ptr<const std::vector<uint64_t>> indexOf(std::vector<std::string> rels) {
    std::vector<uint64_t> keys;
    for (const std::string &r : rels) keys.push_back(relKey(r));
    std::sort(keys.begin(), keys.end());
    keys.erase(std::unique(keys.begin(), keys.end()), keys.end());
    return std::make_shared<const std::vector<uint64_t>>(std::move(keys));
}

int main(void) {
    // --- Folder settings ---
    {
        g_context = "folder setting";
        CHECK_STR(normalizeFolderSetting("~/Music/NAS/music", kHome, kPosix), kShare, "tilde expanded");
        CHECK_STR(normalizeFolderSetting("~", kHome, kPosix), kHome, "bare tilde is home");
        CHECK_STR(normalizeFolderSetting("~other/x", kHome, kPosix), "", "~user refused");
        CHECK_STR(normalizeFolderSetting("/Volumes/music/", kHome, kPosix), "/Volumes/music", "trailing slash stripped");
        CHECK_STR(normalizeFolderSetting("/a//b/./c/../d", kHome, kPosix), "/a/b/d", "lexical . and ..");
        CHECK_STR(normalizeFolderSetting("  /x/y \n", kHome, kPosix), "/x/y", "surrounding whitespace trimmed");
        CHECK_STR(normalizeFolderSetting("relative/path", kHome, kPosix), "", "relative refused");
        CHECK_STR(normalizeFolderSetting("/", kHome, kPosix), "", "root refused");
        CHECK_STR(normalizeFolderSetting("", kHome, kPosix), "", "empty is not set");
    }

    // --- Prefix form ---
    {
        g_context = "prefix";
        MirrorPrefix a = prefixFor(kShare);
        MirrorPrefix b = prefixFor(kShare + "/");
        CHECK_STR(a.raw, "file://" + kShare + "/", "file:// + path + /");
        CHECK_STR(b.raw, a.raw, "with and without trailing slash agree");
        CHECK(a.ascii, "ASCII prefix flagged");
        MirrorPrefix bad;
        CHECK(!makePrefix("relative", bad, kPosix), "relative folder refused");
        CHECK(!makePrefix("/", bad, kPosix), "root folder refused");
    }

    // --- Keys: basic, NFD/NFC, case ---
    {
        g_context = "keys";
        std::vector<MirrorPrefix> prefixes = {prefixFor(kShare)};
        uint64_t k = 0;
        CHECK(trackKey("file://" + kShare + "/music.hq/Artist/01 Song.flac", prefixes, k), "share path maps");
        CHECK(k == relKey("music.hq/Artist/01 Song.flac"), "key is the relative path's key");

        CHECK(relKey("music/Björk/Jóga.flac") == relKey("music/Björk/Jóga.flac"),
              "NFC and NFD names share a key");
        CHECK(trackKey("file://" + kShare + "/music/Björk/Jóga.flac", prefixes, k) &&
              k == relKey("music/Björk/Jóga.flac"), "NFD track path matches NFC relative key");

        CHECK(relKey("Music.HQ/ABBA/Song.FLAC") == relKey("music.hq/abba/song.flac"), "ASCII case folded");
        CHECK(relKey("Ä/ABC.flac") == relKey("ä/abc.flac"), "non-ASCII case folded");
        CHECK(relKey("Ä/abc.flac") == relKey("ä/ABC.flac"), "NFD upper vs NFC lower");
        CHECK(relKey("a.flac") != relKey("b.flac"), "different names differ");
        CHECK(relKey("a/b.flac") != relKey("ab.flac"), "slash is significant");
    }

    // --- Keys: space, %, #, never percent-decoded ---
    {
        g_context = "special characters";
        std::vector<MirrorPrefix> prefixes = {prefixFor(kShare)};
        uint64_t k = 0;
        CHECK(trackKey("file://" + kShare + "/AC%20DC #1/Björk & Co.flac", prefixes, k), "maps");
        CHECK(k == relKey("AC%20DC #1/Björk & Co.flac"), "space, %, # kept; NFD folded");
        CHECK(k != relKey("AC DC #1/Björk & Co.flac"), "%20 is not decoded");
    }

    // --- Link target alias ---
    {
        g_context = "link alias";
        CHECK_STR(resolveLinkTarget(kShare, "/Volumes/music", kPosix), "/Volumes/music", "absolute target");
        CHECK_STR(resolveLinkTarget(kShare, "/Volumes/music/", kPosix), "/Volumes/music", "trailing slash");
        CHECK_STR(resolveLinkTarget(kShare, "../../../../Volumes/music", kPosix), "/Volumes/music", "relative target");
        CHECK_STR(resolveLinkTarget(kShare, "", kPosix), "", "empty target");

        std::vector<MirrorPrefix> prefixes = {prefixFor(kShare), prefixFor("/Volumes/music")};
        uint64_t viaLink = 0, viaVolume = 0;
        CHECK(trackKey("file://" + kShare + "/music.hq/a.flac", prefixes, viaLink), "link form maps");
        CHECK(trackKey("file:///Volumes/music/music.hq/a.flac", prefixes, viaVolume), "volume form maps");
        CHECK(viaLink == viaVolume && viaLink == relKey("music.hq/a.flac"), "both forms give one key");
    }

    // --- Component boundary and rejected paths ---
    {
        g_context = "boundary";
        std::vector<MirrorPrefix> prefixes = {prefixFor("/x/music.hq")};
        uint64_t k = 0;
        CHECK(trackKey("file:///x/music.hq/a.flac", prefixes, k), "inside maps");
        CHECK(!trackKey("file:///x/music.hq2/a.flac", prefixes, k), "music.hq2 is not under music.hq");
        CHECK(!trackKey("file:///x/music.hq", prefixes, k), "the folder itself is not a track");
        CHECK(!trackKey("file:///x/music.hq/", prefixes, k), "empty remainder");

        std::vector<MirrorPrefix> share = {prefixFor(kShare)};
        CHECK(!trackKey("unpack://zip|33|file://" + kShare + "/a.zip|b.flac", share, k), "unpack:// rejected");
        CHECK(!trackKey("mac-volume://ABCD-1234/music.hq/a.flac", share, k), "mac-volume:// rejected");
        CHECK(!trackKey("http://example.invalid/music/a.flac", share, k), "http:// rejected");
        CHECK(!trackKey("file://", share, k), "bare scheme rejected");
        CHECK(!trackKey("", share, k), "empty rejected");
        CHECK(!trackKey("file:///Users/test/Music/other/a.flac", share, k), "other folder rejected");
        CHECK(!trackKey("file:///users/test/music/nas/music/a.flac", share, k),
              "prefix compare is byte-exact for ASCII prefixes");
        CHECK(!trackKey("file://" + kShare + "/a.flac", {}, k), "no prefixes, no match");
    }

    // --- Non-ASCII prefix (composition-insensitive) ---
    {
        g_context = "non-ASCII prefix";
        MirrorPrefix p = prefixFor("/Users/José/Music/NAS/music");
        CHECK(!p.ascii, "non-ASCII flagged");
        CHECK(p.byteHeadLen == strlen("file:///Users/"), "byte head ends at the last '/' before the accent");
        std::vector<MirrorPrefix> prefixes = {p};
        uint64_t k = 0;
        CHECK(trackKey("file:///Users/José/Music/NAS/music/a/B.flac", prefixes, k) && k == relKey("a/b.flac"),
              "NFD home matches NFC prefix");
        CHECK(trackKey("file:///Users/José/Music/NAS/music/a/B.flac", prefixes, k) && k == relKey("a/b.flac"),
              "NFC home matches");
        CHECK(!trackKey("file:///Users/Josf/Music/NAS/music/a.flac", prefixes, k), "other home rejected");
        CHECK(!trackKey("file:///Users/José/Music/NAS/music2/a.flac", prefixes, k), "boundary kept");
    }

    // --- Subfolder setting ---
    {
        g_context = "subfolder";
        std::string out = "unchanged";
        CHECK(normalizeSubfolder("", out, kPosix) && out.empty(), "empty is disk root");
        CHECK(normalizeSubfolder("music.hq", out, kPosix) && out == "music.hq", "plain name");
        CHECK(normalizeSubfolder("music.hq/", out, kPosix) && out == "music.hq", "trailing slash stripped");
        CHECK(normalizeSubfolder("./a//b/", out, kPosix) && out == "a/b", "dot and empty components dropped");
        CHECK(!normalizeSubfolder("/music", out, kPosix), "leading slash refused");
        CHECK(!normalizeSubfolder("..", out, kPosix), ".. refused");
        CHECK(!normalizeSubfolder("../x", out, kPosix), "leading .. refused");
        CHECK(!normalizeSubfolder("a/../b", out, kPosix), "inner .. refused");
    }

    // --- Windows rules ---
    {
        g_context = "Windows folder setting";
        const std::string home = "C:\\Users\\u";
        const auto folder = [&](const char *setting) { return normalizeFolderSetting(setting, home, kWindows); };
        CHECK_STR(folder("Z:\\Music"), "Z:\\Music", "drive");
        CHECK_STR(folder(" Z:/Music/./x/../hq/ \n"), "Z:\\Music\\hq", "slashes and dots");
        CHECK_STR(folder("Z:\\"), "Z:\\", "a mapped drive is a share");
        CHECK_STR(folder("\\\\nas\\music"), "\\\\nas\\music\\", "share");
        CHECK_STR(folder("\\\\nas\\music\\..\\..\\hq"), "\\\\nas\\music\\hq", "nothing leaves the share");
        CHECK_STR(folder("~/Music"), home + "\\Music", "tilde and slash");
        CHECK_STR(folder("~\\Music"), home + "\\Music", "tilde and backslash");
        CHECK_STR(folder("~"), home, "bare tilde");
        for (const char *refused : {"", "~other\\x", "Music", "..\\Music", "\\Music", "/Music", "Z:", "Z:Music",
                                    "\\\\nas", "\\\\nas\\", "\\\\?\\Z:\\Music", "\\\\.\\Z:\\Music"}) {
            CHECK_STR(folder(refused), "", refused);
        }
        CHECK_STR(normalizeFolderSetting("~\\x", "", kWindows), "", "no home");
        CHECK_STR(normalizeFolderSetting("Z:\\Music", kHome, kPosix), "", "no folder on the Mac");
    }
    {
        g_context = "Windows prefix";
        uint64_t k = 0;
        CHECK_STR(prefixFor("Z:\\Music", kWindows).raw, "file://Z:\\Music\\", "drive");
        CHECK_STR(prefixFor("Z:\\", kWindows).raw, "file://Z:\\", "one separator after a drive");
        CHECK_STR(prefixFor("\\\\nas\\music", kWindows).raw, "file://\\\\nas\\music\\", "share");
        MirrorPrefix bad;
        CHECK(!makePrefix("Music", bad, kWindows) && !makePrefix("\\Music", bad, kWindows), "not absolute");

        const std::vector<MirrorPrefix> prefixes = {prefixFor("Z:\\Björk", kWindows), prefixFor("\\\\nas\\music", kWindows)};
        const uint64_t want = relKey("hq\\a.flac");
        CHECK(trackKey("file://Z:\\Björk\\hq\\a.flac", prefixes, k) && k == want, "below the drive's folder");
        CHECK(trackKey("file://z:\\BJO\u0308RK\\HQ\\A.flac", prefixes, k) && k == want, "case and form of accents don't count");
        CHECK(trackKey("file://\\\\NAS\\Music\\hq\\a.flac", prefixes, k) && k == want, "below the share");
        CHECK(want == relKey("HQ\\A.FLAC") && want != relKey("hqa.flac"), "key of a relative path");
        CHECK(!trackKey("file://Z:\\Björk2\\a.flac", prefixes, k), "sibling with common prefix");
        CHECK(!trackKey("file://Z:\\Björk", prefixes, k) && !trackKey("file://Z:\\Björk\\", prefixes, k), "the folder itself");
        CHECK(!trackKey("file://Y:\\Björk\\a.flac", prefixes, k) && !trackKey("http://nas/music/a.flac", prefixes, k), "elsewhere");
    }
    {
        g_context = "Windows link target";
        const auto target = [](const char *text) { return resolveLinkTarget("C:\\Users\\u\\Share", text, kWindows); };
        CHECK_STR(target("Z:\\Music\\"), "Z:\\Music", "drive");
        CHECK_STR(target("\\\\nas\\music"), "\\\\nas\\music\\", "share");
        CHECK_STR(target("..\\v/Music"), "C:\\Users\\v\\Music", "relative");
        CHECK_STR(target("\\Music") + target("Z:Music") + target(""), "", "unusable");
    }
    {
        g_context = "Windows subfolder";
        std::string out = "unchanged";
        CHECK(normalizeSubfolder("", out, kWindows) && out.empty(), "empty is disk root");
        CHECK(normalizeSubfolder(".\\music//hq\\", out, kWindows) && out == "music\\hq", "both separators");
        CHECK(normalizeSubfolder("...And Justice\\.hidden", out, kWindows) && out == "...And Justice\\.hidden", "dots in names");
        for (const char *refused : {"..\\other", "a\\..\\b", "a/../b", "..", "\\x", "/x", "\\\\nas\\music", "C:\\x", "C:x",
                                    ".\\C:\\x", "a\\.. \\b", "a\\...", "a:b"}) {
            CHECK(!normalizeSubfolder(refused, out, kWindows), refused);
        }
        CHECK(out == "...And Justice\\.hidden", "a refused one changes nothing");
    }
    {
        g_context = "Windows containment";
        CHECK(pathIsAtOrBelow("e:\\Music", "E:\\", kWindows) && pathIsAtOrBelow("E:\\", "E:\\", kWindows), "drive");
        CHECK(pathIsAtOrBelow("C:\\mnt\\SSD\\x", "C:\\Mnt\\ssd\\", kWindows), "case doesn't count");
        CHECK(!pathIsAtOrBelow("C:\\mnt\\ssd2", "C:\\mnt\\ssd", kWindows), "sibling with common prefix");
        CHECK(!pathIsAtOrBelow("E:\\..\\x", "E:\\y", kWindows) && !pathIsAtOrBelow("F:\\x", "E:\\", kWindows), "elsewhere");
    }

    // --- Mount containment, exclusions ---
    {
        g_context = "helpers";
        CHECK(pathIsAtOrBelow("/Volumes/music/x", "/Volumes/music", kPosix), "below");
        CHECK(pathIsAtOrBelow("/Volumes/music", "/Volumes/music/", kPosix), "at");
        CHECK(!pathIsAtOrBelow("/Volumes/music-1/x", "/Volumes/music", kPosix), "sibling with common prefix");
        CHECK(pathIsAtOrBelow("/a", "/", kPosix), "root contains everything");

        CHECK(isExcludedDirName("@eaDir") && isExcludedDirName("#recycle") &&
              isExcludedDirName(".Spotlight-V100") && isExcludedDirName(".fseventsd") &&
              isExcludedDirName(".Trashes"), "listed dirs excluded");
        CHECK(!isExcludedDirName("music.hq"), "music dir kept");
        CHECK(isExcludedFileName(".DS_Store") && isExcludedFileName("._Song.flac"), "listed files excluded");
        CHECK(!isExcludedFileName("Song.flac") && !isExcludedFileName(".hidden.flac"), "other files kept");
    }

    // --- Value table ---
    {
        g_context = "values";
        const std::string onPath = "file://" + kShare + "/music.hq/a.flac";
        const std::string offPath = "file://" + kShare + "/music.hq/b.flac";
        const std::string outside = "file:///Volumes/other/a.flac";
        const std::string archive = "unpack://zip|30|file://" + kShare + "/x.zip|a.flac";

        CHECK(valueFor(nullptr, onPath) == MirrorValue::None, "service not started");

        MirrorSnapshot snap;
        snap.prefixes = {prefixFor(kShare)};
        snap.state = MirrorState::Off;
        CHECK(valueFor(&snap, onPath) == MirrorValue::None, "feature off");

        snap.state = MirrorState::NotConnected;
        CHECK(valueFor(&snap, onPath) == MirrorValue::NotConnected, "not connected");
        CHECK(valueFor(&snap, outside) == MirrorValue::None, "outside the share: none");
        CHECK(valueFor(&snap, archive) == MirrorValue::None, "archive member: none");

        snap.state = MirrorState::Indexing;
        CHECK(valueFor(&snap, onPath) == MirrorValue::Indexing, "indexing");

        snap.state = MirrorState::ScanFailed;
        CHECK(valueFor(&snap, onPath) == MirrorValue::None, "first scan failed: none, not indexing");
        CHECK(valueFor(&snap, outside) == MirrorValue::None, "first scan failed, outside: none");

        snap.state = MirrorState::Ready;
        CHECK(valueFor(&snap, onPath) == MirrorValue::Indexing, "ready without index reads indexing");
        snap.index = indexOf({"music.hq/a.flac", "music/x.flac"});
        CHECK(valueFor(&snap, onPath) == MirrorValue::OnSSD, "on SSD");
        CHECK(valueFor(&snap, offPath) == MirrorValue::NotOnSSD, "not on SSD");
        CHECK(valueFor(&snap, "file://" + kShare + "/MUSIC.HQ/A.flac") == MirrorValue::OnSSD, "case variant on SSD");
        CHECK(valueFor(&snap, outside) == MirrorValue::None, "ready, outside: none");

        snap.prefixes.clear();
        CHECK(valueFor(&snap, onPath) == MirrorValue::None, "no prefixes: none");

        CHECK_STR(mirrorValueText(MirrorValue::OnSSD), "on SSD", "text on");
        CHECK_STR(mirrorValueText(MirrorValue::NotOnSSD), "not on SSD", "text not on");
        CHECK_STR(mirrorValueText(MirrorValue::NotConnected), "SSD not connected", "text not connected");
        CHECK_STR(mirrorValueText(MirrorValue::Indexing), "SSD indexing", "text indexing");
        CHECK(mirrorValueText(MirrorValue::None) == nullptr, "none has no text");
    }

    // --- Snapshot equivalence (refresh pass skip) ---
    {
        g_context = "equivalence";
        MirrorSnapshot offA, offB, ncA, ncB, readyA, readyA2, readyB, indexing, ncEmpty, failed;
        offA.prefixes = {prefixFor(kShare)};
        offB.prefixes = {prefixFor("/Volumes/music")};
        ncA.state = MirrorState::NotConnected;
        ncA.prefixes = {prefixFor(kShare)};
        ncB.state = MirrorState::NotConnected;
        ncB.prefixes = {prefixFor("/Volumes/music")};
        ncEmpty.state = MirrorState::NotConnected;
        readyA.state = readyA2.state = readyB.state = MirrorState::Ready;
        readyA.prefixes = readyA2.prefixes = readyB.prefixes = {prefixFor(kShare)};
        readyA.index = indexOf({"a.flac", "b.flac"});
        readyA2.index = indexOf({"b.flac", "a.flac"});
        readyB.index = indexOf({"a.flac"});
        indexing.state = MirrorState::Indexing;
        indexing.prefixes = {prefixFor(kShare)};
        failed.state = MirrorState::ScanFailed;
        failed.prefixes = {prefixFor(kShare)};

        CHECK(mirrorSnapshotsEquivalent(nullptr, &offA), "null and off");
        CHECK(mirrorSnapshotsEquivalent(&offA, &offB), "off ignores prefixes");
        CHECK(mirrorSnapshotsEquivalent(nullptr, &ncEmpty), "no prefixes is inert");
        CHECK(!mirrorSnapshotsEquivalent(nullptr, &ncA), "null vs not connected");
        CHECK(!mirrorSnapshotsEquivalent(&ncA, &ncB), "prefix change");
        CHECK(mirrorSnapshotsEquivalent(&ncA, &ncA), "same");
        CHECK(!mirrorSnapshotsEquivalent(&indexing, &readyA), "state change");
        CHECK(mirrorSnapshotsEquivalent(&readyA, &readyA2), "equal index contents");
        CHECK(!mirrorSnapshotsEquivalent(&readyA, &readyB), "index change");
        CHECK(mirrorSnapshotsEquivalent(&failed, &offA), "scan failed is inert like off");
        CHECK(!mirrorSnapshotsEquivalent(&failed, &indexing), "indexing to scan failed empties rows");
    }

    printf("MirrorIndex tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;
}
