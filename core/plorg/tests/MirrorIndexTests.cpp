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

static const std::string kHome = "/Users/test";
static const std::string kShare = "/Users/test/Music/NAS/music";

static uint64_t relKey(const std::string &rel) {
    return keyForRelativePath(rel.data(), rel.size());
}

static bool trackKey(const std::string &path, const std::vector<MirrorPrefix> &prefixes, uint64_t &key) {
    return keyForTrackPath(path.data(), path.size(), prefixes, key);
}

static MirrorPrefix prefixFor(const std::string &folder) {
    MirrorPrefix p;
    bool ok = makePrefix(folder, p);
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
        CHECK_STR(normalizeFolderSetting("~/Music/NAS/music", kHome), kShare, "tilde expanded");
        CHECK_STR(normalizeFolderSetting("~", kHome), kHome, "bare tilde is home");
        CHECK_STR(normalizeFolderSetting("~other/x", kHome), "", "~user refused");
        CHECK_STR(normalizeFolderSetting("/Volumes/music/", kHome), "/Volumes/music", "trailing slash stripped");
        CHECK_STR(normalizeFolderSetting("/a//b/./c/../d", kHome), "/a/b/d", "lexical . and ..");
        CHECK_STR(normalizeFolderSetting("  /x/y \n", kHome), "/x/y", "surrounding whitespace trimmed");
        CHECK_STR(normalizeFolderSetting("relative/path", kHome), "", "relative refused");
        CHECK_STR(normalizeFolderSetting("/", kHome), "", "root refused");
        CHECK_STR(normalizeFolderSetting("", kHome), "", "empty is not set");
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
        CHECK(!makePrefix("relative", bad), "relative folder refused");
        CHECK(!makePrefix("/", bad), "root folder refused");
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
        CHECK_STR(resolveLinkTarget(kShare, "/Volumes/music"), "/Volumes/music", "absolute target");
        CHECK_STR(resolveLinkTarget(kShare, "/Volumes/music/"), "/Volumes/music", "trailing slash");
        CHECK_STR(resolveLinkTarget(kShare, "../../../../Volumes/music"), "/Volumes/music", "relative target");
        CHECK_STR(resolveLinkTarget(kShare, ""), "", "empty target");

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
        CHECK(normalizeSubfolder("", out) && out.empty(), "empty is disk root");
        CHECK(normalizeSubfolder("music.hq", out) && out == "music.hq", "plain name");
        CHECK(normalizeSubfolder("music.hq/", out) && out == "music.hq", "trailing slash stripped");
        CHECK(normalizeSubfolder("./a//b/", out) && out == "a/b", "dot and empty components dropped");
        CHECK(!normalizeSubfolder("/music", out), "leading slash refused");
        CHECK(!normalizeSubfolder("..", out), ".. refused");
        CHECK(!normalizeSubfolder("../x", out), "leading .. refused");
        CHECK(!normalizeSubfolder("a/../b", out), "inner .. refused");
    }

    // --- Mount containment, exclusions ---
    {
        g_context = "helpers";
        CHECK(pathIsAtOrBelow("/Volumes/music/x", "/Volumes/music"), "below");
        CHECK(pathIsAtOrBelow("/Volumes/music", "/Volumes/music/"), "at");
        CHECK(!pathIsAtOrBelow("/Volumes/music-1/x", "/Volumes/music"), "sibling with common prefix");
        CHECK(pathIsAtOrBelow("/a", "/"), "root contains everything");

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
