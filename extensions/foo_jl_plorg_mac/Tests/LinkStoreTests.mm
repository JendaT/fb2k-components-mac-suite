//
//  LinkStoreTests.mm
//  foo_plorg_mac
//
//  LinkStore (plorg_links.json) on the real disk, in a temporary folder under
//  $TMPDIR.
//

#import <Foundation/Foundation.h>
#include "../src/Core/MacDisk.h"
#include "plorg/LinkStore.h"

#include <sys/stat.h>
#include <unistd.h>

#include <cstdio>
#include <cstdlib>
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

static const std::string kProfile = "/Users/test/Library/foobar2000-v2";

// "Café" in both Unicode forms, which must come back as they were.
static const std::string kComposed = "Caf\xC3\xA9";
static const std::string kDecomposed = "Cafe\xCC\x81";

static std::string g_folder;

// A path in a new, empty folder.
static std::string newPath() {
    static int count = 0;
    std::string folder = g_folder + "/" + std::to_string(++count);
    if (mkdir(folder.c_str(), 0755) != 0) printf("FAIL cannot create %s\n", folder.c_str());
    return folder + "/plorg_links.json";
}

static std::string folderOf(const std::string &path) {
    return path.substr(0, path.rfind('/'));
}

static bool exists(const std::string &path) {
    struct stat st;
    return lstat(path.c_str(), &st) == 0;
}

static std::string contents(const std::string &path) {
    std::string out;
    FILE *f = fopen(path.c_str(), "rb");
    if (!f) return "(no file)";
    char buffer[4096];
    size_t n;
    while ((n = fread(buffer, 1, sizeof(buffer), f)) > 0) out.append(buffer, n);
    fclose(f);
    return out;
}

static void put(const std::string &path, const std::string &text) {
    FILE *f = fopen(path.c_str(), "wb");
    bool ok = f && fwrite(text.data(), 1, text.size(), f) == text.size();
    if (f) fclose(f);
    CHECK(ok, "test file written");
}

static bool sameItems(const std::vector<LinkBaseItem> &a, const std::vector<LinkBaseItem> &b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (a[i].id != b[i].id || a[i].native != b[i].native) return false;
    }
    return true;
}

static bool sameLink(const LinkRecord &a, const LinkRecord &b) {
    return a.linkId == b.linkId && a.kind == b.kind && a.hubGuid == b.hubGuid && a.hubName == b.hubName &&
           a.remoteId == b.remoteId && a.remotePath == b.remotePath && a.state == b.state &&
           a.createFolderPath == b.createFolderPath && a.firstSync == b.firstSync &&
           sameItems(a.baseHub, b.baseHub) && sameItems(a.baseRemote, b.baseRemote) &&
           a.remoteName == b.remoteName && a.refused == b.refused &&
           a.approvedRemovals == b.approvedRemovals && a.skipped == b.skipped &&
           a.preWriteValid == b.preWriteValid && a.preWriteDoubtful == b.preWriteDoubtful &&
           a.lostWrite == b.lostWrite &&
           a.preWriteRemote == b.preWriteRemote && sameItems(a.preWriteBaseHub, b.preWriteBaseHub) &&
           sameItems(a.preWriteBaseRemote, b.preWriteBaseRemote) && a.preWriteTime == b.preWriteTime &&
           a.remoteStamp == b.remoteStamp && a.lastSync == b.lastSync;
}

