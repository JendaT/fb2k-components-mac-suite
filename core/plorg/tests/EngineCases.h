//
//  EngineCases.h
//
//  What tests/fixtures/engine.txt was recorded from: seeded sequences around playlist links, from the user's hands down
//  to Traktor's collection. The World holds foobar2000's playlists, the disks and the settings; an EngineSubject puts
//  the code under test on it. Made-up names only.
//

#pragma once

#include "common/Codec.h"
#include "common/tests/Fakes.h"
#include "plorg/LinkModel.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TraktorNml.h"
#include "plorg/TraktorSync.h"
#include "plorg/tests/FakeDisk.h"
#include "plorg/tests/TreeCases.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

namespace engine_cases {

using tree_cases::hashed;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;
namespace keys = jl::plorg::settings;

inline const std::string kHome = "/home/u", kProfile = "/home/u/profile", kStore = "/home/u/profile/plorg_links.json";
inline const std::string kDocuments = "/home/u/Documents", kShare = "/home/u/Share";
inline const std::string kCollection = "/home/u/Documents/Native Instruments/Traktor 4.1.0/collection.nml";
inline const std::string kSsd = "11111111-2222-3333-4444-555555555555", kStick = "99999999-2222-3333-4444-555555555555";
inline const std::string kStoreLane = "com.foobar2000.plorg.links", kTraktorLane = "com.foobar2000.plorg.traktor";
inline const std::string kBoot = "Boot";

struct Tags {
    std::string artist, title, album, isrc, tidalId;
    double seconds = 200;
};
struct Playlist {
    std::string id, name;  // the GUID in capitals, without braces
    Strings tracks;        // locations; "<location>#subsong=<n>" for a further subsong
    bool locked = false;
};
struct Disk {
    std::string id, name, path;
};

struct World {
    World() {
        executor->makeLane(kStoreLane, jl::Priority::Default);  // so that both can always be run
        executor->makeLane(kTraktorLane, jl::Priority::Default);
        clock->setWall(jl::fromUtc({{2025, 3, 4}, 12, 0, 0}));
        files->setFreeSpace(1 << 30);
    }

    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>(clock, jl::path::Style::Posix);
    std::shared_ptr<plorg_tests::FakeDisk> disk = std::make_shared<plorg_tests::FakeDisk>(*files);
    std::shared_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();

    // foobar2000
    std::vector<Playlist> playlists;
    std::map<std::string, Tags> tags;  // by location; one without is not read yet
    Strings library;                   // locations
    bool withIds = true, libraryReady = true;
    bool refusesEdits = false, refusesPlaylists = false;
    std::function<void(size_t)> edited;  // the subject's; told inside of each change, as foobar2000 does

    // The computer
    std::vector<Disk> disks;
    bool traktorRuns = false;
    int64_t openedAt = 0;              // 0: it can't be told
    std::function<void()> paused;      // while something waits for Traktor
    bool xmlIsFine = true;

    std::string treeText;  // the organizer's tree as it is saved
    std::string log;
    void note(const std::string &line) { log += line + '\n'; }

    std::optional<size_t> find(const std::string &name) const {
        for (size_t i = 0; i < playlists.size(); i++) if (playlists[i].name == name) return i;
        return std::nullopt;
    }
    std::optional<size_t> create(const std::string &name) {
        if (refusesPlaylists) return std::nullopt;
        char id[40];
        std::snprintf(id, sizeof id, "CCCCCCCC-0000-0000-0000-%012d", ++made_);
        playlists.push_back({id, name, {}});
        note("made " + shown(name));
        return playlists.size() - 1;
    }
    bool remove(size_t i, const std::vector<size_t> &rows) {
        if (refusesEdits) return false;
        Strings &all = playlists.at(i).tracks;
        for (size_t n = rows.size(); n-- > 0;) all.erase(all.begin() + static_cast<std::ptrdiff_t>(rows[n]));
        tell(i);
        return true;
    }
    void insert(size_t i, size_t at, const Strings &tracks) {
        Strings &all = playlists.at(i).tracks;
        all.insert(all.begin() + static_cast<std::ptrdiff_t>(at), tracks.begin(), tracks.end());
        tell(i);
    }
    bool reorder(size_t i, const std::vector<size_t> &order) {
        const Strings old = playlists.at(i).tracks;
        for (size_t n = 0; n < order.size(); n++) playlists[i].tracks[n] = old.at(order[n]);
        tell(i);
        return true;
    }
    // Where foobar2000 finds a location on a disk; nothing: the disk is gone.
    std::optional<std::string> nativePath(const std::string &location) const {
        for (const Disk &d : disks) {
            const std::string start = "mac-volume://" + d.id + '/';
            if (location.starts_with(start)) return d.path + '/' + location.substr(start.size());
        }
        return std::nullopt;
    }
    std::string collection() const { return files->textAt(kCollection).value_or(""); }

private:
    void tell(size_t i) { if (edited) edited(i); }
    int made_ = 0;
};

// The World's log is told "changed" and "suggested", what goes to the console as "> ...", what is asked of foobar2000 as
// "undo <playlist>" and "tags <locations>". A pause is a pause of the clock, then a call of World::paused.
// A new one is foobar2000 started anew, with the tree of World::treeText unless that is empty.
struct EngineSubject {
    virtual ~EngineSubject() = default;
    virtual void start() = 0;
    virtual void stop() = 0;
    virtual void settingsChanged() = 0;
    virtual void refreshStatus() = 0;
    virtual std::string status() = 0;  // numbers as "#5"
    virtual jl::plorg::PlaylistLinks &links() = 0;
    virtual std::optional<jl::plorg::LinkInfo> linkOf(const std::string &playlistName) = 0;
    virtual std::optional<std::string> whyNotLinkable(const std::string &playlistName) = 0;

