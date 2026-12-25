//
//  OrganizerCases.h
//
//  What tests/fixtures/organizer.txt was recorded from: what a user does with the organizer's panel, on seeded trees,
//  playlists and files. An OrganizerSubject takes and gives plain values and writes down in the World what it did.
//

#pragma once

#include "plorg/tests/TreeCases.h"

#include <algorithm>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <optional>
#include <set>
#include <stdexcept>
#include <string>
#include <utility>
#include <vector>

namespace organizer_cases {

using tree_cases::Forest;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Spec;
using tree_cases::Strings;

struct Playlist {
    std::string name;
    Strings tracks;
};

// "Store share tracks through the link", for one folder.
inline std::string throughLink(const std::string &path) {
    static const std::string kShare = "/library/nas/";
    return path.starts_with(kShare) ? "/link/" + path.substr(kShare.size()) : path;
}

struct Link {
    int state = 0;                          // not checked, in sync, suggested, waiting, broken
    std::string remote, path, sentence;
};

// foobar2000, the disk and the other services, and a record of what was done with them.
struct World {
    std::vector<Playlist> playlists;
    std::optional<size_t> active, playing;
    std::map<std::string, std::string> files;   // "~/..."
    std::set<std::string> tracks;               // the music files that are there
    bool encoding = true, showIcons = true;
    bool findThrows = false, createThrows = false, createRefuses = false, countThrows = false;

    bool traktor = false, linksActive = true;
    std::string linkProblem, whyNotLinkable;
    std::map<std::string, Link> links;          // by foobar2000's name
    std::map<std::string, int> roles;           // 1 Browser, 2 Now Playing

    int answer = 0;                             // to the next questions: the button
    bool checkContents = false, checkKeep = false;
    std::string log;

    void note(std::string line) {
        // The rest is the system's text for a file that isn't UTF-8.
        const size_t error = line.find("known bad playlists list, not adding ");
        if (error != std::string::npos) line.resize(std::min(line.size(), error + 73));
        log += line + '\n';
    }
    void asked(const std::string &title, const std::string &message, Strings buttons, bool warning, const Strings &boxes = {}) {
        if (buttons.empty()) buttons = {"OK"};
        // An alert on the Mac drops the spaces that start a line.
        std::string text;
        for (const char c : message) {
            if (c != ' ' || !text.ends_with('\n')) text += c;
        }
        note("ask " + shown(title) + ' ' + shown(text) + ' ' + shown(buttons) + (warning ? " !" : " i") + ' ' + shown(boxes));
    }

    // What foobar2000 does.
    std::optional<size_t> find(const std::string &name) const {
        if (findThrows) throw std::runtime_error("find");
        for (size_t i = 0; i < playlists.size(); i++) {
            if (playlists[i].name == name) return i;
        }
        return std::nullopt;
    }
    std::optional<size_t> create(const std::string &name) {
        note("create " + shown(name));
        if (createThrows) throw std::runtime_error("create");
        if (createRefuses) return std::nullopt;
        playlists.push_back({name, {}});
        return playlists.size() - 1;
    }
    void remove(size_t index) {
        note("remove " + std::to_string(index));
        if (index < playlists.size()) playlists.erase(playlists.begin() + static_cast<std::ptrdiff_t>(index));
    }
    bool rename(size_t index, const std::string &name) {
        note("rename " + std::to_string(index) + ' ' + shown(name));
        if (index >= playlists.size()) return false;
        playlists[index].name = name;
        return true;
    }
    void activate(size_t index) {
        note("activate " + std::to_string(index));
        active = index;
    }
    size_t count(size_t index) const {
        if (countThrows) throw std::runtime_error("count");
        return playlists.at(index).tracks.size();
    }
    void insert(size_t index, size_t at, const Strings &added) {
        note("insert " + std::to_string(index) + '@' + std::to_string(at) + ' ' + shown(added));
        if (index >= playlists.size()) return;
        Strings &all = playlists[index].tracks;
        all.insert(all.begin() + static_cast<std::ptrdiff_t>(std::min(at, all.size())), added.begin(), added.end());
    }
};

// Places are as in TreeCases.h: "0.2" is a node, "" is none, or the top.
struct OrganizerSubject {
    struct Found { std::string name, folder; Strings tracks; };

