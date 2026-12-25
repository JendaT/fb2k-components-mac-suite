//
//  TraktorNmlTests.cpp
//  foo_plorg
//
//  Unit tests for TraktorNml (reading, editing and verifying Traktor's
//  collection.nml). Synthetic data only. The real second parser has its test
//  with the component.
//

#include "common/tests/Fakes.h"
#include "plorg/TraktorNml.h"

#include <cstdio>
#include <cstdlib>
#include <random>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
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

typedef std::vector<std::string> Strings;
typedef std::vector<std::pair<std::string, std::string>> Replacements;

// --- The sample collection ------------------------------------------------------

static const char kUuidSet[] = "0123456789abcdef0123456789abcdef";
static const char kUuidMain[] = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
static const char kUuidEmpty[] = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
static const char kUuidDeep[] = "dddddddddddddddddddddddddddddddd";
static const char kUuidNew[] = "00000000000000000000000000000001";
static const char kUuidNew2[] = "00000000000000000000000000000002";

static const char kKey1[] = "Disk/:music/:Band [2020] Album/:01 First.flac";
static const char kKey2[] = "Disk/:music/:R&B \"Best\" <of>/:02 Second.flac";
static const char kKey3[] = "boot/:Users/:me/:Třetí.mp3";
static const char kKey4[] = "C/:/:old/:04.mp3";

static std::string entryXml(int n) {
    switch (n) {
        case 1: return
            "<ENTRY MODIFIED_DATE=\"2026/1/2\" MODIFIED_TIME=\"100\" AUDIO_ID=\"AAB//w==\" TITLE=\"First &amp; Last\" "
            "ARTIST=\"A &quot;Quoted&quot; Band\"><LOCATION DIR=\"/:music/:Band [2020] Album/:\" "
            "FILE=\"01 First.flac\" VOLUME=\"Disk\" VOLUMEID=\"Disk\"></LOCATION>\n"
            "<ALBUM TRACK=\"1\" TITLE=\"Album\"></ALBUM>\n"
            "<MODIFICATION_INFO AUTHOR_TYPE=\"user\"></MODIFICATION_INFO>\n"
            "<INFO BITRATE=\"900000\" COMMENT=\"line 1&#xA;line 2 -> end\" IMPORT_DATE=\"2026/1/2\"></INFO>\n"
            "<TEMPO BPM=\"120.000000\" BPM_QUALITY=\"100.000000\"></TEMPO>\n"
            "<CUE_V2 NAME=\"AutoGrid\" DISPL_ORDER=\"0\" TYPE=\"4\"><GRID BPM=\"120.000000\"></GRID>\n"
            "</CUE_V2>\n"
            "</ENTRY>\n";
        case 2: return
            "<ENTRY TITLE=\"Second\"><LOCATION DIR=\"/:music/:R&amp;B &quot;Best&quot; &lt;of>/:\" "
            "FILE=\"02 Second.flac\" VOLUME=\"Disk\" VOLUMEID=\"Disk\"></LOCATION>\n"
            "<MODIFICATION_INFO AUTHOR_TYPE=\"importer\"></MODIFICATION_INFO>\n"
            "<INFO IMPORT_DATE=\"2026/1/3\" FILESIZE=\"384\"></INFO>\n"
            "</ENTRY>\n";
        case 3: return
            "<ENTRY TITLE=\"T&#x159;et&#237;\" ARTIST=\"Kdosi\"><LOCATION DIR=\"/:Users/:me/:\" "
            "FILE=\"T\xC5\x99" "et\xC3\xAD.mp3\" VOLUME=\"boot\" VOLUMEID=\"boot\"></LOCATION>\n"
            "<MODIFICATION_INFO AUTHOR_TYPE=\"user\"></MODIFICATION_INFO>\n"
            "<INFO IMPORT_DATE=\"2026/1/4\"></INFO>\n"
            "<TEMPO BPM=\"140.000000\" BPM_QUALITY=\"100.000000\"></TEMPO>\n"
            "</ENTRY>\n";
        default: return
            "<ENTRY TITLE=\"Fourth\"><LOCATION DIR=\"/:old/:\" FILE=\"04.mp3\" VOLUME=\"C/:\" "
            "VOLUMEID=\"12ab34cd\"></LOCATION>\n"
            "<MODIFICATION_INFO AUTHOR_TYPE=\"user\"></MODIFICATION_INFO>\n"
            "<INFO IMPORT_DATE=\"2012/6/18\"></INFO>\n"
            "</ENTRY>\n";
    }
}

static const char kRaw2[] = "Disk/:music/:R&amp;B &quot;Best&quot; &lt;of>/:02 Second.flac";  // kKey2 in the file

static std::string keyXml(const std::string &raw) {
    return "<ENTRY><PRIMARYKEY TYPE=\"TRACK\" KEY=\"" + raw + "\"></PRIMARYKEY>\n</ENTRY>\n";
}

static std::string listXml(const std::string &name, const std::string &uuid, const Strings &rawKeys) {
    std::string out = "<NODE TYPE=\"PLAYLIST\" NAME=\"" + name + "\"><PLAYLIST ENTRIES=\"" +
                      std::to_string(rawKeys.size()) + "\" TYPE=\"LIST\" UUID=\"" + uuid + "\">";
    for (const std::string &k : rawKeys) out += keyXml(k);
    return out + "</PLAYLIST>\n</NODE>\n";
}

static std::string folderXml(const std::string &name, int count, const std::string &children) {
    return "<NODE TYPE=\"FOLDER\" NAME=\"" + name + "\"><SUBNODES COUNT=\"" + std::to_string(count) + "\">" +
           children + "</SUBNODES>\n</NODE>\n";
}

static const char kHead[] =
    "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\" ?>\n"
    "<NML VERSION=\"20\"><HEAD COMPANY=\"www.native-instruments.com\" PROGRAM=\"Traktor Pro 4\"></HEAD>\n";
static const char kSets[] =
    "<SETS ENTRIES=\"1\"><SET TITLE=\"S\" QUANT_VAlUE=\"4\"><LOCATION DIR=\"/:\" FILE=\"s.set\" VOLUME=\"Disk\" "
    "VOLUMEID=\"Disk\"></LOCATION>\n</SET>\n</SETS>\n";
static const char kTail[] =
    "<INDEXING><SORTING_INFO PATH=\"[2026]\\Main\"><CRITERIA ATTRIBUTE=\"4\" DIRECTION=\"0\"></CRITERIA>\n"
    "</SORTING_INFO>\n</INDEXING>\n</NML>\n";

// 0 $ROOT: 1 "[2026]" (2 "deep" (3 "Deep"), 4 "Main"), 5 "Empty", 6 "Set 1/2"
static std::string treeXml() {
    return folderXml("$ROOT", 3,
        folderXml("[2026]", 2,
            folderXml("deep", 1, listXml("Deep", kUuidDeep, {kKey3})) +
            listXml("Main", kUuidMain, {kKey1, kRaw2, kKey1})) +
        listXml("Empty", kUuidEmpty, {}) +
        listXml("Set 1/2 &amp; more", kUuidSet, {kKey4, kKey3}));
}

static std::string documentXml(const std::string &entries, int entryCount, const std::string &tree) {
    return std::string(kHead) + "<COLLECTION ENTRIES=\"" + std::to_string(entryCount) + "\">" + entries +
           "</COLLECTION>\n" + kSets + "<PLAYLISTS>" + tree + "</PLAYLISTS>\n" + kTail;
}

static std::string sampleXml() {
    return documentXml(entryXml(1) + entryXml(2) + entryXml(3) + entryXml(4), 4, treeXml());
}

// --- Helpers ----------------------------------------------------------------------

