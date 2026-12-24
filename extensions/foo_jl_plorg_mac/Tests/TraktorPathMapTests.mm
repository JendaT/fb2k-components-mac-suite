//
//  TraktorPathMapTests.mm
//  foo_plorg_mac
//
//  Unit tests for TraktorPathMap (Traktor locations <-> foobar2000 paths,
//  folder statistics, suggested rules). Compiled standalone (Foundation only).
//  Made-up names only.
//

#import <Foundation/Foundation.h>
#include "../src/Core/TraktorNml.h"
#include "../src/Core/TraktorPathMap.h"

#include <cstdio>
#include <string>
#include <vector>

using namespace plorg_link;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), std::string(what).c_str()); \
        }                                                                        \
    } while (0)

#define CHECK_STR(got, want, what)                                               \
    do {                                                                         \
        g_checks++;                                                              \
        std::string _g = (got), _w = (want);                                     \
        if (_g != _w) {                                                          \
            g_failures++;                                                        \
            printf("FAIL [%s] %s: got \"%s\", expected \"%s\"\n",                \
                   g_context.c_str(), std::string(what).c_str(), _g.c_str(), _w.c_str()); \
        }                                                                        \
    } while (0)

static const char kShare[] = "/Users/me/Music/NAS/music";
static const char kSsdUUID[] = "11111111-2222-3333-4444-555555555555";

static FolderRule rule(const std::string &volume, const std::string &prefix, const std::string &folder,
                       bool newTracks = false, const std::string &uuid = "") {
    FolderRule r;
    r.volume = volume;
    r.prefix = prefix;
    r.folder = folder;
    r.newTracks = newTracks;
    r.volumeUUID = uuid;
    return r;
}

static NmlLocation location(const std::string &volume, const std::string &dir, const std::string &file) {
    NmlLocation l;
    l.volume = l.volumeId = volume;
    l.dir = dir;
    l.file = file;
    return l;
}

static std::string hub(const TraktorPathMap &map, const NmlLocation &l) {
    std::string out;
    return map.toHub(l, out) ? out : "(unmapped)";
}

// "key | relPath | uuid", or "(unmapped)".
static std::string traktor(const TraktorPathMap &map, const std::string &posix,
                           const std::map<std::string, std::string> &names = {{kSsdUUID, "New Disk"}}) {
    TraktorPathMap::Target t;
    if (!map.toTraktor(posix, names, t)) return "(unmapped)";
    if (t.loc.volumeId != t.loc.volume) return "(volume ID differs)";
    return t.loc.key() + " | " + t.relPath + " | " + t.volumeUUID;
}

static std::unique_ptr<NmlDocument> collection(const std::vector<NmlLocation> &locations) {
    std::string xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\" ?>\n<NML VERSION=\"20\">"
                      "<COLLECTION ENTRIES=\"" + std::to_string(locations.size()) + "\">";
    for (const NmlLocation &l : locations) {
        xml += "<ENTRY><LOCATION DIR=\"" + l.dir + "\" FILE=\"" + l.file + "\" VOLUME=\"" + l.volume +
               "\" VOLUMEID=\"" + l.volumeId + "\"></LOCATION>\n</ENTRY>\n";
    }
    xml += "</COLLECTION>\n<PLAYLISTS><NODE TYPE=\"FOLDER\" NAME=\"$ROOT\"><SUBNODES COUNT=\"0\"></SUBNODES>\n"
           "</NODE>\n</PLAYLISTS>\n</NML>\n";
    std::string err;
    auto doc = NmlDocument::parse(NmlBytes::fromString(xml), err);
    if (!doc) {
        printf("FATAL: test collection does not parse: %s\n", err.c_str());
        exit(1);
    }
    return doc;
}

static std::vector<FolderStat> statsOf(const NmlDocument &doc) {
    return folderStats(doc.entryCount(), [&](size_t i) { return doc.entryLocation(i); });
}

