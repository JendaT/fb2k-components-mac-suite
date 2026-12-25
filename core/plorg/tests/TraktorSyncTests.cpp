//
//  TraktorSyncTests.mm
//  foo_plorg_mac
//
//  Unit tests for TraktorSync (a playlist link and Traktor's collection).
//  Compiled standalone (Foundation only). Made-up names only.
//

#import <Foundation/Foundation.h>
#include "../src/Core/TraktorSync.h"
#include "../src/Core/XMLCheck.h"

#include <cstdio>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

using namespace plorg_link;

typedef std::vector<std::string> List;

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

static std::string joined(const List &list) {
    std::string out;
    for (const std::string &s : list) out += (out.empty() ? "" : " ") + s;
    return out;
}

static const char kShare[] = "/Users/me/Share";
static const char kUUID[] = "11111111-2222-3333-4444-555555555555";

// --- A small collection ---------------------------------------------------------

struct Entry {
    std::string volume, dir, file, artist, title;
    bool analysed = false;
};
struct Playlist {
    std::string folder, name, uuid;
    List keys;
    bool smart = false;
};

static std::unique_ptr<NmlDocument> collection(const std::vector<Entry> &entries,
                                               const std::vector<Playlist> &playlists) {
    std::ostringstream xml;
    xml << "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\" ?>\n<NML VERSION=\"20\"><HEAD COMPANY=\"x\"></HEAD>\n"
        << "<COLLECTION ENTRIES=\"" << entries.size() << "\">";
    for (const Entry &e : entries) {
        xml << "<ENTRY TITLE=\"" << e.title << "\" ARTIST=\"" << e.artist << "\"><LOCATION DIR=\"" << e.dir
            << "\" FILE=\"" << e.file << "\" VOLUME=\"" << e.volume << "\" VOLUMEID=\"" << e.volume << "\"></LOCATION>\n";
        if (e.analysed) xml << "<TEMPO BPM=\"120.000000\" BPM_QUALITY=\"100.000000\"></TEMPO>\n";
        xml << "</ENTRY>\n";
    }
    xml << "</COLLECTION>\n<PLAYLISTS><NODE TYPE=\"FOLDER\" NAME=\"$ROOT\">";
    std::map<std::string, std::vector<const Playlist *>> folders;
    size_t top = 0;
    for (const Playlist &p : playlists) folders[p.folder].push_back(&p);
    for (const auto &f : folders) top += f.first.empty() ? f.second.size() : 1;
    xml << "<SUBNODES COUNT=\"" << top << "\">\n";
    auto node = [&](const Playlist &p) {
        const char *type = p.smart ? "SMARTLIST" : "PLAYLIST";
        xml << "<NODE TYPE=\"" << type << "\" NAME=\"" << p.name << "\"><" << type << " ENTRIES=\"" << p.keys.size()
            << "\" TYPE=\"LIST\" UUID=\"" << p.uuid << "\">";
        for (const std::string &k : p.keys) {
            xml << "<ENTRY><PRIMARYKEY TYPE=\"TRACK\" KEY=\"" << k << "\"></PRIMARYKEY>\n</ENTRY>\n";
        }
        xml << "</" << type << ">\n</NODE>\n";
    };
    for (const auto &f : folders) {
        if (!f.first.empty()) {
            xml << "<NODE TYPE=\"FOLDER\" NAME=\"" << f.first << "\"><SUBNODES COUNT=\"" << f.second.size() << "\">\n";
        }
        for (const Playlist *p : f.second) node(*p);
        if (!f.first.empty()) xml << "</SUBNODES>\n</NODE>\n";
    }
    xml << "</SUBNODES>\n</NODE>\n</PLAYLISTS>\n</NML>\n";
    std::string err;
    auto doc = NmlDocument::parse(NmlBytes::fromString(xml.str()), err);
    if (!doc) {
        printf("FAIL the test collection does not parse: %s\n", err.c_str());
        exit(1);
    }
    return doc;
}

static FolderRule rule(const std::string &volume, const std::string &folder, bool newTracks = false,
                       const std::string &uuid = "", const std::string &prefix = "") {
    FolderRule r;
    r.volume = volume;
    r.folder = folder;
    r.newTracks = newTracks;
    r.volumeUUID = uuid;
    r.prefix = prefix;
    return r;
}