// Every field different from its default.
static LinkStoreData fullData() {
    LinkRecord link;
    link.linkId = "link-1";
    link.kind = "traktor";
    link.hubGuid = "{00112233-4455-6677-8899-AABBCCDDEEFF}";
    link.hubName = "Late / \"Night\" \\ " + kComposed;
    link.remoteId = "0123456789abcdef0123456789abcdef";
    link.remotePath = "Sets/" + kDecomposed;
    link.state = "createPending";
    link.createFolderPath = {"Sets", "New " + kDecomposed};
    link.firstSync = "merge";
    link.baseHub = {{"/music/" + kComposed + ".flac", "file:///music/" + kDecomposed + ".flac"},
                    {"hub:http://radio.example/", "http://radio.example/"}};
    link.baseRemote = {{"/music/" + kComposed + ".flac", "Disk/:music/:" + kComposed + ".flac"}};
    link.remoteName = kDecomposed;
    link.refused = {"12345", "67890"};
    link.approvedRemovals = {"c", "c", "hub:d"};
    link.skipped = "0123456789abcdef";
    link.preWriteValid = true;
    link.preWriteDoubtful = true;
    link.lostWrite = true;
    link.preWriteRemote = {"a", "a", "b"};
    link.preWriteBaseHub = {{"a", "A"}, {"a", "A"}};
    link.preWriteBaseRemote = {{"b", "B"}};
    link.preWriteTime = 1767225600123;  // more than 32 bits
    link.remoteStamp = "16777233:42:1024:1767225600000000000:0";
    link.lastSync = -1;

    LinkRecord plain;
    plain.linkId = "link-2";
    plain.kind = "tidal";
    plain.hubGuid = "{FFEEDDCC-BBAA-9988-7766-554433221100}";
    plain.state = "ok";

    LinkStoreData data;
    data.sessionRunning = true;
    data.links = {link, plain};
    LinkMatch match;
    match.id = "998877";
    match.how = "search";
    match.confirmed = true;
    data.matches["file:///music/" + kDecomposed + ".flac"] = match;
    match.id = "112233";
    match.how = "isrc";
    match.confirmed = false;
    data.matches["file:///music/" + kComposed + ".flac"] = match;
    return data;
}

static void testRoundTrip(void) {
    g_context = "round trip";
    const std::string path = newPath();
    const LinkStoreData data = fullData();
    std::string err = "left over";
    CHECK(saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "saved");
    CHECK_STR(err, "", "no error");
    CHECK(!exists(path + ".tmp"), "no temporary file left");

    LinkStoreData loaded;
    CHECK(loadLinks(macFiles(), path, kProfile, loaded, err) == LinkLoad::Ok, "loaded");
    CHECK_STR(err, "", "no error");
    CHECK(loaded.sessionRunning, "session mark");
    CHECK(loaded.links.size() == 2, "both links");
    if (loaded.links.size() == 2) {
        CHECK(sameLink(loaded.links[0], data.links[0]), "link with everything");
        CHECK(sameLink(loaded.links[1], data.links[1]), "link with little");
        CHECK_STR(loaded.links[0].hubName, data.links[0].hubName, "name");
        CHECK_STR(loaded.links[0].remotePath, data.links[0].remotePath, "path, not normalized");
    }
    CHECK(loaded.matches.size() == 2, "names that differ only in their Unicode form are two");
    for (const auto &match : data.matches) {
        CHECK(loaded.matches.count(match.first) == 1, "match found");
        const LinkMatch &got = loaded.matches[match.first];
        CHECK(got.id == match.second.id && got.how == match.second.how &&
                  got.confirmed == match.second.confirmed, "match");
    }

    // Saved over an earlier file, with less in it.
    LinkStoreData less;
    less.links = {data.links[1]};
    CHECK(saveLinks(macFiles(), macDisk(), path, kProfile, less, err), "saved again");
    CHECK(loadLinks(macFiles(), path, kProfile, loaded, err) == LinkLoad::Ok, "loaded again");
    CHECK(!loaded.sessionRunning && loaded.links.size() == 1 && loaded.matches.empty(), "nothing of before is left");
    CHECK(loaded.links.size() == 1 && sameLink(loaded.links[0], data.links[1]), "the right link");
}

static void testMissing(void) {
    g_context = "missing file";
    const std::string path = newPath();
    LinkStoreData data = fullData();
    std::string err;
    CHECK(loadLinks(macFiles(), path, kProfile, data, err) == LinkLoad::Empty, "empty");
    CHECK(data.links.empty() && data.matches.empty() && !data.sessionRunning, "no links");
    CHECK_STR(err, "", "not an error");
    CHECK(!exists(path), "nothing created");
}