    virtual ~OrganizerSubject() = default;
    virtual void setTree(const Forest &tree) = 0;
    virtual Forest tree() = 0;
    virtual std::string savedTree() = 0;                // the tree's file
    virtual void later() = 0;                           // the main thread's next turns

    virtual void newFolder(const std::string &clicked) = 0;
    virtual void newPlaylist(const std::string &clicked) = 0;
    virtual void remove(const Strings &selected) = 0;
    virtual void sort(const std::string &clicked, bool ascending) = 0;
    virtual void drop(const Strings &dragged, const std::string &folder, int index) = 0;   // -1: on the folder
    virtual std::string rename(const std::string &place, const std::string &typed) = 0;    // what the field shows then
    virtual void addMissing() = 0;
    virtual void importYaml(const std::string &text, const std::string &selected) = 0;
    virtual void importStrawberry(const std::vector<Found> &found, const std::string &folder) = 0;
    virtual void importDeadbeef(const std::string &selected) = 0;
    virtual void importTheme(const std::string &data, const std::map<std::string, std::string> &mappings, const std::string &fallback,
                             const std::string &folder) = 0;          // index.txt and the playlists in "~/old/playlists-v2.0"

    virtual int count(const std::string &playlist) = 0;
    virtual void check() = 0;                           // for damaged playlists, and removes them if the answer is 0
    virtual std::string fileToRepair(const std::string &place) = 0;

    virtual std::string row(const std::string &place) = 0;
    virtual std::string menu(const std::string &clicked, bool selection) = 0;
    virtual std::string lines(const std::string &place) = 0;
    virtual std::string follow(const Strings &selected) = 0;          // the node that is selected as foobar2000's active playlist
    virtual std::string playingRows(const std::string &before, const std::string &after) = 0;