static const char kOne[] = "OldDisk/:A/:one.mp3";
static const char kTwo[] = "OldDisk/:A/:two.mp3";
static const char kTwoSSD[] = "SSD/:A/:two.mp3";
static const char kThree[] = "Boot/:Users/:me/:three.mp3";
static const char kFar[] = "Elsewhere/:far.mp3";

static std::unique_ptr<NmlDocument> usualCollection(void) {
    return collection(
        {{"OldDisk", "/:A/:", "one.mp3", "Art", "One"},
         {"OldDisk", "/:A/:", "two.mp3", "Art", "Two", true},
         {"SSD", "/:A/:", "two.mp3", "Art", "Two"},
         {"Boot", "/:Users/:me/:", "three.mp3", "", "Three"},
         {"Elsewhere", "/:", "far.mp3", "", ""}},
        {{"", "List", "u1", {kOne, kTwo, kTwo, kFar}},
         {"Sets", "Other", "u2", {kThree}},
         {"Sets", "Twin", "dup", {}},
         {"Sets", "Twin 2", "dup", {}}});
}

static TraktorPathMap usualMap(void) {
    return TraktorPathMap({rule("Boot", "/", true), rule("SSD", kShare, true, kUUID), rule("OldDisk", kShare)},
                          {{"/Volumes/share", kShare}});
}

static HubTrack track(const std::string &path) {
    HubTrack t;
    t.native = "file://" + path;
    t.path = path;
    return t;
}

static std::string share(const std::string &rest) { return std::string(kShare) + "/" + rest; }

static std::string reason(const std::map<std::string, std::string> &map, const std::string &id) {
    auto found = map.find(id);
    return found == map.end() ? "(none)" : found->second;
}

// --- Tests ------------------------------------------------------------------------

static void testNatives(void) {
    g_context = "natives";
    CHECK_STR(hubNative("file:///a.mp3", 0), "file:///a.mp3", "a file");
    CHECK_STR(hubNative("file:///a.flac", 3), "file:///a.flac#subsong=3", "a subsong");
    auto text = [](const std::string &native) {
        HubLocation l = parseHubNative(native);
        switch (l.kind) {
            case HubLocation::Kind::File: return "file " + l.path;
            case HubLocation::Kind::Volume: return "volume " + l.volumeUUID + " " + l.path;
            case HubLocation::Kind::Tidal: return "tidal " + l.tidalId;
            case HubLocation::Kind::Other: break;
        }
        return std::string("other");
    };
    CHECK_STR(text("file:///a/b c%20#1.mp3"), "file /a/b c%20#1.mp3", "paths are taken as they are");
    CHECK_STR(text("/a/b.mp3"), "file /a/b.mp3", "a bare path");
    CHECK_STR(text("file:///a.flac#subsong=3"), "other", "a subsong");
    CHECK_STR(text("file:///a.flac#subsong=x"), "file /a.flac#subsong=x", "not a subsong");
    CHECK_STR(text("mac-volume://ABC/x/y.mp3"), "volume ABC x/y.mp3", "a volume");
    CHECK_STR(text("mac-volume://ABC"), "other", "no path");
    CHECK_STR(text("mac-volume:///x"), "other", "no volume");
    CHECK_STR(text("tidal://track/123"), "tidal 123", "TIDAL");
    CHECK_STR(text("tidal://track/123?q=max"), "tidal 123", "TIDAL with a query");
    CHECK_STR(text("tidal://album/123"), "other", "not a track");
    CHECK_STR(text("tidal://track/abc"), "other", "not a number");
    CHECK_STR(text("unpack://zip|5|file:///a.zip|b.mp3"), "other", "an archive");
    CHECK_STR(text("https://radio.example/"), "other", "a stream");
    CHECK_STR(text("file://"), "other", "empty");
}