static void testDamaged(void) {
    g_context = "damaged file";
    const std::string head = "{\"profile\":\"" + kProfile + "\",";
    const std::string link = "\"linkId\":\"1\",\"kind\":\"traktor\",\"hubGuid\":\"g\"";
    const std::string bases = ",\"baseHub\":[],\"baseRemote\":[]";
    struct {
        const char *what;
        std::string text;
    } cases[] = {
        {"empty", ""},
        {"not JSON", "hello"},
        {"cut off", head + "\"links\":[{"},
        {"not an object", "[]"},
        {"no profile", "{\"links\":[]}"},
        {"no links", head + "\"matches\":{}}"},
        {"links of the wrong type", head + "\"links\":{}}"},
        {"link of the wrong type", head + "\"links\":[7]}"},
        {"link without id", head + "\"links\":[{\"kind\":\"traktor\",\"hubGuid\":\"g\"" + bases + "}]}"},
        {"link without base", head + "\"links\":[{" + link + ",\"baseHub\":[]}]}"},
        {"base item cut short", head + "\"links\":[{" + link + ",\"baseHub\":[[\"a\"]],\"baseRemote\":[]}]}"},
        {"base item null", head + "\"links\":[{" + link + ",\"baseHub\":[[\"a\",null]],\"baseRemote\":[]}]}"},
        {"base null", head + "\"links\":[{" + link + ",\"baseHub\":null,\"baseRemote\":[]}]}"},
        {"text for a number", head + "\"links\":[{" + link + bases + ",\"lastSync\":\"x\"}]}"},
        {"matches of the wrong type", head + "\"links\":[],\"matches\":[]}"},
        {"match of the wrong type", head + "\"links\":[],\"matches\":{\"a\":1}}"},
    };
    for (const auto &c : cases) {
        g_context = std::string("damaged file: ") + c.what;
        const std::string path = newPath();
        put(path, c.text);
        LinkStoreData data = fullData();
        std::string err;

        CHECK(!saveLinks(macFiles(), macDisk(), path, kProfile, fullData(), err), "not replaced before it was loaded");
        CHECK_STR(contents(path), c.text, "still there");

        CHECK(loadLinks(macFiles(), path, kProfile, data, err) == LinkLoad::Damaged, "damaged");
        CHECK(data.links.empty() && data.matches.empty() && !data.sessionRunning, "no links");
        CHECK(err.find("plorg_links.json.bad") != std::string::npos, "the message says where it is");
        CHECK(!exists(path), "moved aside");
        CHECK_STR(contents(path + ".bad"), c.text, "kept as it was");

        // The next start begins anew, and a second damaged file is kept too.
        CHECK(loadLinks(macFiles(), path, kProfile, data, err) == LinkLoad::Empty, "then empty");
        CHECK(saveLinks(macFiles(), macDisk(), path, kProfile, fullData(), err), "and can be saved");
        put(path, "broken again");
        CHECK(loadLinks(macFiles(), path, kProfile, data, err) == LinkLoad::Damaged, "damaged again");
        CHECK_STR(contents(path + ".bad"), c.text, "the first one is still there");
        CHECK_STR(contents(path + ".bad2"), "broken again", "beside the second one");
    }

    // The same text with nothing wrong in it loads.
    g_context = "damaged file: none of them";
    const std::string path = newPath();
    put(path, head + "\"links\":[{" + link + bases + ",\"lastSync\":5}],\"matches\":{}}");
    LinkStoreData data;
    std::string err;
    CHECK(loadLinks(macFiles(), path, kProfile, data, err) == LinkLoad::Ok, "loads");
    CHECK(data.links.size() == 1 && data.links[0].lastSync == 5, "link");
}