    virtual void playlistReplaced(size_t playlist, const std::vector<std::pair<std::string, std::string>> &tracks) = 0;
    virtual void playlistRenamed(size_t playlist, const std::string &name) = 0;
    virtual void playlistsRemoved() = 0;
    virtual void libraryChanged() = 0;
    virtual void libraryTagsChanged() = 0;
    virtual void libraryReady() = 0;

    virtual void applicationChanged(bool traktor) = 0;  // one was opened or closed
    virtual void diskMounted() = 0;

    virtual void addFolder(const std::string &name) = 0;  // to the top of the tree
};

// --- Traktor's collection ----------------------------------------------------------------------

struct Entry {
    std::string volume, dir, file, artist, title;
};
struct List {
    std::string folder, name, id;
    std::vector<size_t> entries;
    bool smart = false;
    std::string strange;  // the key of a track that isn't there
};

inline std::string collectionText(const std::vector<Entry> &entries, const std::vector<List> &lists) {
    std::ostringstream xml;
    xml << "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"no\" ?>\n<NML VERSION=\"20\"><HEAD COMPANY=\"x\"></HEAD>\n"
        << "<COLLECTION ENTRIES=\"" << entries.size() << "\">";
    for (const Entry &e : entries) {
        xml << "<ENTRY TITLE=\"" << e.title << "\" ARTIST=\"" << e.artist << "\"><LOCATION DIR=\"" << e.dir << "\" FILE=\"" << e.file
            << "\" VOLUME=\"" << e.volume << "\" VOLUMEID=\"" << e.volume << "\"></LOCATION>\n</ENTRY>\n";
    }
    xml << "</COLLECTION>\n<PLAYLISTS><NODE TYPE=\"FOLDER\" NAME=\"$ROOT\">";
    std::map<std::string, std::vector<const List *>> folders;
    for (const List &l : lists) folders[l.folder].push_back(&l);
    size_t top = 0;
    for (const auto &[name, inside] : folders) top += name.empty() ? inside.size() : 1;
    xml << "<SUBNODES COUNT=\"" << top << "\">\n";
    for (const auto &[name, inside] : folders) {
        if (!name.empty()) xml << "<NODE TYPE=\"FOLDER\" NAME=\"" << name << "\"><SUBNODES COUNT=\"" << inside.size() << "\">\n";
        for (const List *l : inside) {
            const char *type = l->smart ? "SMARTLIST" : "PLAYLIST";
            Strings all;
            for (const size_t i : l->entries) all.push_back(entries[i].volume + entries[i].dir + entries[i].file);
            if (!l->strange.empty()) all.push_back(l->strange);
            xml << "<NODE TYPE=\"" << type << "\" NAME=\"" << l->name << "\"><" << type << " ENTRIES=\"" << all.size() << "\" TYPE=\"LIST\" UUID=\"" << l->id << "\">";
            for (const std::string &k : all) xml << "<ENTRY><PRIMARYKEY TYPE=\"TRACK\" KEY=\"" << k << "\"></PRIMARYKEY>\n</ENTRY>\n";
            xml << "</" << type << ">\n</NODE>\n";
        }
        if (!name.empty()) xml << "</SUBNODES>\n</NODE>\n";
    }
    xml << "</SUBNODES>\n</NODE>\n</PLAYLISTS>\n</NML>\n";
    return xml.str();
}

inline std::unique_ptr<jl::plorg::NmlDocument> parsed(const std::string &text) {
    std::string err;
    return jl::plorg::NmlDocument::parse(jl::plorg::NmlBytes::fromString(text), err);
}

// As if Traktor had changed the entries of its nth playlist. Nothing if there is none.
inline std::optional<std::string> withKeys(const std::string &text, size_t n, const std::function<Strings(const Strings &)> &change) {
    const auto doc = parsed(text);
    if (!doc) return std::nullopt;
    std::vector<int> all;
    for (size_t i = 0; i < doc->nodes().size(); i++) {
        std::string why;
        if (!doc->nodes()[i].folder && doc->playlistEditable(static_cast<int>(i), why)) all.push_back(static_cast<int>(i));
    }
    if (all.empty()) return std::nullopt;
    const int node = all[n % all.size()];
    jl::plorg::NmlEdit edit;
    edit.playlistKeys[doc->nodes()[static_cast<size_t>(node)].uuid] = change(doc->playlistKeys(node));
    std::string out, err;
    if (!jl::plorg::applyEdit(*doc, edit, out, err)) return std::nullopt;
    return out;
}

// --- What is where -------------------------------------------------------------------------------

inline const Strings &usualTracks() {
    static const Strings all = {
        "file:///home/u/Share/A/one.mp3", "file:///home/u/Share/A/two.mp3", "file:///home/u/Share/B/three.mp3", "file:///home/u/Share/B/four.flac",
        "file:///home/u/Share/C/r\xC5\x99.mp3", "file:///home/u/Music/five.mp3", "mac-volume://" + kSsd + "/A/six.mp3",
        "mac-volume://" + kStick + "/seven.mp3", "tidal://track/801", "tidal://track/802", "tidal://track/803",
        "http://radio.example/live", "file:///home/u/Share/B/four.flac#subsong=2", "file:///home/u/Share/C/new.mp3", "file:///home/u/Share/C/gone.mp3",
    };
    return all;
}

inline void furnish(Random &r, World &w) {
    w.tags = {
        {usualTracks()[0], {"Art", "One", "Al", "", "801"}}, {usualTracks()[1], {"Art", "Two", "", "ISRC2", ""}},
        {usualTracks()[2], {"Bee; Cee", "Three", "", "", ""}}, {usualTracks()[3], {"", "", "", "", ""}},
        {usualTracks()[4], {"Dee", "\xC5\x98", "", "", ""}}, {usualTracks()[5], {"Eff", "Five <&\">", "", "", ""}},
        {usualTracks()[6], {"Gee", "Six", "", "", ""}}, {"tidal://track/801", {"Art", "One", "", "", "801"}},
        {"tidal://track/802", {"Art", "Two", "", "ISRC2", "802"}}, {"tidal://track/803", {"Bee", "Three", "", "", "803"}},
        {usualTracks()[13], {"New", "New \x01 one", "", "", ""}}, {usualTracks()[14], {"Gone", "Gone", "", "", ""}},
    };
    for (size_t i = 0; i < 8; i++) if (!r.oneIn(8)) w.library.push_back(usualTracks()[i]);
    if (r.oneIn(3)) w.library.push_back("tidal://track/803");

    for (const char *file : {"A/one.mp3", "A/two.mp3", "B/three.mp3", "B/four.flac", "C/r\xC5\x99.mp3", "C/new.mp3"}) {
        w.files->addFile(kShare + '/' + file, std::string(3000, 'x'));
        if (!r.oneIn(5)) w.files->addFile(std::string("/Volumes/SSD/music/") + file, std::string(5000, 'x'));
    }
    w.files->addFile("/home/u/Music/five.mp3", "x");
    w.files->addFile("/Volumes/SSD/A/six.mp3", "x");
    w.files->addFolder(kProfile);
    w.files->addFolder("/home/u/Library/Application Support");

    if (!r.oneIn(4)) w.disks.push_back({kSsd, r.oneIn(4) ? "SSD new" : "SSD", "/Volumes/SSD"});
    if (r.oneIn(3)) w.disks.push_back({kStick, "Stick", "/Volumes/Stick"});

    const std::vector<Entry> entries = {
        {"SSD", "/:music/:A/:", "one.mp3", "Art", "One"}, {"SSD", "/:music/:A/:", "two.mp3", "Art", "Two"}, {"Old", "/:B/:", "three.mp3", "Bee", "Three"},
        {"SSD", "/:music/:B/:", "four.flac", "", ""}, {kBoot, "/:home/:u/:Music/:", "five.mp3", "Eff", "Five"}, {"Far", "/:", "far.mp3", "Far", "Away"},
        {"Old", "/:A/:", "one.mp3", "Art", "One"}, {"SSD", "/:music/:C/:", "gone.mp3", "Gone", "Gone"},
    };
    std::vector<List> lists = {
        {"", "Warm up", "00000000000000000000000000000001", {0, 1, 2}}, {"Sets", "Night", "00000000000000000000000000000002", {4, 0, 3, 5}},
        {"Sets", "Night", "00000000000000000000000000000003", {}}, {"", "Clever", "00000000000000000000000000000004", {}, true},
        {"", "Twice", "00000000000000000000000000000006", {1, 1, 7}},
    };
    if (r.oneIn(10)) lists.push_back({"Old ones", "Strange", "00000000000000000000000000000005", {1}, false, "Nowhere/:x.mp3"});
    if (r.oneIn(2)) lists.push_back({"", "_LOOPS", "00000000000000000000000000000007", {}});
    if (!r.oneIn(20)) w.files->addFile(kCollection, collectionText(entries, lists));
    if (r.oneIn(4)) w.files->addFile("/home/u/Documents/Native Instruments/Traktor 3.9.0/collection.nml", collectionText(entries, {}));

    const Strings names = {"Party", "Slow", "TIDAL \xC2\xBB Mix", "Sets \xC2\xBB Night"};
    for (size_t i = 0; i < names.size(); i++) {
        Playlist p{"AAAAAAAA-0000-0000-0000-00000000000" + std::to_string(i), names[i], {}};
        const size_t count = r.below(7);
        for (size_t n = 0; n < count; n++) p.tracks.push_back(r.of(usualTracks()));
        w.playlists.push_back(p);
    }

    jl::SettingsStore &s = *w.settings;
    s.setBool(keys::kPathEncodedNames, true);
    s.setBool(keys::kTraktorEnabled, !r.oneIn(20));
    s.setBool(keys::kTraktorWrite, !r.oneIn(12));
    if (r.oneIn(3)) s.setBool(keys::kTraktorSuggest, false);
    if (r.oneIn(3)) s.setString(keys::kTraktorCollection, "~/Documents/Native Instruments/Traktor 4.1.0//collection.nml");
    if (r.oneIn(3)) s.setString("jl.playlist.kinds", "BBBBBBBB-0000-0000-0000-000000000000 radio:tidal\nAAAAAAAA-0000-0000-0000-000000000009 linked:traktor\n");
    if (r.oneIn(3)) w.files->addLink(kHome + "/Link", r.oneIn(2) ? kShare : "Share/");
    s.setString(keys::kMirrorShareFolder, r.oneIn(3) ? "~/Link" : "~/Share/");
    if (!r.oneIn(4)) {
        s.setBool(keys::kMirrorEnabled, true);
        s.setString(keys::kMirrorVolumeUUID, kSsd);
        s.setString(keys::kMirrorVolumeName, "SSD");
        s.setString(keys::kMirrorSubfolder, r.oneIn(10) ? "../x" : "music");
    }
    if (r.oneIn(3)) {
        std::vector<jl::plorg::FolderRule> rules = {{"SSD", "music", kShare, kSsd, true}, {"Old", "", kShare, "", false}, {kBoot, "", "/", "", r.oneIn(2)}};
        s.setString(keys::kTraktorRules, r.oneIn(8) ? "not JSON" : jl::plorg::rulesToJSON(rules));
    }
    if (r.oneIn(10)) w.traktorRuns = true;
    w.openedAt = r.oneIn(3) ? 0 : 1741089000;
    if (r.oneIn(15)) w.libraryReady = false;
    if (r.oneIn(40)) w.withIds = false;
}

// Ids made at random are told apart by the order they come in.
inline std::string masked(const std::string &log) {
    std::string out;
    std::map<std::string, size_t> seen;
    const auto hex = [](char c) { return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'); };
    for (size_t i = 0; i < log.size();) {
        size_t n = 0;
        const bool starts = i == 0 || !hex(log[i - 1]);
        while (starts && i + n < log.size() && (hex(log[i + n]) || log[i + n] == '-')) n++;
        const std::string word = log.substr(i, n);
        const auto dashes = std::count(word.begin(), word.end(), '-');
        if ((n == 36 && dashes == 4) || (n == 32 && dashes == 0)) out += "<" + std::to_string(seen.emplace(word, seen.size()).first->second) + '>';
        else out += n ? word : log.substr(i, 1);
        i += std::max<size_t>(n, 1);
    }
    return out;
}

// --- A sequence -------------------------------------------------------------------------------------

class Run {
public:
    Run(uint32_t seed, World &world, const std::function<std::unique_ptr<EngineSubject>()> &make) : r(seed), w(world), make(make) {
        furnish(r, w);
        s = make();
    }

    std::string all() {
        s->addFolder("Sets");
        s->addFolder("Radio \xC2\xBB one");
        if (r.oneIn(25)) w.files->addFile(kStore, r.oneIn(2) ? "{\"version\":1," : "{\"version\":1,\"profile\":\"/other\",\"links\":[]}");
        look("before");
        s->start();
        look("start");
        if (!r.oneIn(6)) {
            loadTree();
            settle();
            look("tree");
        }
        const size_t steps = 12 + r.below(30), restart = r.oneIn(2) ? steps / 2 : steps;
        for (size_t i = 0; i < steps; i++) {
            if (i == restart) startAnew();
            const std::string what = step();
            look(what);
            if (r.oneIn(3)) {
                settle();
                look("later");
            }
        }
        settle();
        look("settled");
        s->stop();
        look("stopped");
        settle();
        look("end");
        return masked(w.log);
    }

private:
    using Info = jl::plorg::LinkInfo;

    void startAnew() {
        s->stop();
        settle();
        look("quit");
        s.reset();
        const std::string text = w.files->textAt(kStore).value_or("");
        const bool crashed = r.oneIn(2) && !text.empty();
        if (crashed) w.files->addFile(kStore, jl::text::replaceAll(text, "\"sessionRunning\":false", "\"sessionRunning\":true"));
        w.edited = nullptr;
        if (r.oneIn(2)) editPlaylist();
        s = make();
        s->start();
        look(crashed ? "start after a crash" : "start again");
    }

    void settle() {
        w.executor->runAll();
        w.executor->advance(jl::Millis(31000));
        w.executor->runAll();
    }

    Info someLink() {
        const std::vector<Info> links = s->links().links();
        return links.empty() ? Info() : links[r.below(links.size())];
    }
    std::string somePlaylist() { return r.oneIn(15) ? "No such" : r.of(w.playlists).name; }

    void loadTree() {
        s->links().loadRemote([this](std::shared_ptr<const jl::plorg::RemoteNode> root, const std::optional<std::string> &why) {
            said("tree", why);
            if (root) tree = root;
            if (root) describe(*root, 0);
        });
    }

    // A playlist of the last tree, or a folder now and then.
    jl::plorg::RemoteNode someRemote() {
        std::vector<const jl::plorg::RemoteNode *> found;
        const bool any = r.oneIn(8);
        const std::function<void(const jl::plorg::RemoteNode &)> gather = [&](const jl::plorg::RemoteNode &n) {
            if (any || !(n.isFolder || n.problem)) found.push_back(&n);
            for (const auto &c : n.children) gather(c);
        };
        if (tree) gather(*tree);
        return found.empty() ? jl::plorg::RemoteNode() : *found[r.below(found.size())];
    }
    jl::plorg::LinkStart someStart() {
        static const std::vector<jl::plorg::LinkStart> kAll = {jl::plorg::LinkStart::Both, jl::plorg::LinkStart::Remote, jl::plorg::LinkStart::Foobar};
        return r.of(kAll);
    }
    void said(const std::string &what, const std::optional<std::string> &why) { w.note(what + ": " + (why ? shown(*why) : "-")); }

    std::string step() {
        using namespace jl::plorg;
        const size_t kind = r.below(40);
        switch (kind) {
            case 0: case 1: {
                loadTree();
                if (!r.oneIn(4)) w.executor->runAll();
                return "load tree";
            }
            case 2: case 3: case 4: {
                const std::string name = somePlaylist();
                const RemoteNode remote = someRemote();
                const LinkStart start = someStart();
                said("link " + name, s->links().link(name, remote, start));
                return "link";
            }
            case 5: {
                static const Strings kNames = {"Fresh", "Night", " ", "a\\b", "\xC5\x98" "e"}, kFolders = {"Sets", "Not there", ""};
                const std::string name = somePlaylist(), fresh = r.of(kNames);
                Strings folder;
                if (r.oneIn(2)) folder.push_back(r.of(kFolders));
                if (!folder.empty() && r.oneIn(3)) folder.push_back("Deeper");
                said("link to new " + fresh, s->links().linkToNew(name, fresh, folder));
                return "link to new";
            }
            case 6: {
                const Info link = someLink();
                const RemoteNode remote = someRemote();
                const LinkStart start = someStart();
                said("relink", s->links().relink(link.id, remote, start));
                return "relink";
            }
            case 7:
                s->links().unlink(someLink().id);
                return "unlink";
            case 8: case 9: {
                const RemoteNode remote = someRemote();
                static const std::vector<Strings> kFolders = {{}, {"Sets"}, {"Not there"}};
                const Strings folder = r.of(kFolders);
                const bool linked = r.oneIn(2);
                s->links().import(remote, folder, linked, [this](const std::optional<std::string> &name, const std::string &message) {
                    w.note("imported " + (name ? shown(*name) : "-") + ' ' + shown(message));
                });
                return "import";
            }
            case 10: case 11: case 12: case 13: {
                if (held.empty() || !r.oneIn(4)) held = s->links().reviews();  // else old ones
                std::vector<LinkChoice> choices;
                for (const LinkReviewPtr &review : held) {
                    if (r.oneIn(5)) continue;
                    LinkChoice choice{review, review->suggestedMode, LinkOrder::Auto};
                    if (r.oneIn(4)) choice.mode = static_cast<LinkMode>(r.below(3));
                    if (r.oneIn(4)) choice.order = static_cast<LinkOrder>(r.below(3));
                    choices.push_back(choice);
                }
                apply(choices);
                return "apply " + std::to_string(choices.size());
            }
            case 14: {
                const auto reviews = s->links().reviews();
                s->links().skip(reviews.empty() || r.oneIn(8) ? someLink().id : reviews.front()->linkId);
                return "skip";
            }
            case 34: case 35: return editPlaylist();
            case 36: case 37: case 38: {
                std::vector<LinkChoice> choices;
                for (const LinkReviewPtr &review : s->links().reviews()) choices.push_back({review, static_cast<LinkMode>(r.below(3)), static_cast<LinkOrder>(r.below(3))});
                apply(choices);
                return "apply all";
            }
            case 15: s->links().checkNow(); return "check";
            case 16: case 17: case 18: return editPlaylist();
            case 19: {
                const size_t i = r.below(w.playlists.size());
                if (r.oneIn(2)) {
                    const std::string name = w.playlists[i].name + '+';
                    w.playlists[i].name = name;
                    s->playlistRenamed(i, name);
                    return "rename";
                }
                if (w.playlists[i].tracks.empty()) return "nothing to replace";
                const size_t row = r.below(w.playlists[i].tracks.size());
                const std::string before = w.playlists[i].tracks[row], after = r.of(usualTracks());
                w.playlists[i].tracks[row] = after;
                s->playlistReplaced(i, {{before, after}});
                return "replace";
            }
            case 20:
                if (r.oneIn(3) && w.playlists.size() > 2) {
                    w.playlists.erase(w.playlists.begin() + static_cast<std::ptrdiff_t>(r.below(w.playlists.size())));
                    s->playlistsRemoved();
                    return "playlist gone";
                }
                w.playlists[r.below(w.playlists.size())].locked = r.oneIn(2);
                return "lock";
            case 21: case 22: return changeCollection();
            case 23: case 24: {
                const bool traktor = !r.oneIn(8);
                w.traktorRuns = traktor && !w.traktorRuns;
                if (w.traktorRuns) w.openedAt = r.oneIn(4) ? 0 : static_cast<int64_t>(jl::unixSeconds(w.clock->wall()));
                if (!w.traktorRuns && r.oneIn(2)) {
                    const std::string whole = w.collection();
                    if (!whole.empty()) {
                        // Traktor writes for a while after its window is gone.
                        w.files->addFile(kCollection, whole.substr(0, whole.size() / 2));
                        auto left = std::make_shared<int>(static_cast<int>(1 + r.below(6)));
                        w.paused = [this, whole, left] { if (--*left == 0) w.files->addFile(kCollection, whole); };
                    }
                }
                s->applicationChanged(traktor);
                return w.traktorRuns ? "Traktor runs" : "Traktor doesn't run";
            }
            case 25: return changeSettings();
            case 26: {
                if (r.oneIn(2) && !w.disks.empty()) {
                    w.disks.pop_back();
                    return "disk gone";
                }
                w.disks = {{kSsd, "SSD", "/Volumes/SSD"}, {kStick, "Stick", "/Volumes/Stick"}};
                s->diskMounted();
                return "disk mounted";
            }
            case 27:
                switch (r.below(4)) {
                    case 0: s->libraryTagsChanged(); return "tags changed";
                    case 1: w.libraryReady = true; s->libraryReady(); return "library ready";
                    default: w.library.push_back(r.of(usualTracks())); s->libraryChanged(); return "library changed";
                }
            case 28:
                s->refreshStatus();
                if (r.oneIn(2)) {
                    s->links().suggestRules([this](const std::vector<FolderRule> &rules, const std::optional<std::string> &why) {
                        said("rules " + rulesToJSON(rules), why);
                    });
                }
                return "status";
            case 29:
                switch (r.below(6)) {
                    case 4: w.files->setFreeSpace(r.oneIn(2) ? 1000 : 1 << 30); return "space";
                    case 0: w.refusesEdits = !w.refusesEdits; return "edits";
                    case 1: w.refusesPlaylists = !w.refusesPlaylists; return "playlists";
                    case 2: w.xmlIsFine = !w.xmlIsFine; return "XML";
                    case 3: w.files->failCall(static_cast<int>(1 + r.below(40))); return "a call fails";
                    default: w.files->setUnreachable(r.oneIn(2) ? kShare + "/A/one.mp3" : "/Volumes/SSD/music/A/two.mp3", true); return "unreadable";
                }
            case 30: w.executor->runMain(); return "main";
            case 31: w.executor->runLane(r.oneIn(2) ? kStoreLane : kTraktorLane); return "lane";
            case 32: w.executor->advance(jl::Millis(r.oneIn(2) ? 1500 : 31000)); return "time";
            default: settle(); return "settle";
        }
    }

    void apply(const std::vector<jl::plorg::LinkChoice> &choices) {
        s->links().apply(choices, [this](const std::vector<jl::plorg::LinkResult> &results) {
            std::string line = "applied";
            for (const auto &x : results) line += ' ' + x.linkId + ' ' + std::to_string(static_cast<int>(x.outcome)) + ' ' + shown(x.message);
            w.note(line);
        });
    }

    std::string editPlaylist() {
        const size_t i = r.below(w.playlists.size());
        const size_t count = w.playlists[i].tracks.size();
        switch (count == 0 ? 0 : r.below(4)) {
            case 0: case 1: {
                const size_t at = r.below(count + 1);
                w.playlists[i].tracks.insert(w.playlists[i].tracks.begin() + static_cast<std::ptrdiff_t>(at), r.of(usualTracks()));
                break;
            }
            case 2: w.playlists[i].tracks.erase(w.playlists[i].tracks.begin() + static_cast<std::ptrdiff_t>(r.below(count))); break;
            default: std::reverse(w.playlists[i].tracks.begin(), w.playlists[i].tracks.end()); break;
        }
        if (w.edited) w.edited(i);
        return "edit";
    }

    std::string changeCollection() {
        const std::string now = w.collection();
        before.push_back(now);
        if (r.oneIn(4)) {
            const std::string old = before[r.below(before.size())];
            if (!old.empty()) w.files->addFile(kCollection, old);
            return "Traktor's old file";
        }
        if (r.oneIn(30)) {
            w.files->addFile(kCollection, "<NML");
            return "broken collection";
        }
        const size_t which = r.below(8), how = r.below(3), key = r.below(4);
        const auto text = withKeys(now, which, [&](const Strings &all) {
            static const Strings kKeys = {"SSD/:music/:A/:one.mp3", "Old/:B/:three.mp3", "Boot/:home/:u/:Music/:five.mp3", "Far/:far.mp3"};
            Strings out = all;
            if (how == 0 && !out.empty()) out.pop_back();
            else if (how == 1) std::reverse(out.begin(), out.end());
            else out.push_back(kKeys[key]);
            return out;
        });
        if (text) w.files->addFile(kCollection, *text);
        return "Traktor's change";
    }

    std::string changeSettings() {
        jl::SettingsStore &store = *w.settings;
        switch (r.below(8)) {
            case 0: case 1: store.setBool(keys::kTraktorEnabled, !store.getBool(keys::kTraktorEnabled, false)); break;
            case 2: store.setBool(keys::kTraktorWrite, !store.getBool(keys::kTraktorWrite, false)); break;
            case 3: store.setString(keys::kTraktorRules, ""); break;
            case 4: store.setString(keys::kTraktorCollection, r.oneIn(4) ? "/nowhere/collection.nml" : ""); break;
            case 5: {
                const auto rules = s->links().savedRules();
                w.note("saved " + (rules ? std::to_string(rules->size()) : std::string("none")));
                s->links().saveRules({{"SSD", "music", kShare, kSsd, true}, {"Old", "", kShare, "", false}});
                return "save rules";
            }
            default: store.setBool(keys::kTraktorSuggest, r.oneIn(2)); break;
        }
        s->settingsChanged();
        return "settings";
    }

    void describe(const jl::plorg::RemoteNode &n, size_t depth) {
        std::string path;
        for (const std::string &p : n.path) path += p + '/';
        w.note(std::string(depth, ' ') + (n.isFolder ? "[" + n.name + ']' : n.name) + ' ' + path + ' ' + n.remoteId + ' ' + std::to_string(n.trackCount) +
               (n.problem ? " " + *n.problem : ""));
        for (const auto &c : n.children) describe(c, depth + 1);
    }

    // Tells what can be seen from outside; files and longer things only when they have changed.
    void look(const std::string &what) {
        using namespace jl::plorg;
        w.note("== " + what + " | " + (s->links().active() ? "active " : "off ") + shown(s->links().problem().value_or("-")) + " | " + s->status());
        std::ostringstream now;
        const auto lines = [&](const LinkLines &all) {
            for (const LinkLine &l : *all) now << "    " << static_cast<int>(l.kind) << (l.inFoobar ? " here " : " there ") << l.text << " | " << l.reason << '\n';
        };
        for (const Info &l : s->links().links()) {
            now << l.id << ' ' << l.playlistId << ' ' << l.playlistName << " -> " << l.remoteId << ' ' << l.remotePath << " (" << l.remoteName << ") "
                << static_cast<int>(l.state) << ' ' << l.sentence << '\n';
            lines(s->links().waitingLines(l.id));
        }
        for (const LinkReviewPtr &v : s->links().reviews()) {
            now << "review " << v->linkId << ' ' << v->remoteName << ' ' << static_cast<int>(v->suggestedMode);
            for (const std::string &n : v->notes) now << " / " << n;
            const LinkPreview p = v->preview(v->suggestedMode, LinkOrder::Auto);
            now << "\n    " << p.summary << (p.orderConflict ? " conflict" : "") << ' ' << p.removalWarning.value_or("") << ' ' << v->fingerprint << '\n';
            lines(p.lines);
        }
        for (const Playlist &p : w.playlists) {
            const auto why = s->whyNotLinkable(p.name);
            const auto link = s->linkOf(p.name);
            now << p.name << ": " << why.value_or("-") << ' ' << (link ? link->id : "-");
            for (const std::string &t : p.tracks) now << "\n    " << t;
            now << '\n';
        }
        now << w.settings->getString("jl.playlist.kinds", "") << w.treeText;
        tell(now.str(), seenState);
        tell(w.files->textAt(kStore).value_or("no links file") + '\n', seenStore);
        // Its text is long, and all but the edits is known.
        const std::string text = w.collection();
        if (text != seenText) {
            seenText = text;
            tell("collection " + hashed(masked(text)) + '\n', seenCollection);
        }
        std::string backups;
        for (const std::string &p : w.files->paths()) if (p.find("foo_jl_plorg") != std::string::npos || p.ends_with(".tmp") || p.find(".bad") != std::string::npos) backups += p + '\n';
        tell(backups, seenBackups);
    }
    void tell(const std::string &now, std::string &seen) {
        if (now != seen) w.log += now;
        seen = now;
    }

    Random r;
    World &w;
    const std::function<std::unique_ptr<EngineSubject>()> make;
    std::unique_ptr<EngineSubject> s;
    std::shared_ptr<const jl::plorg::RemoteNode> tree;
    std::vector<jl::plorg::LinkReviewPtr> held;
    Strings before;
    std::string seenState, seenStore, seenText, seenCollection, seenBackups;
};

inline std::string run(uint32_t seed, World &w, const std::function<std::unique_ptr<EngineSubject>()> &make) {
    return Run(seed, w, make).all();
}

const uint32_t kSeeds = 1500;

} // namespace engine_cases