static std::unique_ptr<NmlDocument> parseText(const std::string &xml, std::string &err) {
    return NmlDocument::parse(NmlBytes::fromString(xml), err);
}

static std::unique_ptr<NmlDocument> mustParse(const std::string &xml) {
    std::string err;
    std::unique_ptr<NmlDocument> doc = parseText(xml, err);
    if (!doc) {
        printf("FATAL [%s] sample does not parse: %s\n", g_context.c_str(), err.c_str());
        throw std::runtime_error("no document to go on with");
    }
    return doc;
}

// Replaces the first `from` after the place where the previous one was found.
static std::string replaced(std::string s, const Replacements &all) {
    size_t at = 0;
    for (const auto &r : all) {
        size_t pos = s.find(r.first, at);
        if (pos == std::string::npos) {
            CHECK(false, "test text not found: " + r.first);
            return s;
        }
        s.replace(pos, r.first.size(), r.second);
        at = pos + r.second.size();
    }
    return s;
}

static bool contains(const std::string &s, const std::string &part) {
    return s.find(part) != std::string::npos;
}

static void checkRejected(const std::string &xml, const std::string &reason, const std::string &what) {
    std::string err;
    std::unique_ptr<NmlDocument> doc = parseText(xml, err);
    CHECK(!doc, what + ": refused");
    CHECK(contains(err, reason), what + ": reason is \"" + err + "\", expected \"" + reason + "\"");
}

static NmlNewEntry newEntry(const std::string &file) {
    NmlNewEntry e;
    e.loc.volume = "Disk";
    e.loc.dir = "/:music/:New & <old>/:";
    e.loc.file = file;
    e.title = "Title \"x\"";
    e.artist = "Artist";
    e.album = "Album";
    e.importDate = "2026/12/10";
    e.sizeKB = 1234;
    return e;
}

static NmlNewNode newNode(const std::string &tempId, bool folder, int parent, const std::string &parentTempId,
                          const std::string &name, const std::string &uuid) {
    NmlNewNode n;
    n.tempId = tempId;
    n.folder = folder;
    n.parent = parent;
    n.parentTempId = parentTempId;
    n.name = name;
    n.uuid = uuid;
    return n;
}

static std::string mustApply(const NmlDocument &doc, const NmlEdit &edit) {
    std::string out, err;
    CHECK(applyEdit(doc, edit, out, err), "edit applies: " + err);
    return out;
}

// In place of the second parser: takes everything that has an XML version, and
// the runs of tracks.
static Strings g_pieces;
static bool accepts(std::string_view xml) {
    g_pieces.emplace_back(xml);
    return xml.substr(0, 3) == "<x>" || xml.substr(0, 13) == "<?xml version";
}

static void checkVerified(const NmlDocument &doc, const NmlEdit &edit, const std::string &out) {
    std::string err;
    CHECK(verifyEdit(doc, edit, NmlBytes::fromString(out), accepts, err), "edit verified: " + err);
}

static void checkNotVerified(const NmlDocument &doc, const NmlEdit &edit, const std::string &out,
                             const std::string &reason, const std::string &what) {
    std::string err;
    CHECK(!verifyEdit(doc, edit, NmlBytes::fromString(out), accepts, err), what + ": caught");
    CHECK(contains(err, reason), what + ": reason is \"" + err + "\", expected \"" + reason + "\"");
}

static void checkNotApplied(const NmlDocument &doc, const NmlEdit &edit, const std::string &reason,
                            const std::string &what) {
    std::string out = "untouched", err;
    CHECK(!applyEdit(doc, edit, out, err), what + ": refused");
    CHECK(contains(err, reason), what + ": reason is \"" + err + "\", expected \"" + reason + "\"");
    CHECK_STR(out, "untouched", what + ": out");
}

// Calls everything a caller can call.
static size_t exercise(const NmlDocument &doc) {
    size_t n = 0;
    std::string why;
    for (size_t i = 0; i < doc.nodes().size(); i++) {
        n += doc.playlistKeys((int)i).size() + (doc.playlistEditable((int)i, why) ? 1 : 0);
        n += (size_t)(doc.findPlaylist(doc.nodes()[i].uuid) + 1);
    }
    for (size_t i = 0; i <= doc.entryCount(); i++) {
        n += (size_t)(doc.findEntry(doc.entryLocation(i).key()) + 1);
        n += doc.entryTitle(i).size() + doc.entryArtist(i).size() + (doc.entryAnalysed(i) ? 1 : 0);
    }
    return n;
}