static void testOtherProfile(void) {
    g_context = "other profile";
    const std::string path = newPath();
    std::string err;
    CHECK(saveLinks(macFiles(), macDisk(), path, "/Users/test/Other Profile", fullData(), err), "saved by another profile");
    const std::string before = contents(path);

    LinkStoreData data = fullData();
    CHECK(loadLinks(macFiles(), path, kProfile, data, err) == LinkLoad::OtherProfile, "recognized");
    CHECK(data.links.empty() && data.matches.empty(), "no links");
    CHECK(err.find("/Users/test/Other Profile") != std::string::npos, "the message names it");
    CHECK(!saveLinks(macFiles(), macDisk(), path, kProfile, fullData(), err), "not replaced");
    CHECK(!err.empty(), "with a message");
    CHECK_STR(contents(path), before, "file not touched");
    CHECK(!exists(path + ".bad") && !exists(path + ".tmp"), "nothing beside it");
}

static void testNewerVersion(void) {
    g_context = "newer version";
    const std::string path = newPath();
    put(path, "{\"version\":2,\"profile\":\"" + kProfile + "\",\"mood\":[1,{\"x\":null}],\"links\":["
              "{\"linkId\":\"1\",\"kind\":\"traktor\",\"hubGuid\":\"g\",\"baseHub\":[[\"a\",\"A\"]],"
              "\"baseRemote\":[],\"colour\":\"red\",\"state\":\"resting\"},"
              "{\"linkId\":\"2\",\"kind\":\"abacus\",\"hubGuid\":\"h\",\"baseHub\":[],\"baseRemote\":[],"
              "\"colour\":\"blue\"}]}");
    LinkStoreData data;
    std::string err;
    CHECK(loadLinks(macFiles(), path, kProfile, data, err) == LinkLoad::Ok, "loads");
    CHECK(data.links.size() == 2, "both links");
    if (data.links.size() != 2) return;
    CHECK_STR(data.links[0].state, "resting", "unknown state kept");
    CHECK_STR(data.links[1].kind, "abacus", "unknown kind kept");
    CHECK(data.links[0].baseHub.size() == 1 && data.links[0].baseHub[0].native == "A", "known fields read");

    // Unknown fields survive a save, at the link they belong to.
    data.links[1].hubName = "Renamed";
    data.links.erase(data.links.begin());
    CHECK(saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "saved");
    const std::string text = contents(path);
    CHECK(text.find("\"mood\"") != std::string::npos, "unknown field of the file");
    CHECK(text.find("\"blue\"") != std::string::npos, "unknown field of the link");
    CHECK(text.find("\"red\"") == std::string::npos, "not the one of the link that was removed");
    CHECK(text.find("\"version\":2") != std::string::npos, "the version it had");
    CHECK(loadLinks(macFiles(), path, kProfile, data, err) == LinkLoad::Ok, "loads again");
    CHECK(data.links.size() == 1 && data.links[0].hubName == "Renamed", "with the change");
}