static void testRead(void) {
    g_context = "read";
    auto doc = usualCollection();
    TraktorPathMap map = usualMap();
    TraktorSync sync(*doc, map);
    TraktorLink link;
    link.uuid = "u2";
    sync.readPlaylist(link);
    CHECK(link.state == TraktorLink::State::Ok, "found");
    CHECK_STR(joined(link.folderPath) + "/" + link.name, "Sets/Other", "its place");
    CHECK_STR(joined(link.keys), kThree, "its tracks");
    link.uuid = "nope";
    sync.readPlaylist(link);
    CHECK(link.state == TraktorLink::State::Gone && link.keys.empty() && link.name.empty(), "gone");
    link.create = true;
    sync.readPlaylist(link);
    CHECK(link.state == TraktorLink::State::New, "to be made");
    link.uuid = "u1";
    sync.readPlaylist(link);
    CHECK(link.state == TraktorLink::State::Ok, "made meanwhile");
    link.uuid = "dup";
    sync.readPlaylist(link);
    CHECK(link.state == TraktorLink::State::NotUsable && !link.problem.empty(), "two of one ID");
    CHECK(!sync.writeProblem({&link, {}, {}, ""}).empty(), "can't be written");

    g_context = "a track that is not in the collection";
    auto broken = collection({}, {{"", "List", "u1", {kOne}}});
    link = TraktorLink();
    link.uuid = "u1";
    TraktorSync(*broken, map).readPlaylist(link);
    CHECK(link.state == TraktorLink::State::NotUsable, "the playlist is left alone");
}

static void testIds(void) {
    g_context = "ids";
    auto doc = usualCollection();
    TraktorPathMap map = usualMap();
    TraktorSync sync(*doc, map);
    TraktorLink link;
    link.uuid = "u1";
    HubTrack stream;
    stream.native = "https://radio.example/";
    stream.problem = "Not a file";
    HubTrack kept = track("/Users/me/moved.mp3");
    link.hub = {track("/Volumes/share/A/One.mp3"), stream, kept, track("/Users/ME/Three.mp3")};
    link.baseHub = {{"kept id", kept.native}};
    link.baseRemote = {{"kept far", kFar}};
    sync.readPlaylist(link);
    sync.assignLinkIds(link);
    CHECK_STR(joined(link.hubIds), "/users/me/share/a/one.mp3 hub:https://radio.example/ kept id /users/me/three.mp3",
              "hub");
    CHECK_STR(joined(link.remoteIds),
              "/users/me/share/a/one.mp3 /users/me/share/a/two.mp3 /users/me/share/a/two.mp3 kept far", "remote");
    link.baseRemote.clear();
    sync.assignLinkIds(link);
    CHECK_STR(link.remoteIds[3], std::string("remote:") + kFar, "no rule");

    // A file that went to another place of the hub but is the same one for Traktor.
    link.baseRemote = {{std::string("remote:") + kOne, kOne}};
    sync.assignLinkIds(link);
    CHECK_STR(link.remoteIds[0], "/users/me/share/a/one.mp3", "a rule was added since");
}

static TraktorPlaces usualPlaces(const std::map<std::string, FileState> &files) {
    TraktorPlaces places;
    places.volumeNameByUUID = {{kUUID, "SSD"}};
    places.importDate = "2026/1/2";
    places.traktorFile = [files](const TraktorPathMap::Target &target, uint64_t &sizeKB) {
        sizeKB = 77;
        auto found = files.find(target.loc.key());
        return found == files.end() ? FileState::Missing : found->second;
    };
    places.hubFile = [files](const std::string &posix) {
        auto found = files.find(posix);
        return found == files.end() ? FileState::Missing : found->second;
    };
    places.libraryLocations = [](const std::set<std::string> &ids) {
        std::map<std::string, std::string> out;
        const std::string id = "/users/me/three.mp3";
        if (ids.count(id)) out[id] = "file:///Users/me/Three.MP3";
        return out;
    };
    places.hubTags = [](const std::string &native) {
        TrackTags tags;
        if (native.find("new") != std::string::npos) tags = {"Art\nist", "Title", "Alb\x01um"};
        return tags;
    };
    return places;
}