    // A drag over the panel. What it brings: 'r' rows of SimPlaylist, 't' tracks, 'n' nodes, '-' nothing known.
    virtual void dragEnters() = 0;
    virtual std::string dragOver(char payload, const std::string &target, bool copyKey, const std::vector<size_t> &rows) = 0;
    virtual void dragWaits() = 0;                       // a second
    virtual void dragLeaves() = 0;
    virtual bool dropRows(const std::string &target) = 0;
    virtual void dragEnds() = 0;
    virtual std::string dragState() = 0;                // blocks selecting, blocks following
    virtual bool dropTracks(const std::string &target, const std::vector<std::pair<std::string, uint32_t>> &tracks, bool allLocal) = 0;
    virtual bool dropFiles(const std::string &target, const Strings &paths) = 0;
};

// --- What is there

// Compilers differ in the order in which they evaluate arguments and the sides
// of a +, so no expression below takes two random values that way.

// In the order in which the Finder would sort them.
inline const Strings &names() {
    static const Strings kNames = {"\"q\\", "9", "10", "A", "A \xC2\xBB B", "B", "C", "Jazz", "\xC5\x98", "x\xC2\xBBy"};
    return kNames;
}

inline std::string someName(Random &r) {
    static const Strings kOdd = {" \xC2\xBB ", "a \xC2\xBB b \xC2\xBB c", " \xC2\xBB \xC2\xBB ", "x \xC2\xBB \xCC\x81y", "R\xCC\x8C", "\xC2\xBB", "New Playlist", "New Folder", "", "-"};
    return r.oneIn(6) ? r.of(kOdd) : r.of(names());
}

inline Forest someTree(Random &r, size_t depth = 0) {
    Forest out;
    const size_t nodes = r.below(depth == 0 ? 6 : 4);
    for (size_t i = 0; i < nodes; i++) {
        Spec s;
        s.folder = depth < 4 && r.oneIn(2);
        s.name = someName(r);
        s.expanded = s.folder && r.oneIn(2);
        if (s.folder) s.children = someTree(r, depth + 1);
        out.push_back(std::move(s));
    }
    return out;
}

inline void collect(const Forest &tree, const std::string &above, Strings &all, Strings &folders) {
    for (size_t i = 0; i < tree.size(); i++) {
        const std::string place = above + std::to_string(i);
        all.push_back(place);
        if (tree[i].folder) folders.push_back(place);
        collect(tree[i].children, place + '.', all, folders);
    }
}

inline std::string pathAt(const Forest &tree, const std::string &place) {
    std::string out;
    const Forest *level = &tree;
    for (size_t i = 0; i <= place.size();) {
        const size_t end = std::min(place.find('.', i), place.size());
        const Spec &s = level->at(static_cast<size_t>(std::stoi(place.substr(i, end - i))));
        out += (out.empty() ? "" : "/") + s.name;
        level = &s.children;
        i = end + 1;
    }
    return out;
}

inline void addNames(const Forest &tree, const std::string &above, bool encoding, Strings &out) {
    for (const Spec &s : tree) {
        if (s.name.empty()) continue;
        std::string escaped;
        for (size_t i = 0; i < s.name.size(); i++) {
            escaped += s.name[i];
            if (encoding && i > 0 && s.name[i - 1] == '\xC2' && s.name[i] == '\xBB') escaped += "\xC2\xBB";
        }
        const std::string whole = encoding ? above + escaped : s.name;
        if (s.folder) addNames(s.children, whole + tree_cases::kSeparator, encoding, out);
        else out.push_back(whole);
    }
}

// Most of the tree's playlists are in foobar2000, and some that aren't in the tree.
inline void fillPlaylists(Random &r, const Forest &tree, World &w) {
    w.encoding = !r.oneIn(3);
    Strings inTree;
    addNames(tree, "", w.encoding, inTree);
    for (const std::string &n : inTree) {
        if (!r.oneIn(5)) w.playlists.push_back({n, Strings(r.below(4), "/library/old.flac")});
    }
    const size_t others = r.below(3);
    for (size_t i = 0; i < others; i++) w.playlists.push_back({someName(r), Strings(r.below(3), "/library/other.flac")});
    if (r.oneIn(20)) w.playlists.push_back({"bad \xFF", {}});
    if (r.oneIn(4) || w.playlists.empty()) return;
    w.active = r.below(w.playlists.size());
    if (r.oneIn(2)) w.playing = r.below(w.playlists.size());
}

inline std::string place(Random &r, const Strings &places) { return places.empty() || r.oneIn(6) ? "" : r.of(places); }

inline Strings someOf(Random &r, const Strings &places) {
    Strings out;
    for (const std::string &p : places) {
        if (r.oneIn(3)) out.push_back(p);
    }
    return out;
}

inline std::string uuid(size_t n) { return "0A1b2C3D-0000-4000-8000-00000000000" + std::string(1, "0123456789"[n % 10]); }

inline std::string lineEnd(Random &r) {
    static const Strings kEnds = {"\n", "\n", "\n", "\n", "\r\n", "\r\n", "\r", "\xE2\x80\xA8", "\n\n"};
    return r.of(kEnds);
}

inline std::string index(Random &r, const Strings &playlists) {
    std::string out = r.oneIn(2) ? "\xEF\xBB\xBF" : "";
    if (r.oneIn(12)) out += "\xEF\xBB\xBF";
    size_t n = 0;
    for (const std::string &p : playlists) {
        switch (r.below(16)) {
            case 0: out += "not-a-uuid:" + p; break;
            case 1: out += ' ' + uuid(n++) + ':' + p + ' '; break;
            case 2: out += uuid(n++) + ":\xCC\x81" + p; break;
            case 3: out += uuid(n++) + p; break;
            case 4: out += "0A1b2C3D-0000-4000-8000-00000000000g:" + p; break;
            case 5: out += '{' + uuid(n++) + "}:" + p; break;
            default: out += uuid(n++) + ':' + p; break;
        }
        out += lineEnd(r);
    }
    if (r.oneIn(20)) out += '\xFF';
    return out;
}

inline std::string trackLine(Random &r) {
    static const Strings kLines = {
        "/library/one.flac", "/library/two words.flac", "file:///library/one.flac", "file:///library/two%20words.flac", "file:///library/100%.flac",
        "file:///library/50%zz%20x.flac", "file:///library/%FF.flac", "file:///library/%C5%98%.flac", "mac-volume://0A1B/one.flac",
        "A:\\one.flac", "a:\\Folder\\one.flac", "file://A:\\Folder%20\\one.flac", "Z:\\x\\one.flac", "Z:/x/one.flac", "Q:", "\xC3\xA9:\\one.flac",
        "\\\\nas\\music\\one.flac", "\\\\nas\\other\\one.flac", "\\\\else\\music\\one.flac", "..\\..\\Downloads\\music\\one.flac", ".\\one.flac",
        "..\\", "music\\one.flac", "Downloads\\one.flac", "music/one.flac", "http://radio.example/stream", "  /library/one.flac \t", "\xC2\xA0", "",
        "A:\\fold\\\xCC\x81" "er\\one.flac", "tidal://track/1", "\xEF\xBB\xBF/library/one.flac", "../x\\y", "file://", "garbage \xF0\x9F\x8E\xB5 that goes on and on and on and on and on \xC5\x98",
    };
    return r.of(kLines);
}

inline std::string trackLines(Random &r, bool valid) {
    static const Strings kValid = {"mac-volume://0A1B/one.flac", "file:///library/one.flac", " file:///library/two.flac ", "http://radio.example/", "https://radio.example/", "", "  "};
    std::string out = r.oneIn(3) ? "\xEF\xBB\xBF" : "";
    const size_t lines = r.below(6);
    for (size_t i = 0; i < lines; i++) {
        out += valid && !r.oneIn(8) ? r.of(kValid) : trackLine(r);
        out += lineEnd(r);
    }
    if (r.oneIn(25)) out += '\xFF';
    return out;
}

inline std::string theme(Random &r) {
    static const Strings kNames = {"Jazz", "Ambient", "A", "B", "Jazz \xC2\xBB A", "x-y", "\xC5\x98", "\xD8\x65\x70\x61", "\x81\xD8", "\xA9 name", "", " \xC2\xBB ", "-",
                                   "\xF0\x9F\x8E\xB5"};
    static const Strings kJunk = {"\x01\xFF<X>", "<", "<F", "<P", "</", ">", "\xEF\xBB\xBF", "text"};
    std::string out;
    const size_t parts = r.below(24);
    for (size_t i = 0; i < parts; i++) {
        switch (r.below(10)) {
            case 0: out += r.of(kJunk); break;
            case 1: case 2: case 3:
                out += "<F>";
                out += r.oneIn(2) ? "E-" : r.oneIn(8) ? "X" : "N-";
                out += r.of(kNames);
                break;
            case 4: case 5: out += "</F>"; break;
            default:
                out += r.oneIn(8) ? "<P>" : "<P>0-";
                out += r.of(kNames);
                break;
        }
        if (r.oneIn(60)) out += std::string(600, 'l');
        if (!r.oneIn(4)) out += r.oneIn(4) ? "\r\n" : "\n";
    }
    return out;
}

inline std::string dbpl(Random &r) {
    static const Strings kPaths = {"/library/one.flac", "/library/two words.flac", "C:\\one.flac", "/\xFF", "/\xC5\x98.flac", "", "x"};
    std::string out = r.oneIn(10) ? "DBPX" : "DBPL";
    out += std::string("\x01\x02", 2);
    out += static_cast<char>(r.below(5));
    out += std::string(3, '\0');
    const size_t tracks = r.below(5);
    for (size_t i = 0; i < tracks; i++) {
        std::string path = r.of(kPaths);
        if (r.oneIn(30)) path = "/" + std::string(4100, 'p');
        const size_t length = path.size() + (r.oneIn(12) ? 200 : 0);
        out += std::string("\x04\0:URI", 6) + static_cast<char>(length & 255) + static_cast<char>(length >> 8) + path;
        if (r.oneIn(2)) out += std::string("\x05\0title\x01\0t", 10);
    }
    if (r.oneIn(8)) out += std::string("\x04\0:URI", 6);
    if (r.oneIn(8)) out.resize(r.below(out.size() + 1));
    return out;
}

// --- What is done

inline std::string state(World &w, OrganizerSubject &t) {
    t.later();
    std::string out = shown(t.tree()) + '\n';
    for (const Playlist &p : w.playlists) out += shown(p.name) + shown(p.tracks) + ' ';
    return out + "\nsaved " + tree_cases::hashed(t.savedTree()) + '\n';
}

inline std::string commands(Random &r, World &w, OrganizerSubject &t) {
    const Forest start = someTree(r);
    fillPlaylists(r, start, w);
    t.setTree(start);
    std::string out = state(w, t);
    const size_t steps = 2 + r.below(5);
    for (size_t i = 0; i < steps; i++) {
        const Forest tree = t.tree();
        Strings all, folders;
        collect(tree, "", all, folders);
        const std::string clicked = place(r, all);
        w.findThrows = r.oneIn(20);
        w.createThrows = r.oneIn(20);
        const size_t kind = r.below(12);
        w.note("- " + std::to_string(kind) + ' ' + clicked);
        switch (kind) {
            case 0: t.newFolder(clicked); break;
            case 1: case 2: t.newPlaylist(clicked); break;
            case 3: case 4:
                w.answer = r.oneIn(8) ? 1 : 0;
                w.checkContents = r.oneIn(2);
                w.checkKeep = r.oneIn(3);
                t.remove(someOf(r, all));
                break;
            case 5: case 6: case 7: {
                Strings paths;
                for (const std::string &p : someOf(r, all)) paths.push_back(pathAt(tree, p));
                if (r.oneIn(10)) paths.push_back("nowhere/A");
                const std::string folder = place(r, folders);
                const int index = static_cast<int>(r.below(5)) - 1;
                if (!paths.empty()) t.drop(paths, folder, index);
                break;
            }
            case 8: case 9:
                if (!clicked.empty()) {
                    static const Strings kTyped = {"A", " B ", "", "  \n", "new name", "\xC2\xA0x", "C \xC2\xBB D"};
                    w.note(shown(t.rename(clicked, r.of(kTyped))));
                }
                break;
            case 10: w.findThrows = false; t.addMissing(); break;
            default: {
                static const Strings kTexts = {"", "tree:\n - playlist: \"P\"\n - folder: \"F\"\n   items:\n   - playlist: \"\xC5\x98\"\n", "nothing here", " - playlist: \"one\"\n - playlist: \"two\"\n"};
                t.importYaml(r.of(kTexts), clicked);
                break;
            }
        }
        w.findThrows = w.createThrows = false;
        w.note(state(w, t));
    }
    return out + w.log;
}

inline std::string sorts(Random &r, World &w, OrganizerSubject &t) {
    const std::function<Forest(size_t)> plain = [&](size_t depth) {
        Forest out;
        const size_t nodes = 1 + r.below(8);
        for (size_t i = 0; i < nodes; i++) {
            const bool folder = depth < 2 && r.oneIn(3);
            out.push_back({folder, folder && r.oneIn(2), r.of(names()), folder ? plain(depth + 1) : Forest{}});
        }
        return out;
    };
    t.setTree(plain(0));
    for (int i = 0; i < 4; i++) {
        Strings all, folders;
        collect(t.tree(), "", all, folders);
        const std::string clicked = place(r, all);
        t.sort(clicked, r.oneIn(2));
    }
    return state(w, t);
}

inline std::string strawberry(Random &r, World &w, OrganizerSubject &t) {
    static const Strings kFolders = {"", "", "A", "A/B", "/A//Jazz/", "/", "C/A/B", "\xC5\x98/B"};
    const Forest start = someTree(r);
    fillPlaylists(r, start, w);
    t.setTree(start);
    Strings all, folders;
    collect(start, "", all, folders);
    for (int round = 0; round < 2; round++) {
        std::vector<OrganizerSubject::Found> found(r.below(6));
        for (auto &f : found) f = {someName(r), r.of(kFolders), Strings(r.below(3), "/library/one.flac")};
        w.createThrows = r.oneIn(6);
        w.createRefuses = r.oneIn(6);
        t.importStrawberry(found, place(r, folders));
        w.createThrows = w.createRefuses = false;
        w.note(state(w, t));
        t.setTree(start);
    }
    return w.log;
}

inline std::string deadbeef(Random &r, World &w, OrganizerSubject &t) {
    const Forest start = someTree(r);
    fillPlaylists(r, start, w);
    t.setTree(start);
    Strings all, folders;
    collect(start, "", all, folders);
    const std::string folder = "~/Library/Preferences/deadbeef/";
    if (!r.oneIn(6)) {
        std::string config;
        const size_t lines = r.below(8);
        for (size_t i = 0; i < lines; i++) {
            static const Strings kKeys = {"playlist.tab.0000", "playlist.tab.0000", "playlist.tab.", "playlist.tab.x", "playlist.current ", "", "playlist.tab.0000"};
            config += r.of(kKeys);
            config += std::to_string(r.below(5));
            config += r.oneIn(8) ? "" : r.oneIn(10) ? " \xCC\x81 " : " ";
            config += someName(r);
            config += lineEnd(r);
        }
        if (r.oneIn(12)) config += '\xFF';
        w.files[folder + "config"] = config;
    }
    if (!r.oneIn(12)) w.files[folder + "playlists/notes.txt"] = "x";
    const size_t files = r.below(5);
    for (size_t i = 0; i < files; i++) {
        static const Strings kFiles = {"0.dbpl", "1.dbpl", "2.dbpl", "3x.dbpl", "4.b.dbpl", "name.dbpl", "5.dbpl.bak", "6.DBPL"};
        w.files[folder + "playlists/" + r.of(kFiles)] = dbpl(r);
    }
    w.createRefuses = r.oneIn(12);
    t.importDeadbeef(place(r, all));
    return state(w, t) + w.log;
}

inline std::string oldOrganizer(Random &r, World &w, OrganizerSubject &t) {
    static const Strings kPlaylists = {"Jazz", "Ambient", "A", "B", "\xC5\x98", "y", "\xA9 name"};
    const Forest start = someTree(r);
    fillPlaylists(r, start, w);
    if (r.oneIn(4)) w.playlists.push_back({"Ambient", {}});
    if (r.oneIn(4)) w.playlists.push_back({"Ambient [1]", {}});
    t.setTree(start);
    Strings all, folders;
    collect(start, "", all, folders);
    w.tracks = {"/library/one.flac", "/library/a/one.flac", "/link/one.flac", "/library/d/music/one.flac"};
    Strings indexed;
    for (const std::string &p : kPlaylists) {
        if (!r.oneIn(5) && p[0] != '\xA9') indexed.push_back(p);
    }
    if (!r.oneIn(10)) w.files["~/old/playlists-v2.0/index.txt"] = index(r, indexed);
    for (size_t i = 0; i < indexed.size(); i++) {
        if (!r.oneIn(5)) w.files["~/old/playlists-v2.0/playlist-" + uuid(i) + ".fplite"] = trackLines(r, false);
    }
    std::map<std::string, std::string> mappings;
    if (!r.oneIn(4)) mappings["A:"] = "/library/a";
    if (r.oneIn(3)) mappings["\xC3\x89:"] = "/library/e/";
    if (r.oneIn(3)) mappings["Z:"] = "";
    if (r.oneIn(2)) mappings["\\\\nas\\music"] = "/library/nas";
    if (r.oneIn(4)) mappings["//nas"] = "/library/all";
    const std::string fallback = r.oneIn(3) ? "" : r.oneIn(2) ? "/library/d" : "/library/d/";
    w.createRefuses = r.oneIn(15);
    const std::string data = theme(r);
    t.importTheme(data, mappings, fallback, place(r, folders));
    return state(w, t) + w.log;
}

inline std::string damaged(Random &r, World &w, OrganizerSubject &t) {
    static const std::string kProfile = "~/Library/foobar2000-v2/", kPlaylists = kProfile + "playlists-v2.0/";
    const Forest start = someTree(r);
    fillPlaylists(r, start, w);
    t.setTree(start);
    Strings indexed;
    for (const Playlist &p : w.playlists) {
        if (p.name.find('\xFF') == std::string::npos && !r.oneIn(8)) indexed.push_back(p.name);
    }
    if (!r.oneIn(12)) w.files[kPlaylists + "index.txt"] = index(r, indexed);
    for (size_t i = 0; i < 10; i++) {
        const std::string file = kPlaylists + "playlist-" + uuid(i);
        if (!r.oneIn(8)) w.files[file + ".fplite"] = r.oneIn(10) ? "" : trackLines(r, true);
        if (r.oneIn(2)) w.files[file + "-props.sqlite"] = "props";
    }
    if (r.oneIn(12)) w.files.clear();
    if (r.oneIn(4)) w.files[kProfile + "plorg_crash_marker.txt"] = r.oneIn(8) ? " \n" : indexed.empty() || r.oneIn(4) ? "gone" : " " + r.of(indexed) + "\n";
    if (r.oneIn(4)) {
        std::string bad = ' ' + uuid(r.below(4)) + "\nshort\n" + uuid(5);
        if (r.oneIn(8)) bad += '\xFF';
        w.files[kProfile + "plorg_bad_playlists.txt"] = bad;
    }
    Strings all, folders;
    collect(start, "", all, folders);
    const auto counts = [&] {
        for (const Playlist &p : std::vector<Playlist>(w.playlists)) {
            w.countThrows = r.oneIn(10);
            if (p.name.find('\xFF') == std::string::npos) w.note("count " + std::to_string(t.count(p.name)));
        }
        w.countThrows = false;
        const auto nowhere = t.count("nowhere");
        w.note("count " + std::to_string(nowhere) + ' ' + std::to_string(t.count("")));
    };
    counts();
    w.note(t.fileToRepair(place(r, all)));
    w.answer = r.oneIn(3) ? 1 : 0;
    t.check();
    counts();
    w.note(state(w, t));
    for (const auto &[path, data] : w.files) w.note(path + ' ' + tree_cases::hashed(data));
    return w.log;
}

inline std::string views(Random &r, World &w, OrganizerSubject &t) {
    const Forest start = someTree(r);
    fillPlaylists(r, start, w);
    w.showIcons = r.oneIn(2);
    w.traktor = !r.oneIn(4);
    w.linksActive = !r.oneIn(4);
    if (!w.linksActive && r.oneIn(2)) w.linkProblem = "The links file is damaged.";
    if (r.oneIn(3)) w.whyNotLinkable = "A smart playlist can't be linked.";
    for (const Playlist &p : w.playlists) {
        if (p.name.find('\xFF') != std::string::npos) continue;
        if (r.oneIn(3)) w.links[p.name] = {static_cast<int>(r.below(5)), "Traktor", "Folder / " + p.name, "In plain words."};
        if (r.oneIn(4)) w.roles[p.name] = 1 + static_cast<int>(r.below(2));
    }
    t.setTree(start);
    Strings all, folders;
    collect(start, "", all, folders);
    std::string out = shown(start) + '\n';
    for (const std::string &p : all) out += p + ' ' + t.row(p) + '\n' + t.lines(p) + '\n';
    for (int i = 0; i < 2; i++) {
        const std::string clicked = place(r, all);
        out += t.menu(clicked, r.oneIn(2));
    }
    for (int i = 0; i < 3; i++) {
        out += "follow " + t.follow({}) + '\n';
        all.clear();  // looking for a playlist merges folders of one name
        collect(t.tree(), "", all, folders);
        out += "follow " + t.follow(someOf(r, all)) + ' ';
        out += shown(t.tree()) + '\n';
        if (!w.playlists.empty()) w.active = r.below(w.playlists.size());
    }
    for (int i = 0; i < 2 && !w.playlists.empty(); i++) {
        const auto one = [&] {
            const std::string n = r.oneIn(4) ? "" : r.of(w.playlists).name;
            return n.find('\xFF') == std::string::npos ? n : "";
        };
        const std::string before = one();
        out += "playing " + t.playingRows(before, one()) + '\n';
    }
    return out + w.log;
}

inline std::string drags(Random &r, World &w, OrganizerSubject &t) {
    const Forest start = someTree(r);
    fillPlaylists(r, start, w);
    t.setTree(start);
    Strings all, folders;
    collect(start, "", all, folders);
    for (int drag = 0; drag < 2; drag++) {
        const char payload = "rrrttn-"[r.below(7)];
        if (!r.oneIn(4)) t.dragEnters();
        std::string target;
        const size_t steps = 1 + r.below(8);
        for (size_t i = 0; i < steps; i++) {
            if (!r.oneIn(3)) target = place(r, all);
            std::vector<size_t> rows;
            for (size_t n = r.below(4); n > 0; n--) rows.push_back(r.below(5));
            w.note(t.dragOver(payload, target, r.oneIn(4), rows));
            if (r.oneIn(2)) t.dragWaits();
            if (r.oneIn(8)) t.dragLeaves();
            w.note(t.dragState());
        }
        if (payload == 'r' && r.oneIn(2)) w.note(t.dropRows(target) ? "dropped" : "refused");
        t.dragEnds();
        w.note(t.dragState());
    }
    return w.log + state(w, t);
}

// Tracks of another component and files, dropped on a row.
inline std::string drops(Random &r, World &w, OrganizerSubject &t) {
    const Forest start = someTree(r);
    fillPlaylists(r, start, w);
    t.setTree(start);
    Strings all, folders;
    collect(start, "", all, folders);
    static const Strings kPlaces = {"/library/one.flac", "file:///library/nas/two.flac", "/library/nas/\xC5\x98.cue", "tidal://track/1", ""};
    for (int i = 0; i < 6; i++) {
        const std::string target = place(r, all);
        const bool files = r.oneIn(2);
        w.findThrows = r.oneIn(12);
        w.note("- " + target);
        std::vector<std::pair<std::string, uint32_t>> tracks;
        Strings paths;
        for (size_t n = r.below(4); n > 0; n--) {
            const std::string from = r.of(kPlaces);
            tracks.emplace_back(from, r.oneIn(3) ? 2 : 0);
            paths.push_back("/library/nas/" + std::to_string(n) + ".flac");
        }
        w.note(files ? t.dropFiles(target, paths) ? "dropped" : "refused" : t.dropTracks(target, tracks, !r.oneIn(3)) ? "dropped" : "refused");
        t.later();
    }
    w.findThrows = false;
    return w.log + state(w, t);
}

struct Family {
    const char *name;
    uint32_t seeds;
    std::string (*run)(Random &, World &, OrganizerSubject &);
};
inline const Family kFamilies[] = {
    {"commands", 400, commands}, {"sorts", 60, sorts},      {"strawberry", 120, strawberry}, {"deadbeef", 200, deadbeef},
    {"old", 350, oldOrganizer},  {"damaged", 300, damaged}, {"views", 200, views},           {"drags", 200, drags},
    {"drops", 200, drops},
};

} // namespace organizer_cases