static void testFailedWrite(void) {
    const LinkStoreData data = fullData();
    LinkStoreData loaded;
    std::string err;
    {
        g_context = "failed write: temporary file in the way";
        const std::string path = newPath();
        CHECK(saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "saved");
        const std::string before = contents(path);
        mkdir((path + ".tmp").c_str(), 0755);
        CHECK(!saveLinks(macFiles(), macDisk(), path, kProfile, LinkStoreData(), err), "fails");
        CHECK(!err.empty(), "with a message");
        CHECK_STR(contents(path), before, "the file is as it was");
    }
    {
        g_context = "failed write: folder missing";
        const std::string path = newPath() + "/nowhere/plorg_links.json";
        CHECK(!saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "fails");
        CHECK(!err.empty(), "with a message");
        CHECK(!exists(path), "nothing created");
    }
    if (geteuid() != 0) {
        g_context = "failed write: folder not writable";
        const std::string path = newPath();
        CHECK(saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "saved");
        const std::string before = contents(path);
        chmod(folderOf(path).c_str(), 0555);
        CHECK(!saveLinks(macFiles(), macDisk(), path, kProfile, LinkStoreData(), err), "fails");
        chmod(folderOf(path).c_str(), 0755);
        CHECK(!err.empty(), "with a message");
        CHECK_STR(contents(path), before, "the file is as it was");
        CHECK(!exists(path + ".tmp"), "no temporary file left");

        g_context = "unreadable file";
        chmod(path.c_str(), 0);
        CHECK(loadLinks(macFiles(), path, kProfile, loaded, err) == LinkLoad::Damaged, "not usable");
        CHECK(!err.empty() && loaded.links.empty(), "with a message, no links");
        CHECK(!saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "not replaced");
        chmod(path.c_str(), 0644);
        CHECK_STR(contents(path), before, "left where it is");
    }
    {
        g_context = "failed write: a folder of that name";
        const std::string path = newPath();
        mkdir(path.c_str(), 0755);
        CHECK(!saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "fails");
        CHECK(exists(path) && !exists(path + ".tmp"), "nothing changed");
    }
    {
        g_context = "failed write: not valid UTF-8";
        const std::string path = newPath();
        CHECK(saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "saved");
        const std::string before = contents(path);
        LinkStoreData bad = data;
        bad.links[0].baseHub.push_back({"x", "file:///bad\xFFname"});
        CHECK(!saveLinks(macFiles(), macDisk(), path, kProfile, bad, err), "fails");
        CHECK(err.find("UTF-8") != std::string::npos, "the message says why");
        CHECK_STR(contents(path), before, "the file is as it was");
    }
}

static void testLarge(void) {
    g_context = "large file";
    const std::string path = newPath();
    LinkStoreData data;
    for (int l = 0; l < 10; l++) {
        LinkRecord link;
        link.linkId = std::to_string(l);
        link.kind = "traktor";
        link.hubGuid = "g";
        for (int i = 0; i < 10000; i++) {
            const std::string n = std::to_string(i);
            link.baseHub.push_back({"/music/artist/album/" + n + ".flac", "file:///Music/Artist/Album/" + n + ".flac"});
        }
        link.baseRemote = link.baseHub;
        data.links.push_back(link);
    }
    std::string err;
    LinkStoreData loaded;
    NSDate *start = [NSDate date];
    CHECK(saveLinks(macFiles(), macDisk(), path, kProfile, data, err), "saved");
    double saving = -start.timeIntervalSinceNow;
    CHECK(loadLinks(macFiles(), path, kProfile, loaded, err) == LinkLoad::Ok, "loaded");
    double both = -start.timeIntervalSinceNow;
    CHECK(loaded.links.size() == 10 && sameLink(loaded.links[9], data.links[9]), "all there");
    printf("LinkStore: 10 links of 10,000 tracks (%zu KB) saved in %.0f ms, loaded in %.0f ms\n",
           contents(path).size() / 1024, saving * 1000, (both - saving) * 1000);
}

int main(void) {
    @autoreleasepool {
        const char *tmp = getenv("TMPDIR");
        std::string folder = (tmp && tmp[0]) ? tmp : "/tmp";
        while (folder.size() > 1 && folder.back() == '/') folder.pop_back();
        folder += "/plorg_linkstore_tests.XXXXXX";
        std::vector<char> name(folder.begin(), folder.end());
        name.push_back('\0');
        if (!mkdtemp(name.data())) {
            printf("FAIL cannot create a temporary folder\n");
            return 1;
        }
        g_folder = name.data();

        testRoundTrip();
        testMissing();
        testDamaged();
        testOtherProfile();
        testNewerVersion();
        testFailedWrite();
        testLarge();

        NSString *made = [NSString stringWithUTF8String:g_folder.c_str()];
        [[NSFileManager defaultManager] removeItemAtPath:made error:nil];

        printf("LinkStore tests: %d checks, %d failures\n", g_checks, g_failures);
        return g_failures > 0 ? 1 : 0;
    }
}