static void testPlace(void) {
    g_context = "place in Traktor";
    auto doc = usualCollection();
    TraktorPathMap map = usualMap();
    TraktorSync sync(*doc, map);
    TraktorLink link;
    link.uuid = "u2";
    HubTrack stream;
    stream.native = "https://radio.example/";
    stream.problem = "Not a file";
    link.hub = {track("/Users/me/three.mp3"), track(share("A/two.mp3")),     track(share("A/new.mp3")),
                track(share("A/gone.mp3")),   track(share("A/unplugged.mp3")), track(share("A/unsure.mp3")),
                stream,                       track("/Volumes/Stick/x.mp3"), track(share("A/b\xFF.mp3"))};
    sync.readPlaylist(link);
    sync.assignLinkIds(link);
    TraktorPlaces places = usualPlaces({{"SSD/:A/:new.mp3", FileState::Exists},
                                        {"SSD/:A/:unplugged.mp3", FileState::NotConnected},
                                        {"SSD/:A/:unsure.mp3", FileState::Unknown}});
    sync.placeTracks({&link}, places);
    const std::string base = "/users/me/share/a/";
    CHECK_STR(reason(link.newKeys, base + "two.mp3"), kTwoSSD, "the entry at the place for new tracks");
    CHECK(!link.newEntries.count(base + "two.mp3"), "no new one for it");
    CHECK_STR(reason(link.newKeys, base + "new.mp3"), "SSD/:A/:new.mp3", "a new entry");
    CHECK(link.newEntries.count(base + "new.mp3") == 1, "a new entry");
    const NmlNewEntry &fresh = link.newEntries[base + "new.mp3"];
    CHECK_STR(fresh.title + "|" + fresh.artist + "|" + fresh.album + "|" + fresh.importDate, "Title|Art ist|Alb um|2026/1/2",
              "its tags, as far as XML can hold them");
    CHECK(fresh.sizeKB == 77, "its size");
    CHECK_STR(reason(link.notInRemote, base + "gone.mp3"), "Not on the disk \"SSD\"", "no such file");
    CHECK_STR(reason(link.notInRemote, base + "unplugged.mp3"), "The disk \"SSD\" is not connected", "disk away");
    CHECK_STR(reason(link.notInRemote, base + "unsure.mp3"), "Its file can't be checked now", "unknown");
    CHECK_STR(reason(link.notInRemote, "hub:https://radio.example/"), "Not a file", "a stream");
    CHECK_STR(reason(link.notInRemote, "/volumes/stick/x.mp3"), "No folder rule for new tracks from there", "no rule");
    CHECK_STR(reason(link.notInRemote, link.hubIds[8]), "Traktor can't store this file name", "not UTF-8");
    CHECK_STR(reason(link.notInRemote, "/users/me/three.mp3"), "(none)", "in both");
    CHECK_STR(reason(link.labels, base + "new.mp3"), "Art\nist - Title", "label from the tags");
    CHECK_STR(reason(link.labels, base + "gone.mp3"), "gone.mp3", "label from the file name");
    CHECK(!link.labels.count("/users/me/three.mp3"), "no label for what both have");
    CHECK_STR(reason(link.labels, "hub:https://radio.example/"), "https://radio.example/", "label from the address");

    g_context = "the analysed entry";
    auto twins = collection({{"SSD", "/:A/:", "T.mp3", "", ""}, {"SSD", "/:A/:", "t.mp3", "", "", true}, {"SSD", "/:a/:", "T.MP3", "", ""}},
                            {{"", "List", "u1", {}}});
    TraktorSync twinSync(*twins, map);
    TraktorLink twin;
    twin.uuid = "u1";
    twin.hub = {track(share("A/T.mp3"))};
    twinSync.readPlaylist(twin);
    twinSync.assignLinkIds(twin);
    twinSync.placeTracks({&twin}, places);
    CHECK_STR(reason(twin.newKeys, base + "t.mp3"), "SSD/:A/:t.mp3", "wins");

    g_context = "place in foobar2000";
    auto far = collection({{"OldDisk", "/:A/:", "one.mp3", "Art", "One"}, {"OldDisk", "/:A/:", "two.mp3", "", ""},
                           {"Boot", "/:Users/:me/:", "three.mp3", "", ""}, {"Elsewhere", "/:", "far.mp3", "", ""},
                           {"OldDisk", "/:A/:", "unsure.mp3", "", ""}},
                          {{"", "List", "u1", {kOne, kTwo, kThree, kFar, "OldDisk/:A/:unsure.mp3"}}});
    TraktorSync farSync(*far, map);
    TraktorLink in;
    in.uuid = "u1";
    farSync.readPlaylist(in);
    farSync.assignLinkIds(in);
    farSync.placeTracks({&in}, usualPlaces({{share("A/one.mp3"), FileState::Exists},
                                           {share("A/unsure.mp3"), FileState::Unknown}}));
    CHECK_STR(reason(in.hubLocations, base + "one.mp3"), "file://" + share("A/one.mp3"), "the file");
    CHECK_STR(reason(in.hubLocations, "/users/me/three.mp3"), "file:///Users/me/Three.MP3", "the library's spelling");
    CHECK_STR(reason(in.notInHub, base + "two.mp3"), "File not found", "missing");
    CHECK_STR(reason(in.notInHub, base + "unsure.mp3"), "Its file can't be checked now", "unknown");
    CHECK_STR(reason(in.notInHub, std::string("remote:") + kFar), "No folder rule for its disk or folder", "no rule");
    CHECK_STR(reason(in.labels, base + "one.mp3"), "Art - One", "label from Traktor");
    CHECK_STR(reason(in.labels, base + "two.mp3"), "two.mp3", "label from the file name");
    CHECK_STR(reason(in.labels, std::string("remote:") + kFar), "far.mp3", "label from the file name");

    g_context = "nothing known about files";
    TraktorPlaces none;
    in.notInHub.clear();
    farSync.placeTracks({&in}, none);
    CHECK(in.hubLocations.empty() && in.notInHub.size() == 5, "nothing is placed");
    sync.placeTracks({&link}, none);
    CHECK(link.newEntries.empty() && link.newKeys.size() == 1, "only what Traktor has already is placed");
    CHECK_STR(reason(link.notInRemote, base + "new.mp3"), "Its file can't be checked now", "the rest waits");

    g_context = "playlists without a list";
    TraktorLink gone;
    gone.uuid = "nope";
    gone.hub = {track(share("A/new.mp3"))};
    sync.readPlaylist(gone);
    sync.placeTracks({&gone}, places);
    CHECK(gone.newEntries.empty() && gone.notInRemote.empty(), "are passed over");
}