int main(void) {
    @autoreleasepool {

    // --- Folding ---
    {
        g_context = "fold";
        CHECK_STR(foldPath("/A/b/C.FLAC"), "/a/b/c.flac", "ASCII");
        CHECK_STR(foldPath("/T\xC5\x98\xC3\x8D"), "/t\xC5\x99\xC3\xAD", "NFC, upper case");
        CHECK_STR(foldPath("/TR\xCC\x8CI\xCC\x81"), foldPath("/T\xC5\x99\xC3\xAD"), "NFD and NFC meet");
        CHECK(foldPath("/a") != foldPath("/\xC3\xA1"), "accents count");
        CHECK_STR(foldPath("/A\xFF"), "/a\xFF", "bytes that are not UTF-8");
        CHECK_STR(foldPath(""), "", "empty");
    }

    // --- Traktor -> foobar2000 ---
    {
        g_context = "to hub";
        TraktorPathMap map({rule("boot", "", "/"), rule("Disk", "", kShare), rule("disk", "", "/other/"),
                            rule("disk", "/Volumes/Disk 1", kShare), rule("Old", "/a/b", "/x"), rule("Old", "/a", "/y"),
                            rule("C/:", "", "/windows"), rule("Nowhere", "", "relative"), rule("", "", "/all"),
                            rule("Dots", "", "/a/../b")}, {});
        CHECK_STR(hub(map, location("Disk", "/:hq/:Band/:", "1.flac")), "/Users/me/Music/NAS/music/hq/Band/1.flac", "simple");
        CHECK_STR(hub(map, location("Disk", "/:", "1.flac")), "/Users/me/Music/NAS/music/1.flac", "in the root");
        CHECK_STR(hub(map, location("boot", "/:Users/:me/:", "1.mp3")), "/Users/me/1.mp3", "boot volume");
        CHECK_STR(hub(map, location("disk", "/:hq/:", "1.flac")), "/other/hq/1.flac", "names that differ in case are two volumes");
        CHECK_STR(hub(map, location("disk", "/:Volumes/:Disk 1/:hq/:", "1.flac")), "/Users/me/Music/NAS/music/hq/1.flac", "longer prefix wins");
        CHECK_STR(hub(map, location("disk", "/:volumes/:disk 1/:hq/:", "1.flac")), "/Users/me/Music/NAS/music/hq/1.flac", "prefix in other case");
        CHECK_STR(hub(map, location("disk", "/:Volumes/:Disk 10/:hq/:", "1.flac")), "/other/Volumes/Disk 10/hq/1.flac", "prefix ends at a name");
        CHECK_STR(hub(map, location("Old", "/:a/:b/:c/:", "1.flac")), "/x/c/1.flac", "longest of two");
        CHECK_STR(hub(map, location("Old", "/:a/:", "b")), "/y/b", "a file is not a prefix");
        CHECK_STR(hub(map, location("Old", "/:z/:", "1.flac")), "(unmapped)", "outside the prefix");
        CHECK_STR(hub(map, location("C/:", "/:m/:", "1.mp3")), "/windows/m/1.mp3", "Windows volume");
        CHECK_STR(hub(map, location("Unknown", "/:m/:", "1.mp3")), "(unmapped)", "no rule");
        CHECK_STR(hub(map, location("", "/:", "1.mp3")), "(unmapped)", "no volume");
        CHECK_STR(hub(map, location("Nowhere", "/:", "1.mp3")), "(unmapped)", "a rule without a proper folder is ignored");
        CHECK_STR(hub(map, location("Dots", "/:", "1.mp3")), "(unmapped)", "a rule with .. is ignored");
        CHECK_STR(hub(map, location("Disk", "/:A [24//44]/:", "x//y.flac")), "/Users/me/Music/NAS/music/A [24:44]/x:y.flac", "a slash in a name");
        for (const char *dir : {"", "/", "hq/:", "/:hq", "/:hq/", "/:a/b/:", "/:a:b/:", "/:/:", "/:../:", "/:a/:./:", "/:///:/:"}) {
            CHECK_STR(hub(map, location("Disk", dir, "1.flac")), "(unmapped)", std::string("dir ") + dir);
        }
        for (const char *file : {"", "a/b", "a/:b", "..", "a:b", "/"}) {
            CHECK_STR(hub(map, location("Disk", "/:", file)), "(unmapped)", std::string("file ") + file);
        }
        std::string out = "kept";
        CHECK(!map.toHub(location("Unknown", "/:", "x"), out) && out == "kept", "out is left alone");

        TraktorPathMap accents({rule("Dis\xC3\xA9", "/T\xC5\x99i", "/x")}, {});
        CHECK_STR(hub(accents, location("Dis\x65\xCC\x81", "/:Tr\xCC\x8Ci/:", "1.flac")), "/x/1.flac", "NFD and NFC meet");
    }

    // --- Aliases ---
    {
        g_context = "alias";
        TraktorPathMap map({rule("Disk", "", "/Volumes/music/"), rule("Deep", "", "/Volumes/music/deep")},
                           {{"/Volumes/music", kShare}, {"/Volumes/music/deep/", "/deep/"}, {"", "/x"}, {"/", "/x"}, {"/y", ""}});
        CHECK_STR(map.hubPath("/Volumes/music/hq/1.flac"), "/Users/me/Music/NAS/music/hq/1.flac", "below the target");
        CHECK_STR(map.hubPath("/Volumes/music"), kShare, "the target itself");
        CHECK_STR(map.hubPath("/Volumes/music2/1.flac"), "/Volumes/music2/1.flac", "another volume");
        CHECK_STR(map.hubPath("/Volumes/Music/1.flac"), "/Volumes/Music/1.flac", "a volume that differs in case");
        CHECK_STR(map.hubPath("/Volumes/music/deep/1.flac"), "/deep/1.flac", "the longest wins");
        CHECK_STR(map.hubPath("/a/b"), "/a/b", "not below it");
        CHECK_STR(map.hubPath("/y/b"), "/y/b", "an alias to nowhere is ignored");
        CHECK_STR(map.hubPath(""), "", "empty");
        CHECK_STR(hub(map, location("Disk", "/:hq/:", "1.flac")), "/Users/me/Music/NAS/music/hq/1.flac", "applied to rules as well");
    }

    // --- foobar2000 -> Traktor ---
    {
        g_context = "to Traktor";
        TraktorPathMap map({rule("boot", "", "/", true), rule("Old Disk", "", kShare, false),
                            rule("Disk", "", kShare, true, kSsdUUID)},
                           {{"/Volumes/music", kShare}});
        CHECK_STR(traktor(map, "/Users/me/Music/NAS/music/hq/Band/1.flac"),
                  std::string("New Disk/:hq/:Band/:1.flac | hq/Band/1.flac | ") + kSsdUUID, "the volume's present name");
        CHECK_STR(traktor(map, "/Users/me/Music/NAS/music/hq/Band/1.flac", {}),
                  std::string("Disk/:hq/:Band/:1.flac | hq/Band/1.flac | ") + kSsdUUID, "not connected: the rule's name");
        CHECK_STR(traktor(map, "/Volumes/music/hq/1.flac"),
                  std::string("New Disk/:hq/:1.flac | hq/1.flac | ") + kSsdUUID, "alias applied");
        CHECK_STR(traktor(map, "/users/ME/music/nas/MUSIC/Hq/1.flac"),
                  std::string("New Disk/:Hq/:1.flac | Hq/1.flac | ") + kSsdUUID, "folder in other case");
        CHECK_STR(traktor(map, "/Users/me/Music/NAS/music/1.flac"),
                  std::string("New Disk/:1.flac | 1.flac | ") + kSsdUUID, "in the root");
        CHECK_STR(traktor(map, "/Users/me/Downloads/1.mp3"),
                  "boot/:Users/:me/:Downloads/:1.mp3 | Users/me/Downloads/1.mp3 | ", "boot volume");
        CHECK_STR(traktor(map, "/Users/me/Music/NAS/musical/1.mp3"),
                  "boot/:Users/:me/:Music/:NAS/:musical/:1.mp3 | Users/me/Music/NAS/musical/1.mp3 | ", "a folder ends at a name");
        CHECK_STR(traktor(map, "/Users/me/T\x72\xCC\x8Ci/a:b.mp3"),
                  "boot/:Users/:me/:T\xC5\x99i/:a//b.mp3 | Users/me/T\xC5\x99i/a:b.mp3 | ", "NFC, and a slash in a name");
        for (const char *bad : {"", "/", "a/b", "/a/", "/a/../b", "/Volumes/Other/1.mp3", "/volumes/Other/1.mp3"}) {
            CHECK_STR(traktor(map, bad), "(unmapped)", std::string("path ") + bad);
        }

        TraktorPathMap off({rule("boot", "", "/", true), rule("Disk", "", kShare, false)}, {});
        CHECK_STR(traktor(off, "/Users/me/Music/NAS/music/1.flac"), "(unmapped)", "a track from the share is not a track on the boot volume");
        TraktorPathMap prefixed({rule("Disk", "/Backup/Music/", kShare, true)}, {});
        CHECK_STR(traktor(prefixed, "/Users/me/Music/NAS/music/hq/1.flac"), "Disk/:Backup/:Music/:hq/:1.flac | Backup/Music/hq/1.flac | ", "with a prefix");
        CHECK_STR(traktor(prefixed, "/elsewhere/1.flac"), "(unmapped)", "no rule");
        TraktorPathMap two({rule("A", "", kShare, true, "gone"), rule("B", "", kShare, true, kSsdUUID)}, {});
        CHECK_STR(traktor(two, "/Users/me/Music/NAS/music/1.flac"), std::string("New Disk/:1.flac | 1.flac | ") + kSsdUUID, "the connected one of two");
        CHECK_STR(traktor(two, "/Users/me/Music/NAS/music/1.flac", {}), "A/:1.flac | 1.flac | gone", "none connected: the first");
        TraktorPathMap nameless({rule("", "", kShare, true, kSsdUUID)}, {});
        CHECK_STR(traktor(nameless, "/Users/me/Music/NAS/music/1.flac"), std::string("New Disk/:1.flac | 1.flac | ") + kSsdUUID, "known by UUID only");
        CHECK_STR(traktor(nameless, "/Users/me/Music/NAS/music/1.flac", {}), "(unmapped)", "and not connected");

        // There and back.
        TraktorPathMap both({rule("boot", "", "/", true), rule("New Disk", "", kShare, true)}, {});
        for (const char *path : {"/Users/me/Music/NAS/music/hq/A: B/1.flac", "/Users/me/x.mp3", "/Users/me/Music/NAS/music/T\xC5\x99i & \"4\".flac"}) {
            TraktorPathMap::Target t;
            CHECK(both.toTraktor(path, {}, t), std::string("mapped: ") + path);
            CHECK_STR(hub(both, t.loc), path, "there and back");
        }
    }

    // --- Statistics and suggestions ---
    {
        g_context = "suggest";
        std::vector<NmlLocation> all;
        auto add = [&](int n, const char *volume, const char *dir) {
            for (int i = 0; i < n; i++) all.push_back(location(volume, dir, std::to_string(all.size()) + ".flac"));
        };
        add(30, "SSD", "/:hq/:Band/:");
        add(5, "SSD", "/:Sets/:");
        add(2, "SSD", "/:");
        add(25, "ssd", "/:Volumes/:SSD 1/:hq/:x/:");
        add(21, "ssd", "/:Volumes/:SSD 1/:");
        add(15, "ssd", "/:Volumes/:SSD 2/:hq/:");
        add(40, "boot", "/:Users/:me/:");
        add(12, "Old", "/:HQ/:");
        add(8, "Old", "/:sets/:a/:");
        add(19, "Small", "/:hq/:");
        add(50, "", "/:hq/:");
        add(1, "boot", "/:Volumes/:");
        add(1, "bad", "nonsense");
        auto doc = collection(all);
        std::vector<FolderStat> stats = statsOf(*doc);

        auto count = [&](const char *volume, const char *prefix, const char *top) -> size_t {
            for (const FolderStat &s : stats) {
                if (s.volume == volume && s.prefix == prefix && s.topFolder == top) return s.entries;
            }
            return 0;
        };
        CHECK(count("SSD", "", "hq") == 30 && count("SSD", "", "Sets") == 5 && count("SSD", "", "") == 2, "per top folder");
        CHECK(count("ssd", "/Volumes/SSD 1", "hq") == 25 && count("ssd", "/Volumes/SSD 1", "") == 21, "a mount point as folders");
        CHECK(count("ssd", "/Volumes/SSD 2", "hq") == 15, "another mount point");
        CHECK(count("boot", "", "Users") == 40 && count("boot", "", "Volumes") == 1, "boot volume");
        size_t total = 0;
        bool sorted = true;
        for (size_t i = 0; i < stats.size(); i++) {
            total += stats[i].entries;
            if (i > 0 && stats[i].entries > stats[i - 1].entries) sorted = false;
        }
        CHECK(total == all.size() - 1, "every track with a proper location counted once");
        CHECK(sorted, "most tracks first");

        std::vector<FolderRule> rules = suggestRules(stats, kShare, {"hq", "sets"});
        CHECK(rules.size() == 3, "three suggestions");
        if (rules.size() == 3) {
            CHECK(rules[0].volume == "SSD" && rules[0].prefix.empty(), "most tracks first");
            CHECK(rules[1].volume == "ssd" && rules[1].prefix == "/Volumes/SSD 1", "with a prefix");
            CHECK(rules[2].volume == "Old" && rules[2].prefix.empty(), "two folders together, other case");
            for (const FolderRule &r : rules) {
                CHECK(r.folder == kShare && !r.newTracks && r.volumeUUID.empty(), "to the share, nothing else set");
            }
            TraktorPathMap map(rules, {});
            CHECK_STR(hub(map, location("ssd", "/:Volumes/:SSD 1/:hq/:x/:", "1.flac")), "/Users/me/Music/NAS/music/hq/x/1.flac", "a suggestion works as a rule");
        }
        CHECK(suggestRules(stats, kShare, {"hq", "sets"}, 15).size() == 5, "a lower limit");
        CHECK(suggestRules(stats, kShare, {}).empty() && suggestRules({}, kShare, {"hq"}).empty(), "nothing to go by");
        CHECK(statsOf(*collection({})).empty(), "an empty collection");
    }

    printf("TraktorPathMap tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;

    } // @autoreleasepool
}