int main(void) {
    const std::string sample = sampleXml();

    // --- Reading ---
    {
        g_context = "read";
        auto doc = mustParse(sample);
        const auto &nodes = doc->nodes();
        CHECK(nodes.size() == 7, "7 nodes");
        CHECK(nodes[0].folder && nodes[0].name == "$ROOT" && nodes[0].parent == -1, "root");
        CHECK(nodes[0].children == std::vector<int>({1, 5, 6}), "children of the root");
        CHECK(nodes[1].folder && nodes[1].name == "[2026]" && nodes[1].children == std::vector<int>({2, 4}), "folder");
        CHECK(nodes[2].folder && nodes[2].parent == 1 && nodes[2].children == std::vector<int>({3}), "sub-folder");
        CHECK(!nodes[3].folder && nodes[3].name == "Deep" && nodes[3].parent == 2 && nodes[3].uuid == kUuidDeep, "deep playlist");
        CHECK(nodes[4].entryCount == 3 && nodes[5].entryCount == 0 && nodes[6].entryCount == 2, "track counts");
        CHECK_STR(nodes[6].name, "Set 1/2 & more", "slash and entity in a name");
        CHECK(nodes[0].uuid.empty() && nodes[0].entryCount == 0, "a folder has neither ID nor tracks");

        CHECK(doc->findPlaylist(kUuidMain) == 4 && doc->findPlaylist(kUuidEmpty) == 5, "playlist by ID");
        CHECK(doc->findPlaylist("nope") == -1 && doc->findPlaylist("") == -1, "no such playlist");
        CHECK(doc->playlistKeys(4) == Strings({kKey1, kKey2, kKey1}), "keys decoded, in order, with duplicates");
        CHECK(doc->playlistKeys(5).empty() && doc->playlistKeys(0).empty() && doc->playlistKeys(-1).empty() &&
              doc->playlistKeys(99).empty(), "no keys");

        std::string why;
        CHECK(doc->playlistEditable(4, why) && why.empty(), "a plain playlist can be edited");
        CHECK(!doc->playlistEditable(1, why) && !why.empty(), "a folder cannot");
        CHECK(!doc->playlistEditable(-1, why) && !doc->playlistEditable(99, why), "nothing cannot");

        CHECK(doc->entryCount() == 4, "4 tracks");
        NmlLocation l = doc->entryLocation(1);
        CHECK_STR(l.volume, "Disk", "volume");
        CHECK_STR(l.dir, "/:music/:R&B \"Best\" <of>/:", "dir decoded, raw '>' kept");
        CHECK_STR(l.file, "02 Second.flac", "file");
        CHECK_STR(l.key(), kKey2, "key");
        CHECK_STR(doc->entryLocation(3).volumeId, "12ab34cd", "volume ID");
        CHECK(doc->findEntry(kKey1) == 0 && doc->findEntry(kKey2) == 1 && doc->findEntry(kKey3) == 2 &&
              doc->findEntry(kKey4) == 3, "track by key");
        CHECK(doc->findEntry("Disk/:nope") == -1 && doc->findEntry("") == -1, "no such track");
        CHECK(doc->entryAnalysed(0) && !doc->entryAnalysed(1) && doc->entryAnalysed(2) && !doc->entryAnalysed(4), "analysed");
        CHECK_STR(doc->entryTitle(0), "First & Last", "title");
        CHECK_STR(doc->entryArtist(0), "A \"Quoted\" Band", "artist");
        CHECK_STR(doc->entryTitle(2), "Třetí", "numeric entities");
        CHECK(doc->entryArtist(1).empty() && doc->entryTitle(99).empty() && doc->entryLocation(99).key().empty(), "nothing there");

        auto empty = mustParse(documentXml("", 0, folderXml("$ROOT", 0, "")));
        CHECK(empty->entryCount() == 0 && empty->nodes().size() == 1, "an empty collection");
        auto swapped = mustParse(std::string(kHead) + "<PLAYLISTS>" + folderXml("$ROOT", 0, "") +
                                 "</PLAYLISTS>\n<COLLECTION ENTRIES=\"0\"></COLLECTION>\n</NML>");
        CHECK(swapped->nodes().size() == 1, "playlists before the collection");
    }

    // --- Playlists that are not plain lists ---
    {
        g_context = "special playlists";
        std::string tree = folderXml("$ROOT", 4,
            "<NODE TYPE=\"SMARTLIST\" NAME=\"Smart\"><SMARTLIST UUID=\"" + std::string(kUuidNew) +
            "\"><SEARCH_EXPRESSION VERSION=\"1\" QUERY=\"x\"></SEARCH_EXPRESSION>\n</SMARTLIST>\n</NODE>\n" +
            replaced(listXml("Other type", kUuidMain, {}), {{"\"LIST\"", "\"OTHER\""}}) +
            replaced(listXml("Extra", kUuidDeep, {kKey1}), {{"TYPE=\"TRACK\"", "TYPE=\"STEM\""}}) +
            replaced(listXml("No ID", "", {kKey1}), {{" UUID=\"\"", ""}}));
        auto doc = mustParse(documentXml(entryXml(1), 1, tree));
        std::string why;
        CHECK(doc->nodes().size() == 5 && doc->nodes()[1].name == "Smart" && !doc->nodes()[1].folder, "smart playlist listed");
        for (int i = 1; i <= 4; i++) {
            CHECK(!doc->playlistEditable(i, why) && !why.empty(), doc->nodes()[(size_t)i].name + " cannot be edited");
        }
        CHECK(doc->playlistKeys(3) == Strings({kKey1}), "its keys can still be read");
        NmlEdit edit;
        edit.playlistKeys[kUuidDeep] = {};
        checkNotApplied(*doc, edit, "cannot be changed", "playlist with extras");
        NmlEdit add;
        add.newNodes.push_back(newNode("", false, 0, "", "New", kUuidNew2));
        checkVerified(*doc, add, mustApply(*doc, add));

        auto same = mustParse(documentXml("", 0, folderXml("$ROOT", 2, listXml("A", kUuidMain, {}) + listXml("B", kUuidMain, {}))));
        CHECK(!same->playlistEditable(1, why) && !same->playlistEditable(2, why), "two playlists with one ID");

        std::string extraAttr = replaced(documentXml(entryXml(1), 1, folderXml("$ROOT", 1, listXml("A", kUuidMain, {kKey1}))),
                                         {{"<PLAYLISTS>", "<PLAYLISTS>"}, {"<ENTRY>", "<ENTRY X=\"1\">"}});
        CHECK(!mustParse(extraAttr)->playlistEditable(1, why), "entry with an attribute");
        std::string extraChild = replaced(extraAttr, {{"<ENTRY X=\"1\">", "<ENTRY><EXTRA A=\"1\"></EXTRA>"}});
        CHECK(!mustParse(extraChild)->playlistEditable(1, why), "entry with another child");
    }

    // --- Strictness ---
    {
        g_context = "strict";
        struct Case { const char *what; Replacements changes; const char *reason; };
        const std::vector<Case> cases = {
            {"other version", {{"VERSION=\"20\"", "VERSION=\"19\""}}, "version \"19\" is not supported"},
            {"no version", {{" VERSION=\"20\"", ""}}, "no VERSION"},
            {"other root", {{"<NML ", "<NMX "}}, "expected NML"},
            {"no declaration", {{"<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\" ?>\n", ""}}, "XML declaration"},
            {"other encoding", {{"UTF-8", "UTF-16"}}, "XML declaration"},
            {"comment", {{"<COLLECTION", "<!-- x --><COLLECTION"}}, "comment"},
            {"CDATA", {{"<SETS", "<![CDATA[x]]><SETS"}}, "comment, CDATA"},
            {"DOCTYPE", {{"<NML", "<!DOCTYPE x><NML"}}, "comment, CDATA"},
            {"instruction", {{"<NML", "<?x y?><NML"}}, "instruction"},
            {"self-closing", {{"<GRID BPM=\"120.000000\"></GRID>", "<GRID BPM=\"120.000000\"/>"}}, "self-closing element \"GRID\""},
            {"text", {{"</ALBUM>", "x</ALBUM>"}}, "unexpected text"},
            {"single quotes", {{"TRACK=\"1\"", "TRACK='1'"}}, "bad attribute in \"ALBUM\""},
            {"no value", {{"TRACK=\"1\"", "TRACK"}}, "bad attribute"},
            {"no space", {{"TRACK=\"1\" ", "TRACK=\"1\""}}, "bad start tag \"ALBUM\""},
            {"attribute twice", {{"TRACK=\"1\"", "TITLE=\"1\""}}, "appears twice"},
            {"raw <", {{"TRACK=\"1\"", "TRACK=\"<\""}}, "unexpected character"},
            {"raw line break", {{"TRACK=\"1\"", "TRACK=\"\n\""}}, "unexpected character"},
            {"unknown entity", {{"&amp;", "&nbsp;"}}, "unknown entity"},
            {"bare &", {{"&amp;", "&"}}, "unknown entity"},
            {"entity 0", {{"&#xA;", "&#x0;"}}, "unknown entity"},
            {"surrogate", {{"&#xA;", "&#xD800;"}}, "unknown entity"},
            {"entity too large", {{"&#xA;", "&#x110000;"}}, "unknown entity"},
            {"empty entity", {{"&#xA;", "&#x;"}}, "unknown entity"},
            {"decimal with letters", {{"&#xA;", "&#1a;"}}, "unknown entity"},
            {"wrong end tag", {{"</ALBUM>", "</ALBUN>"}}, "no matching start tag"},
            {"end tag missing", {{"</ALBUM>", ""}}, "no matching start tag"},
            {"after the end", {{"</NML>\n", "</NML>\n<NML></NML>"}}, "after the end"},
            {"text after the end", {{"</NML>\n", "</NML>\nx"}}, "unexpected text"},
            {"no end", {{"</NML>\n", ""}}, "ends too early"},
            {"collection count", {{"<COLLECTION ENTRIES=\"4\"", "<COLLECTION ENTRIES=\"5\""}}, "COLLECTION says 5 but holds 4"},
            {"no collection count", {{"<COLLECTION ENTRIES=\"4\"", "<COLLECTION"}}, "no ENTRIES"},
            {"count not a number", {{"<COLLECTION ENTRIES=\"4\"", "<COLLECTION ENTRIES=\"-4\""}}, "bad count"},
            {"count empty", {{"<COLLECTION ENTRIES=\"4\"", "<COLLECTION ENTRIES=\"\""}}, "bad count"},
            {"count huge", {{"<COLLECTION ENTRIES=\"4\"", "<COLLECTION ENTRIES=\"99999999999999999999\""}}, "bad count"},
            {"folder count", {{"<SUBNODES COUNT=\"2\"", "<SUBNODES COUNT=\"1\""}}, "says 1 but holds 2"},
            {"playlist count", {{"<PLAYLIST ENTRIES=\"3\"", "<PLAYLIST ENTRIES=\"2\""}}, "says 2 but holds 3"},
            {"two collections", {{"<SETS", "<COLLECTION ENTRIES=\"0\"></COLLECTION>\n<SETS"}}, "more than one COLLECTION"},
            {"two trees", {{"<INDEXING>", "<PLAYLISTS>" + folderXml("$ROOT", 0, "") + "</PLAYLISTS>\n<INDEXING>"}}, "more than one PLAYLISTS"},
            {"other child of the collection", {{"<ENTRY MOD", "<OTHER></OTHER><ENTRY MOD"}}, "unexpected \"OTHER\" in COLLECTION"},
            {"track without location", {{"<LOCATION DIR=\"/:old/:\" FILE=\"04.mp3\" VOLUME=\"C/:\" VOLUMEID=\"12ab34cd\"></LOCATION>\n", ""}}, "no LOCATION"},
            {"track with two locations", {{"<ALBUM", "<LOCATION DIR=\"/:\" FILE=\"f\" VOLUME=\"v\" VOLUMEID=\"v\"></LOCATION><ALBUM"}}, "more than one LOCATION"},
            {"location without file", {{" FILE=\"04.mp3\"", ""}}, "no FILE"},
            {"unknown node", {{"TYPE=\"PLAYLIST\" NAME=\"Empty\"", "TYPE=\"MIX\" NAME=\"Empty\""}}, "unknown playlist type \"MIX\""},
            {"node without a name", {{" NAME=\"Empty\"", ""}}, "no NAME"},
            {"root renamed", {{"$ROOT", "ROOT"}}, "no root"},
            {"root is a playlist", {{"<PLAYLISTS>", "<PLAYLISTS>" + listXml("$ROOT", kUuidNew, {})}}, "no root"},
            {"two roots", {{"</PLAYLISTS>", folderXml("$ROOT", 0, "") + "</PLAYLISTS>"}}, "expected the end of PLAYLISTS"},
            {"stranger in a folder", {{"<NODE TYPE=\"PLAYLIST\" NAME=\"Empty\">", "<X></X><NODE TYPE=\"PLAYLIST\" NAME=\"Empty\">"}}, "unexpected \"X\" in a playlist folder"},
            {"stranger in a playlist", {{"<PLAYLIST ENTRIES=\"3\" TYPE=\"LIST\" UUID=\"" + std::string(kUuidMain) + "\">", "<PLAYLIST ENTRIES=\"3\" TYPE=\"LIST\" UUID=\"" + std::string(kUuidMain) + "\"><X></X>"}}, "unexpected \"X\" in a playlist"},
            {"entry without a key", {{"<PRIMARYKEY TYPE=\"TRACK\" KEY=\"" + std::string(kKey4) + "\"></PRIMARYKEY>", ""}}, "no PRIMARYKEY"},
            {"two keys", {{"</PRIMARYKEY>", "</PRIMARYKEY><PRIMARYKEY TYPE=\"TRACK\" KEY=\"x\"></PRIMARYKEY>"}}, "more than one PRIMARYKEY"},
            {"key missing", {{"<PRIMARYKEY TYPE=\"TRACK\" KEY=", "<PRIMARYKEY TYPE=\"TRACK\" KEX="}}, "no KEY"},
            {"bad UTF-8", {{"\xC5\x99", "\xC5"}}, "not valid UTF-8"},
            {"overlong UTF-8", {{"\xC5\x99", "\xC0\xAF"}}, "not valid UTF-8"},
            {"UTF-8 surrogate", {{"\xC5\x99", "\xED\xA0\x80"}}, "not valid UTF-8"},
            {"noncharacter", {{"\xC5\x99", "\xEF\xBF\xBF"}}, "not valid UTF-8"},
        };
        for (const Case &c : cases) checkRejected(replaced(sample, c.changes), c.reason, c.what);

        checkRejected("", "empty", "empty file");
        checkRejected("x", "XML declaration", "one byte");
        checkRejected(std::string(kHead) + "<PLAYLISTS>" + folderXml("$ROOT", 0, "") + "</PLAYLISTS>\n</NML>\n", "no COLLECTION", "no collection");
        checkRejected(std::string(kHead) + "<COLLECTION ENTRIES=\"0\"></COLLECTION>\n</NML>\n", "no PLAYLISTS", "no playlists");
        std::string nul = sample;
        nul[nul.find("First")] = '\0';
        checkRejected(nul, "unexpected character", "NUL byte");
        std::string deep, deepEnd;
        for (int i = 0; i < 300; i++) { deep += "<X>"; deepEnd += "</X>"; }
        checkRejected(replaced(sample, {{"<SETS", deep + deepEnd + "<SETS"}}), "nested too deep", "deep nesting");
        std::string folders = listXml("x", kUuidNew, {});
        for (int i = 0; i < 300; i++) folders = folderXml("f", 1, folders);
        checkRejected(documentXml("", 0, folderXml("$ROOT", 1, folders)), "nested too deep", "deep folders");
        std::string many = "<X";
        for (int i = 0; i < 100; i++) many += " A" + std::to_string(i) + "=\"\"";
        checkRejected(replaced(sample, {{"<SETS", many + "></X><SETS"}}), "too many attributes", "many attributes");

        std::string err;
        CHECK(!NmlDocument::parse(nullptr, err) && !err.empty(), "no bytes");
        std::atomic<bool> cancel{true};
        CHECK(!NmlDocument::parse(NmlBytes::fromString(sample), err, &cancel) && err == "cancelled", "cancelled");
        cancel = false;
        CHECK(NmlDocument::parse(NmlBytes::fromString(sample), err, &cancel) != nullptr, "not cancelled");
    }

    // --- Damaged input: never a crash, never a read out of bounds ---
    {
        g_context = "truncated";
        size_t accepted = 0;
        for (size_t n = 0; n + 1 < sample.size(); n++) {
            std::string err;
            if (parseText(sample.substr(0, n), err)) accepted++;
            else if (err.empty()) CHECK(false, "no reason when cut at " + std::to_string(n));
        }
        CHECK(accepted == 0, "every cut is refused");
        CHECK(mustParse(sample.substr(0, sample.size() - 1)) != nullptr, "only the last line break may be missing");

        g_context = "damaged";
        std::mt19937 rng(20261210);
        const std::string alphabet = "<>/=\"&;#x0 \n!?-ENTRYNODE\xC5\x99";
        size_t parsed = 0, refused = 0, silent = 0, total = 0;
        for (int round = 0; round < 20000; round++) {
            std::string xml = sample;
            int changes = 1 + (int)(rng() % 3);
            for (int c = 0; c < changes; c++) {
                size_t at = rng() % xml.size();
                switch (rng() % 4) {
                    case 0: xml[at] = alphabet[rng() % alphabet.size()]; break;
                    case 1: xml.erase(at, 1 + rng() % 40); break;
                    case 2: xml.insert(at, xml.substr(rng() % xml.size(), rng() % 60)); break;
                    default: xml[at] = (char)(rng() % 256); break;
                }
                if (xml.empty()) xml = "<";
            }
            std::string err;
            std::unique_ptr<NmlDocument> doc = parseText(xml, err);
            if (doc) {
                parsed++;
                total += exercise(*doc);
            } else {
                refused++;
                if (err.empty()) silent++;
            }
        }
        CHECK(parsed > 0 && refused > 0 && total > 0, "both outcomes occur");
        CHECK(silent == 0, "every refusal has a reason");
    }

    // --- Edits that change nothing ---
    {
        g_context = "no-op";
        auto doc = mustParse(sample);
        NmlEdit nothing;
        CHECK_STR(mustApply(*doc, nothing), sample, "empty edit");
        checkVerified(*doc, nothing, sample);
        NmlEdit same;
        for (size_t i = 0; i < doc->nodes().size(); i++) {
            if (!doc->nodes()[i].folder) same.playlistKeys[doc->nodes()[i].uuid] = doc->playlistKeys((int)i);
        }
        CHECK(same.playlistKeys.size() == 4, "all playlists named");
        CHECK_STR(mustApply(*doc, same), sample, "every playlist as it is");
        checkVerified(*doc, same, sample);
    }

    // --- Edits, byte for byte ---
    {
        g_context = "edit";
        auto doc = mustParse(sample);

        NmlEdit change;
        change.playlistKeys[kUuidMain] = {kKey2, kKey3};
        std::string out = mustApply(*doc, change);
        CHECK_STR(out, replaced(sample, {{listXml("Main", kUuidMain, {kKey1, kRaw2, kKey1}),
                                          listXml("Main", kUuidMain, {kRaw2, kKey3})}}), "playlist changed");
        checkVerified(*doc, change, out);

        NmlEdit clear;
        clear.playlistKeys[kUuidSet] = {};
        clear.playlistKeys[kUuidEmpty] = {kKey1};
        out = mustApply(*doc, clear);
        CHECK(contains(out, listXml("Set 1/2 &amp; more", kUuidSet, {})) && contains(out, listXml("Empty", kUuidEmpty, {kKey1})),
              "one emptied, one filled");
        checkVerified(*doc, clear, out);

        NmlEdit add;
        add.newEntries.push_back(newEntry("05 \"New\".flac"));
        NmlNewEntry bare;
        bare.loc.volume = "Disk";
        bare.loc.volumeId = "Other";
        bare.loc.dir = "/:";
        bare.loc.file = "no.tags.flac";
        add.newEntries.push_back(bare);
        out = mustApply(*doc, add);
        CHECK_STR(out, replaced(sample, {{"<COLLECTION ENTRIES=\"4\"", "<COLLECTION ENTRIES=\"6\""}, {"</COLLECTION>",
            "<ENTRY TITLE=\"Title &quot;x&quot;\" ARTIST=\"Artist\"><LOCATION DIR=\"/:music/:New &amp; &lt;old>/:\" "
            "FILE=\"05 &quot;New&quot;.flac\" VOLUME=\"Disk\" VOLUMEID=\"Disk\"></LOCATION>\n"
            "<ALBUM TITLE=\"Album\"></ALBUM>\n"
            "<MODIFICATION_INFO AUTHOR_TYPE=\"importer\"></MODIFICATION_INFO>\n"
            "<INFO IMPORT_DATE=\"2026/12/10\" FILESIZE=\"1234\"></INFO>\n"
            "</ENTRY>\n"
            "<ENTRY TITLE=\"no.tags\"><LOCATION DIR=\"/:\" FILE=\"no.tags.flac\" VOLUME=\"Disk\" VOLUMEID=\"Other\"></LOCATION>\n"
            "<MODIFICATION_INFO AUTHOR_TYPE=\"importer\"></MODIFICATION_INFO>\n"
            "<INFO></INFO>\n"
            "</ENTRY>\n"
            "</COLLECTION>"}}), "new tracks");
        checkVerified(*doc, add, out);
        auto again = mustParse(out);
        CHECK(again->findEntry(add.newEntries[0].loc.key()) == 4 && !again->entryAnalysed(4), "the new track is found");
        CHECK_STR(again->entryTitle(4), "Title \"x\"", "its title");

        NmlEdit nodes;
        nodes.newNodes.push_back(newNode("p", false, 1, "", "New / list", kUuidNew));
        nodes.newNodes.push_back(newNode("f", true, 1, "", "New & folder", ""));
        nodes.newNodes.push_back(newNode("g", true, -1, "f", "Inner", ""));
        nodes.newNodes.push_back(newNode("q", false, -1, "g", "In it", kUuidNew2));
        nodes.playlistKeys[kUuidNew2] = {kKey1, kKey1, kKey4};
        out = mustApply(*doc, nodes);
        CHECK_STR(out, replaced(sample, {
            {"<SUBNODES COUNT=\"2\">", "<SUBNODES COUNT=\"4\">"},
            {"<NODE TYPE=\"PLAYLIST\" NAME=\"Main\">",
             folderXml("New &amp; folder", 1, folderXml("Inner", 1, listXml("In it", kUuidNew2, {kKey1, kKey1, kKey4}))) +
             "<NODE TYPE=\"PLAYLIST\" NAME=\"Main\">"},
            {"</PLAYLIST>\n</NODE>\n", "</PLAYLIST>\n</NODE>\n" + listXml("New / list", kUuidNew, {})}}),
            "new folders after the folders, new playlists last");
        checkVerified(*doc, nodes, out);

        NmlEdit rootOnly;
        rootOnly.newNodes.push_back(newNode("", true, 0, "", "Empty folder", ""));
        rootOnly.newNodes.push_back(newNode("", true, 2, "", "x", ""));
        rootOnly.newNodes.push_back(newNode("", false, 2, "", "Deep", kUuidNew));
        out = mustApply(*doc, rootOnly);
        CHECK(contains(out, folderXml("Empty folder", 0, "")), "a folder without playlists");
        checkVerified(*doc, rootOnly, out);

        // Into an empty collection.
        auto empty = mustParse(documentXml("", 0, folderXml("$ROOT", 0, "")));
        NmlEdit first;
        first.newEntries.push_back(newEntry("1.flac"));
        first.newNodes.push_back(newNode("a", true, 0, "", "A", ""));
        first.newNodes.push_back(newNode("b", false, 0, "", "B", kUuidNew));
        first.playlistKeys[kUuidNew] = {first.newEntries[0].loc.key()};
        checkVerified(*empty, first, mustApply(*empty, first));

        // Odd names survive a round trip.
        NmlEdit odd;
        NmlNewEntry e = newEntry("tab\there\nline\r'quote' >.flac");
        odd.newEntries.push_back(e);
        odd.newNodes.push_back(newNode("", false, 0, "", "T\xC5\x99i \xF0\x9F\x8E\xB5 <&>\"", kUuidNew));
        odd.playlistKeys[kUuidNew] = {e.loc.key(), kKey2};
        out = mustApply(*doc, odd);
        checkVerified(*doc, odd, out);
        auto oddDoc = mustParse(out);
        CHECK(oddDoc->findEntry(e.loc.key()) == 4, "odd file name found");
        CHECK_STR(oddDoc->nodes()[(size_t)oddDoc->findPlaylist(kUuidNew)].name, "T\xC5\x99i \xF0\x9F\x8E\xB5 <&>\"", "odd playlist name");
    }

    // --- Edits that make no sense ---
    {
        g_context = "refused edit";
        auto doc = mustParse(sample);
        auto withNode = [](const NmlNewNode &n) { NmlEdit e; e.newNodes.push_back(n); return e; };
        auto withEntry = [](const NmlNewEntry &n) { NmlEdit e; e.newEntries.push_back(n); return e; };

        NmlEdit gone;
        gone.playlistKeys[kUuidNew] = {};
        checkNotApplied(*doc, gone, "is gone", "unknown playlist");
        NmlEdit unknown;
        unknown.playlistKeys[kUuidMain] = {kKey1, "Disk/:nope"};
        checkNotApplied(*doc, unknown, "not in the collection", "key without a track");
        NmlEdit unknownNew = withNode(newNode("", false, 0, "", "x", kUuidNew));
        unknownNew.playlistKeys[kUuidNew] = {"Disk/:nope"};
        checkNotApplied(*doc, unknownNew, "not in the collection", "key without a track in a new playlist");

        checkNotApplied(*doc, withNode(newNode("", false, 0, "", "", kUuidNew)), "name", "empty name");
        checkNotApplied(*doc, withNode(newNode("", false, 0, "", "a\\b", kUuidNew)), "name", "backslash");
        checkNotApplied(*doc, withNode(newNode("", false, 0, "", "a\x01", kUuidNew)), "name", "control character");
        checkNotApplied(*doc, withNode(newNode("", false, 0, "", "a\xC5", kUuidNew)), "name", "bad UTF-8");
        checkNotApplied(*doc, withNode(newNode("", false, 0, "", "x", "")), "ID", "playlist without ID");
        checkNotApplied(*doc, withNode(newNode("", false, 0, "", "x", "ABCDEF")), "ID", "bad ID");
        checkNotApplied(*doc, withNode(newNode("", false, 0, "", "x", kUuidMain)), "ID", "ID in use");
        checkNotApplied(*doc, withNode(newNode("", true, 0, "", "x", kUuidNew)), "ID", "folder with an ID");
        checkNotApplied(*doc, withNode(newNode("", false, 4, "", "x", kUuidNew)), "no folder", "parent is a playlist");
        checkNotApplied(*doc, withNode(newNode("", false, 99, "", "x", kUuidNew)), "no folder", "parent does not exist");
        checkNotApplied(*doc, withNode(newNode("", false, -1, "", "x", kUuidNew)), "no folder", "no parent");
        checkNotApplied(*doc, withNode(newNode("", false, -1, "t", "x", kUuidNew)), "no folder", "unknown new parent");
        checkNotApplied(*doc, withNode(newNode("t", true, 0, "t", "x", "")), "no folder", "two parents");
        checkNotApplied(*doc, withNode(newNode("t", true, -1, "t", "x", "")), "contain each other", "its own parent");
        checkNotApplied(*doc, withNode(newNode("", true, 0, "", "[2026]", "")), "already", "folder exists");
        NmlEdit loop = withNode(newNode("a", true, -1, "b", "x", ""));
        loop.newNodes.push_back(newNode("b", true, -1, "a", "y", ""));
        checkNotApplied(*doc, loop, "contain each other", "folders in a ring");
        NmlEdit inList = withNode(newNode("a", false, 0, "", "x", kUuidNew));
        inList.newNodes.push_back(newNode("b", false, -1, "a", "y", kUuidNew2));
        checkNotApplied(*doc, inList, "no folder", "parent is a new playlist");
        NmlEdit twice = withNode(newNode("a", true, 0, "", "x", ""));
        twice.newNodes.push_back(newNode("a", true, 0, "", "y", ""));
        checkNotApplied(*doc, twice, "share an ID", "temporary ID twice");
        NmlEdit sameName = withNode(newNode("a", true, 0, "", "x", ""));
        sameName.newNodes.push_back(newNode("b", true, 0, "", "x", ""));
        checkNotApplied(*doc, sameName, "already", "two new folders with one name");
        NmlEdit sameId = withNode(newNode("", false, 0, "", "x", kUuidNew));
        sameId.newNodes.push_back(newNode("", false, 0, "", "y", kUuidNew));
        checkNotApplied(*doc, sameId, "ID", "two new playlists with one ID");

        NmlNewEntry e = newEntry("a.flac");
        NmlEdit dup = withEntry(e);
        dup.newEntries.push_back(e);
        checkNotApplied(*doc, dup, "already", "new track twice");
        e = newEntry("01 First.flac");
        e.loc.dir = "/:music/:Band [2020] Album/:";
        checkNotApplied(*doc, withEntry(e), "already", "track exists");
        for (const char *dir : {"", "/", "/:music", "music/:", "/music/"}) {
            e = newEntry("a.flac");
            e.loc.dir = dir;
            checkNotApplied(*doc, withEntry(e), "location", std::string("dir ") + dir);
        }
        e = newEntry("");
        checkNotApplied(*doc, withEntry(e), "location", "no file name");
        e = newEntry("a.flac");
        e.loc.volume = "";
        checkNotApplied(*doc, withEntry(e), "location", "no volume");
        e = newEntry("a\xFF.flac");
        checkNotApplied(*doc, withEntry(e), "text", "bad UTF-8 in a file name");
        e = newEntry("a.flac");
        e.title = std::string("a\0b", 3);
        checkNotApplied(*doc, withEntry(e), "text", "NUL in a title");
        for (const char *date : {"2026-12-10", "x", "2026/13/1", "2026/1", "2026/1/1x", "2026/1/1/1"}) {
            e = newEntry("a.flac");
            e.importDate = date;
            checkNotApplied(*doc, withEntry(e), "date", date);
        }
    }

    // --- verifyEdit catches a broken edit ---
    {
        auto doc = mustParse(sample);
        NmlEdit edit;
        edit.newEntries.push_back(newEntry("05.flac"));
        const std::string newKey = edit.newEntries[0].loc.key();
        const std::string newRaw = "Disk/:music/:New &amp; &lt;old>/:05.flac";
        edit.newNodes.push_back(newNode("f", true, 1, "", "New folder", ""));
        edit.newNodes.push_back(newNode("p", false, -1, "f", "New list", kUuidNew));
        edit.playlistKeys[kUuidNew] = {newKey, kKey1};
        edit.playlistKeys[kUuidMain] = {kKey1, kKey2, newKey};
        g_context = "verify";
        const std::string good = mustApply(*doc, edit);
        checkVerified(*doc, edit, good);

        struct Case { const char *what; Replacements changes; const char *reason; };
        const std::vector<Case> cases = {
            // tracks
            {"track changed", {{"TITLE=\"Second\"", "TITLE=\"Sekond\""}}, "a track changed"},
            {"track's cue changed", {{"<GRID BPM=\"120.000000\">", "<GRID BPM=\"121.000000\">"}}, "a track changed"},
            {"track's cue lost", {{"<TEMPO BPM=\"140.000000\" BPM_QUALITY=\"100.000000\"></TEMPO>\n", ""}}, "a track changed"},
            {"track lost", {{"<COLLECTION ENTRIES=\"5\"", "<COLLECTION ENTRIES=\"4\""}, {entryXml(2), ""}}, "4 tracks instead of 5"},
            {"track replaced by a copy", {{entryXml(2), entryXml(1)}}, "a track changed"},
            {"tracks swapped", {{entryXml(1) + entryXml(2), entryXml(2) + entryXml(1)}}, "a track changed"},
            {"track too many", {{"<COLLECTION ENTRIES=\"5\"", "<COLLECTION ENTRIES=\"6\""}, {"</COLLECTION>", replaced(entryXml(2), {{"02 ", "03 "}}) + "</COLLECTION>"}}, "6 tracks instead of 5"},
            {"new track differs", {{"TITLE=\"Title &quot;x&quot;\"", "TITLE=\"Title\""}}, "a new track is not as planned"},
            {"new track elsewhere", {{"DIR=\"/:music/:New ", "DIR=\"/:music/:Old "}}, "a new track is not as planned"},
            {"new track first", {{entryXml(1), ""}, {"</COLLECTION>", entryXml(1) + "</COLLECTION>"}}, "a track changed"},
            // counts
            {"collection count", {{"<COLLECTION ENTRIES=\"5\"", "<COLLECTION ENTRIES=\"4\""}}, "cannot be read: COLLECTION says 4"},
            {"folder count", {{"<SUBNODES COUNT=\"3\">" + std::string("<NODE TYPE=\"FOLDER\" NAME=\"deep\""), "<SUBNODES COUNT=\"2\"><NODE TYPE=\"FOLDER\" NAME=\"deep\""}}, "cannot be read: a playlist folder says 2"},
            {"playlist count", {{"<PLAYLIST ENTRIES=\"2\"", "<PLAYLIST ENTRIES=\"3\""}}, "cannot be read: a playlist says 3"},
            // playlists not named in the edit
            {"other playlist reordered", {{keyXml(kKey4) + keyXml(kKey3), keyXml(kKey3) + keyXml(kKey4)}}, "not to change did: \"Set 1/2"},
            {"other playlist shorter", {{"<PLAYLIST ENTRIES=\"2\" TYPE=\"LIST\" UUID=\"" + std::string(kUuidSet), "<PLAYLIST ENTRIES=\"1\" TYPE=\"LIST\" UUID=\"" + std::string(kUuidSet)}, {keyXml(kKey4), ""}}, "not to change did"},
            {"other playlist has an unknown track", {{keyXml(kKey4), keyXml("Disk/:nope")}}, "not to change did"},
            {"other playlist renamed", {{"NAME=\"Empty\"", "NAME=\"Full\""}}, "\"Empty\" became \"Full\""},
            {"other playlist's ID", {{kUuidEmpty, kUuidNew2}}, "became"},
            {"other playlist became smart", {{listXml("Empty", kUuidEmpty, {}), "<NODE TYPE=\"SMARTLIST\" NAME=\"Empty\"></NODE>\n"}}, "became"},
            {"other playlist lost", {{"<SUBNODES COUNT=\"3\">", "<SUBNODES COUNT=\"2\">"}, {listXml("Empty", kUuidEmpty, {}), ""}}, "became"},
            {"last playlist lost", {{"<SUBNODES COUNT=\"3\">", "<SUBNODES COUNT=\"2\">"}, {listXml("Set 1/2 &amp; more", kUuidSet, {kKey4, kKey3}), ""}}, "a playlist is gone: \"Set 1/2"},
            {"unplanned playlist", {{"<SUBNODES COUNT=\"3\">", "<SUBNODES COUNT=\"4\">"}, {"</SUBNODES>\n</NODE>\n</PLAYLISTS>", listXml("X", kUuidNew2, {}) + "</SUBNODES>\n</NODE>\n</PLAYLISTS>"}}, "unplanned playlist: \"X\""},
            {"playlists swapped", {{listXml("Empty", kUuidEmpty, {}) + listXml("Set 1/2 &amp; more", kUuidSet, {kKey4, kKey3}), listXml("Set 1/2 &amp; more", kUuidSet, {kKey4, kKey3}) + listXml("Empty", kUuidEmpty, {})}}, "became"},
            {"playlist moved", {{"<SUBNODES COUNT=\"3\">", "<SUBNODES COUNT=\"4\">"}, {folderXml("deep", 1, listXml("Deep", kUuidDeep, {kKey3})), folderXml("deep", 0, "")}, {"<NODE TYPE=\"PLAYLIST\" NAME=\"Empty\"", listXml("Deep", kUuidDeep, {kKey3}) + "<NODE TYPE=\"PLAYLIST\" NAME=\"Empty\""}}, "a playlist is gone"},
            // folders
            {"folder renamed", {{"NAME=\"deep\"", "NAME=\"shallow\""}}, "\"deep\" became \"shallow\""},
            {"folder changed", {{"<NODE TYPE=\"FOLDER\" NAME=\"deep\">", "<NODE TYPE=\"FOLDER\" NAME=\"deep\" X=\"1\">"}}, "the folder \"deep\" changed"},
            {"folder lost", {{"<SUBNODES COUNT=\"3\">" + folderXml("deep", 1, listXml("Deep", kUuidDeep, {kKey3})), "<SUBNODES COUNT=\"2\">"}}, "\"deep\" became \"Main\""},
            // what the edit asked for
            {"key order", {{keyXml(kKey1) + keyXml(kRaw2), keyXml(kRaw2) + keyXml(kKey1)}}, "not as planned: \"Main\""},
            {"key dropped", {{"<PLAYLIST ENTRIES=\"3\"", "<PLAYLIST ENTRIES=\"2\""}, {keyXml(kRaw2), ""}}, "not as planned: \"Main\""},
            {"key unknown", {{"NAME=\"Main\"", "NAME=\"Main\""}, {keyXml(newRaw), keyXml("Disk/:nope")}}, "not as planned: \"Main\""},
            {"key of another kind", {{"NAME=\"Main\"", "NAME=\"Main\""}, {"TYPE=\"TRACK\"", "TYPE=\"STEM\""}}, "not as planned: \"Main\""},
            {"changed playlist renamed", {{"NAME=\"Main\"", "NAME=\"Maim\""}}, "\"Main\" became \"Maim\""},
            {"changed playlist's type", {{"UUID=\"" + std::string(kUuidMain) + "\"", "UUID=\"" + std::string(kUuidMain) + "\" X=\"1\""}}, "the playlist \"Main\" changed"},
            {"new playlist renamed", {{"NAME=\"New list\"", "NAME=\"List\""}}, "unplanned playlist: \"List\""},
            {"new playlist's ID", {{kUuidNew, kUuidNew2}}, "unplanned playlist: \"New list\""},
            {"new playlist lost", {{"NAME=\"New folder\"><SUBNODES COUNT=\"1\">", "NAME=\"New folder\"><SUBNODES COUNT=\"0\">"}, {listXml("New list", kUuidNew, {newRaw, kKey1}), ""}}, "a new folder or playlist is missing"},
            {"new playlist shorter", {{"NAME=\"New list\"><PLAYLIST ENTRIES=\"2\"", "NAME=\"New list\"><PLAYLIST ENTRIES=\"1\""}, {keyXml(kKey1), ""}}, "not as planned: \"New list\""},
            {"new folder renamed", {{"NAME=\"New folder\"", "NAME=\"Folder\""}}, "\"Main\" became \"Folder\""},
            // everything else
            {"head", {{"PROGRAM=\"Traktor Pro 4\"", "PROGRAM=\"Traktor Pro 5\""}}, "outside the tracks and playlists"},
            {"sets", {{"QUANT_VAlUE=\"4\"", "QUANT_VAlUE=\"3\""}}, "outside the tracks and playlists"},
            {"sorting", {{"DIRECTION=\"0\"", "DIRECTION=\"1\""}}, "outside the tracks and playlists"},
            {"section lost", {{kSets, ""}}, "outside the tracks and playlists"},
            {"section added", {{"<INDEXING>", "<X></X><INDEXING>"}}, "outside the tracks and playlists"},
            {"collection attribute", {{"<COLLECTION ENTRIES=\"5\"", "<COLLECTION ENTRIES=\"5\" X=\"1\""}}, "outside the tracks and playlists"},
            {"playlists attribute", {{"<PLAYLISTS>", "<PLAYLISTS X=\"1\">"}}, "outside the tracks and playlists"},
            {"last line break", {{"</NML>\n", "</NML>"}}, "outside the tracks and playlists"},
            {"line break at the end", {{"</NML>\n", "</NML>\n\n"}}, "outside the tracks and playlists"},
            {"cut", {{"</INDEXING>\n</NML>\n", ""}}, "cannot be read"},
            {"not applied", {{good, sample}}, "4 tracks instead of 5"},
        };
        for (const Case &c : cases) checkNotVerified(*doc, edit, replaced(good, c.changes), c.reason, c.what);

        // Whatever single byte changes, it is caught: either the file no
        // longer reads or something is not as planned. White space between
        // elements is the only exception, and it means nothing.
        std::mt19937 rng(7);
        size_t missed = 0;
        for (size_t at = 0; at < good.size(); at++) {
            std::string bad = good;
            char c = (char)(32 + rng() % 95);
            if (bad[at] == c || bad[at] == '\n') continue;
            bad[at] = c;
            std::string err;
            if (verifyEdit(*doc, edit, NmlBytes::fromString(bad), accepts, err)) missed++;
        }
        CHECK(missed == 0, "single changed bytes missed: " + std::to_string(missed));

        // Keys without a track that were there before the edit.
        auto dangling = mustParse(documentXml(entryXml(1), 1, folderXml("$ROOT", 1, listXml("A", kUuidMain, {"Disk/:nope"}))));
        NmlEdit nothing;
        checkNotVerified(*dangling, nothing, mustApply(*dangling, nothing), "holds a track that is not in the collection", "key without a track");

        // Read by us, refused by the XML parser.
        std::string loose = replaced(sample, {{"<?xml version=\"1.0\" encoding", "<?xml encoding"}});
        auto looseDoc = mustParse(loose);
        checkNotVerified(*looseDoc, nothing, loose, "not valid XML", "second parser");

        // Large enough for the second parser to get it in several pieces.
        std::string tracks;
        const std::string comment(1000, 'x');
        int count = 0;
        for (; tracks.size() < 9 * 1024 * 1024; count++) {
            tracks += "<ENTRY TITLE=\"" + std::to_string(count) + "\"><LOCATION DIR=\"/:a/:\" FILE=\"" + std::to_string(count) +
                      "\" VOLUME=\"Disk\" VOLUMEID=\"Disk\"></LOCATION>\n<INFO COMMENT=\"" + comment + "\"></INFO>\n</ENTRY>\n";
        }
        auto large = mustParse(documentXml(tracks, count, folderXml("$ROOT", 1, listXml("A", kUuidMain, {"Disk/:a/:0"}))));
        NmlEdit one;
        one.playlistKeys[kUuidMain] = {"Disk/:a/:" + std::to_string(count - 1), "Disk/:a/:0"};
        std::string largeOut = mustApply(*large, one);
        g_pieces.clear();
        checkVerified(*large, one, largeOut);
        CHECK(g_pieces.size() == 4, "three runs of tracks and the rest: " + std::to_string(g_pieces.size()));
        std::string together;
        for (size_t i = 0; i + 1 < g_pieces.size(); i++) {
            const std::string &piece = g_pieces[i];
            CHECK(piece.size() < 5 * 1024 * 1024 && piece.substr(0, 3) == "<x>" && piece.substr(piece.size() - 4) == "</x>", "a run in an element of its own");
            together += piece.substr(3, piece.size() - 7);
        }
        std::string whole = g_pieces.empty() ? "" : g_pieces.back();
        whole.insert(whole.find("</COLLECTION>") - 1, together);
        CHECK(whole == largeOut, "together the whole file");
        for (size_t refused = 0; refused < 4; refused++) {
            size_t asked = 0;
            std::string why;
            CHECK(!verifyEdit(*large, one, NmlBytes::fromString(largeOut), [&](std::string_view) { return asked++ != refused; }, why), "a piece refused");
            CHECK(contains(why, "not valid XML after byte ") && asked == refused + 1, "with the place: " + why);
        }
        checkNotVerified(*large, one, replaced(largeOut, {{"FILE=\"4000\"", "FILE=\"4OOO\""}}), "a track changed", "track in a large collection");

        std::string err;
        CHECK(!verifyEdit(*doc, edit, nullptr, accepts, err) && !err.empty(), "no bytes");
        err.clear();
        CHECK(!verifyEdit(*doc, edit, NmlBytes::fromString(good), nullptr, err) && contains(err, "second parser"), "no second parser, no write");
    }

    // --- IDs ---
    {
        g_context = "ID";
        std::set<std::string> seen;
        for (int i = 0; i < 100; i++) {
            std::string id = newPlaylistUUID();
            CHECK(id.size() == 32 && id.find_first_not_of("0123456789abcdef") == std::string::npos, "32 hex digits");
            seen.insert(id);
        }
        CHECK(seen.size() == 100, "all different");
    }

    // --- Files ---
    {
        g_context = "file";
        jl::MemoryFiles files;
        std::string err;
        CHECK(!NmlBytes::read(files, "/nonexistent/collection.nml", err) && contains(err, "cannot open the collection"), "missing file");
        err.clear();
        CHECK(!NmlBytes::read(files, "/", err) && err == "the collection is not a file", "folder");

        files.addFile("/t/collection.nml", sample);
        auto bytes = NmlBytes::read(files, "/t/collection.nml", err);
        CHECK(bytes && std::string(bytes->data(), bytes->size()) == sample, "file read");

        files.failCall(2, {jl::ErrorKind::Denied, 13, "/t/collection.nml: Permission denied"});
        CHECK(!NmlBytes::read(files, "/t/collection.nml", err), "not allowed");
        CHECK_STR(err, "cannot open the collection: Permission denied", "not allowed");
        files.failCall(2, {jl::ErrorKind::Failed, 5, "/t/collection.nml: Input/output error"});
        CHECK(!NmlBytes::read(files, "/t/collection.nml", err), "a bad disk");
        CHECK_STR(err, "cannot read the collection: Input/output error", "a bad disk");
        files.failCall(3);
        CHECK(!NmlBytes::read(files, "/t/collection.nml", err), "gone after it was read");
        CHECK_STR(err, "the collection changed while it was read", "gone after it was read");

        // Another program saves it while it is read.
        struct Changing final : jl::Files {
            jl::MemoryFiles &real;
            std::function<void()> afterRead;
            explicit Changing(jl::MemoryFiles &f) : real(f) {}
            jl::Result<jl::Bytes> read(const std::string &p, std::uint64_t most) override { auto r = real.read(p, most); afterRead(); return r; }
            jl::Result<jl::Bytes> readRange(const std::string &p, std::uint64_t o, std::size_t n) override { return real.readRange(p, o, n); }
            jl::Status write(const std::string &p, jl::ByteView d, const jl::WriteOptions &o) override { return real.write(p, d, o); }
            jl::Status append(const std::string &p, jl::ByteView d) override { return real.append(p, d); }
            jl::Status writeAt(const std::string &p, std::uint64_t o, jl::ByteView d) override { return real.writeAt(p, o, d); }
            jl::Result<jl::FileInfo> stat(const std::string &p, bool f) override { return real.stat(p, f); }
            jl::Result<std::string> linkTarget(const std::string &p) override { return real.linkTarget(p); }
            jl::Result<std::vector<jl::FolderEntry>> list(const std::string &p) override { return real.list(p); }
            jl::Status makeFolder(const std::string &p, bool a, bool b) override { return real.makeFolder(p, a, b); }
            jl::Status rename(const std::string &a, const std::string &b, bool r) override { return real.rename(a, b, r); }
            jl::Status copy(const std::string &a, const std::string &b) override { return real.copy(a, b); }
            jl::Status remove(const std::string &p) override { return real.remove(p); }
            jl::Status removeTree(const std::string &p) override { return real.removeTree(p); }
            jl::Status setModified(const std::string &p, jl::WallTime t) override { return real.setModified(p, t); }
            jl::Result<std::uint64_t> freeSpace(const std::string &p) override { return real.freeSpace(p); }
            jl::Result<std::string> realPath(const std::string &p) override { return real.realPath(p); }
        } changing(files);
        const std::string path = "/t/collection.nml";
        const std::vector<std::pair<std::string, std::function<void()>>> changes = {
            {"longer", [&] { files.addFile(path, sample + "x"); }},
            {"saved again", [&] { files.setInfo(path, [](jl::FileInfo &i) { i.modified += std::chrono::microseconds(1); }); }},
            {"another file", [&] { files.setInfo(path, [](jl::FileInfo &i) { i.id += 1000; }); }},
        };
        for (const auto &change : changes) {
            files.addFile(path, sample);
            changing.afterRead = change.second;
            CHECK(!NmlBytes::read(changing, path, err), change.first);
            CHECK_STR(err, "the collection changed while it was read", change.first);
        }
        files.setInfo(path, [](jl::FileInfo &i) { i.size = 0x80000000u; });
        CHECK(!NmlBytes::read(files, path, err), "too large");
        CHECK_STR(err, "the collection is too large", "too large");
    }

    printf("TraktorNml tests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures > 0 ? 1 : 0;
}