// Writes and reads back; the edit has to pass TraktorNml's own checks.
static std::unique_ptr<NmlDocument> written(const NmlDocument &doc, const NmlEdit &edit) {
    std::string out, err;
    if (!applyEdit(doc, edit, out, err)) {
        CHECK(false, "apply: " + err);
        return nullptr;
    }
    auto bytes = NmlBytes::fromString(out);
    CHECK(verifyEdit(doc, edit, bytes, acceptedByXMLParser, err), "verify: " + err);
    return NmlDocument::parse(bytes, err);
}

static void testEdit(void) {
    g_context = "edit";
    auto doc = usualCollection();
    TraktorPathMap map = usualMap();
    TraktorSync sync(*doc, map);
    TraktorPlaces places = usualPlaces({{"SSD/:A/:new.mp3", FileState::Exists}});
    const std::string base = "/users/me/share/a/";

    TraktorLink one, fresh, fresh2;
    one.uuid = "u1";
    one.hub = {track(share("A/new.mp3")), track(share("A/two.mp3")), track(share("A/two.mp3")),
               track(share("A/two.mp3")), track(share("A/one.mp3"))};
    fresh.uuid = newPlaylistUUID();
    fresh2.uuid = newPlaylistUUID();
    fresh.create = fresh2.create = true;
    fresh.hub = fresh2.hub = {track(share("A/new.mp3")), track("/Users/me/three.mp3")};
    std::vector<TraktorLink *> all = {&one, &fresh, &fresh2};
    for (TraktorLink *link : all) {
        sync.readPlaylist(*link);
        sync.assignLinkIds(*link);
    }
    sync.placeTracks(all, places);

    TraktorWrite w1{&one, one.hubIds, {}, ""}, w2{&fresh, fresh.hubIds, {"Sets", "Deep"}, "Twin"},
        w3{&fresh2, fresh2.hubIds, {"Sets", "Deep"}, "Twin"};
    for (const TraktorWrite *w : {&w1, &w2, &w3}) CHECK_STR(sync.writeProblem(*w), "", "can be written");
    NmlEdit edit = sync.buildEdit({w1, w2, w3});
    CHECK(edit.newEntries.size() == 1, "one new entry for all");
    CHECK(edit.newNodes.size() == 3, "one new folder, two playlists");
    auto after = written(*doc, edit);
    if (after) {
        TraktorSync again(*after, map);
        for (TraktorLink *link : all) {
            link->baseRemote.clear();
            again.readPlaylist(*link);
            again.assignLinkIds(*link);
            CHECK(link->remoteIds == link->hubIds, "the playlist holds what it should");
        }
        CHECK_STR(joined(one.keys), std::string("SSD/:A/:new.mp3 ") + kTwo + " " + kTwo + " " + kTwo + " " + kOne,
                  "its own entries stay, though another is at the place for new tracks");
        CHECK_STR(joined(fresh.folderPath) + "/" + fresh.name, "Sets Deep/Twin", "in the folders asked for");
        CHECK_STR(joined(fresh2.folderPath) + "/" + fresh2.name, "Sets Deep/Twin 2", "names don't repeat");
        CHECK(after->entryCount() == doc->entryCount() + 1, "entries");
    }

    g_context = "nothing to change";
    TraktorLink same;
    same.uuid = "u1";
    sync.readPlaylist(same);
    sync.assignLinkIds(same);
    edit = sync.buildEdit({{&same, same.remoteIds, {}, ""}});
    CHECK(edit.playlistKeys.empty() && edit.newEntries.empty() && edit.newNodes.empty(), "no edit");

    g_context = "names taken in Traktor";
    TraktorLink named;
    named.uuid = newPlaylistUUID();
    named.create = true;
    sync.readPlaylist(named);
    edit = sync.buildEdit({{&named, {}, {"Sets"}, "Other"}});
    CHECK(edit.newNodes.size() == 1 && edit.newNodes[0].name == "Other 2", "gets a number");
    CHECK(written(*doc, edit) != nullptr, "an empty playlist");
    edit = sync.buildEdit({{&named, {}, {}, "List"}});
    CHECK(edit.newNodes.size() == 1 && edit.newNodes[0].name == "List 2" && edit.newNodes[0].parent == 0, "at the top");
    CHECK(written(*doc, edit) != nullptr, "at the top");

    g_context = "writes that make no sense";
    CHECK(!sync.writeProblem({&same, {"nowhere"}, {}, ""}).empty(), "a track without a place");
    CHECK(!sync.writeProblem({&named, {}, {}, "a\\b"}).empty(), "a name Traktor can't have");
    CHECK(!sync.writeProblem({&named, {}, {"x", " "}, "a"}).empty(), "an empty folder name");
    CHECK_STR(sync.writeProblem({&named, {}, {"x"}, "a/b"}), "", "a slash is fine");
    TraktorLink gone;
    gone.uuid = "nope";
    sync.readPlaylist(gone);
    CHECK(!sync.writeProblem({&gone, {}, {}, ""}).empty(), "a playlist that is gone");
}

static std::string rulesText(const std::vector<FolderRule> &rules) {
    std::string out;
    for (const FolderRule &r : rules) {
        out += r.volume + ":" + r.prefix + ">" + r.folder + (r.newTracks ? "+" : "") +
               (r.volumeUUID.empty() ? "" : "*") + " ";
    }
    return out;
}

static void testRules(void) {
    g_context = "saved rules";
    std::vector<FolderRule> rules = {rule("Boot", "/", true), rule("A \"disk\" \xC3\xA9", "/x/y", false, kUUID, "a/b")}, back;
    CHECK(rulesFromJSON(rulesToJSON(rules), back), "read back");
    CHECK_STR(rulesText(back), rulesText(rules), "the same");
    CHECK(rulesFromJSON("[]", back) && back.empty(), "no rules");
    for (const char *bad : {"", "x", "{}", "[1]", "[{\"volume\":1}]", "[{\"newTracks\":\"yes\"}]"}) {
        CHECK(!rulesFromJSON(bad, back), bad);
    }

    g_context = "present names";
    rules = {rule("SSD", kShare, true, kUUID), rule("Boot", "/", true)};
    CHECK_STR(rulesText(withPresentNames(rules, {})), rulesText(rules), "not connected");
    CHECK_STR(rulesText(withPresentNames(rules, {{kUUID, "SSD"}})), rulesText(rules), "the same name");
    CHECK_STR(rulesText(withPresentNames(rules, {{kUUID, "New"}})), rulesText(rules) + "New:>/Users/me/Share* ", "renamed");
    TraktorPathMap map(withPresentNames(rules, {{kUUID, "New"}}), {});
    std::string posix;
    NmlLocation loc;
    loc.dir = "/:A/:";
    loc.file = "x.mp3";
    for (const char *name : {"SSD", "New"}) {
        loc.volume = name;
        CHECK(map.toHub(loc, posix) && posix == share("A/x.mp3"), name);
    }

    g_context = "folders";
    auto folders = topFoldersBelow("/s", {"/s/a/1", "/s/b/c/2", "/s/a/3", "/s/file", "/sx/q/1", "/t/z/1"});
    CHECK_STR(joined(List(folders.begin(), folders.end())), "a b", "below the share");
    CHECK(topFoldersBelow("", {"/a/b"}).empty(), "no share");

    g_context = "default rules";
    std::vector<Entry> entries;
    for (int i = 0; i < 25; i++) entries.push_back({"OldDisk", "/:Music/:", std::to_string(i) + ".mp3", "", ""});
    for (int i = 0; i < 25; i++) entries.push_back({"Boot", "/:Music/:", std::to_string(i) + ".mp3", "", ""});
    auto doc = collection(entries, {});
    RuleHints hints;
    CHECK_STR(rulesText(defaultRules(*doc, hints)), "", "nothing known");
    hints.bootVolume = "Boot";
    CHECK_STR(rulesText(defaultRules(*doc, hints)), "Boot:>/+ ", "boot volume");
    hints.shareFolder = "/s";
    hints.shareTopFolders = {"music", "sets"};
    CHECK_STR(rulesText(defaultRules(*doc, hints)), "Boot:>/+ OldDisk:>/s ", "with a share; the boot volume keeps its rule");
    hints.ssdUUID = kUUID;
    hints.ssdName = "SSD";
    hints.ssdSubfolder = "music";
    CHECK_STR(rulesText(defaultRules(*doc, hints)), "Boot:>/+ SSD:music>/s+* OldDisk:>/s ", "SSD as set");
    hints.ssdTopFolders = {"Music", "sets", "junk"};
    hints.ssdSubfolderFolders = {"sets"};
    CHECK_STR(rulesText(defaultRules(*doc, hints)), "Boot:>/+ SSD:music>/s+* OldDisk:>/s ", "not connected");
    hints.ssdConnected = true;
    CHECK_STR(rulesText(defaultRules(*doc, hints)), "Boot:>/+ SSD:>/s+* OldDisk:>/s ", "its top level looks like the share");
    hints.ssdSubfolderFolders = {"music", "sets"};
    CHECK_STR(rulesText(defaultRules(*doc, hints)), "Boot:>/+ SSD:music>/s+* OldDisk:>/s ", "as good as the top level");
}

static void testProcess(void) {
    g_context = "process";
    CHECK(isTraktorExecutable("/Applications/Traktor Pro 4/Traktor Pro 4.app/Contents/MacOS/Traktor Pro 4"), "Traktor");
    CHECK(isTraktorExecutable("/Applications/Traktor Pro 3.app/Contents/MacOS/Traktor Pro 3"), "an older one");
    CHECK(!isTraktorExecutable("/Applications/Traktor Pro 4/Traktor Pro 4.app/Contents/MacOS/crashpad_handler"), "its crash reporter");
    CHECK(!isTraktorExecutable("/Applications/Other.app/Contents/MacOS/Traktor"), "another application");
    CHECK(!isTraktorExecutable("/usr/bin/vim"), "a tool");
    CHECK(!isTraktorExecutable(""), "nothing");
}

int main() {
    @autoreleasepool {
        testNatives();
        testRead();
        testIds();
        testPlace();
        testEdit();
        testRules();
        testProcess();
    }
    printf("TraktorSync tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;
}
