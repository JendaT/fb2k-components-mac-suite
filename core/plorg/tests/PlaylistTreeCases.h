//
//  PlaylistTreeCases.h
//
//  What tests/fixtures/playlist_tree.txt was recorded from: seeded sequences of what happens to the organizer's tree,
//  with what each step writes, renames, logs and tells. A PlaylistTreeSubject takes and gives plain values.
//

#pragma once

#include "plorg/tests/TreeCases.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace playlist_tree_cases {

using tree_cases::Forest;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;

// Everything around the tree, and a record of what was done with it.
struct World {
    Strings playlists;                      // foobar2000's, by index
    std::optional<std::string> file;        // foo_plorg.yaml
    std::string oldTree;                    // foobar2000's settings: the tree of old versions
    bool encoding = true, repaired = false;
    bool failing = false;                   // foobar2000 throws when a playlist is looked for
    std::string log;

    void note(const std::string &line) { log += line + '\n'; }
    size_t indexOf(const std::string &name) const {
        for (size_t i = 0; i < playlists.size(); i++) {
            if (playlists[i] == name) return i;
        }
        return SIZE_MAX;
    }
    bool rename(size_t index, const std::string &name, bool own) {
        note("rename " + std::to_string(index) + ' ' + shown(name) + (own ? " own" : " not own"));
        if (index >= playlists.size()) return false;
        playlists[index] = name;
        return true;
    }
};

// Places are as in TreeCases.h, "" is the top.
struct PlaylistTreeSubject {
    virtual ~PlaylistTreeSubject() = default;
    virtual void load() = 0;
    virtual void save() = 0;
    virtual void sync() = 0;
    virtual void repair() = 0;
    virtual void toEncoded() = 0;
    virtual void fromEncoded() = 0;
    virtual void created(const std::string &name) = 0;
    virtual void renamed(const std::string &from, const std::string &to) = 0;
    virtual void deleted(const std::string &name) = 0;
    virtual void addRoot(const std::string &name, bool folder) = 0;
    virtual void insertRoot(const std::string &name, bool folder, int index) = 0;
    virtual void removeAtRoot(const std::string &place) = 0;
    virtual void move(const std::string &place, const std::string &parent, int index) = 0;
    virtual void setFormat(const std::string &format) = 0;
    virtual void tellChanges() = 0;             // main thread's turn: what was told late goes to World::note as "changed ..."
    virtual Forest tree() = 0;
    virtual Strings foobarNames() = 0;          // of the playlists, in order
    virtual std::string find(const std::string &foobarName) = 0;
    virtual std::string findFolder(const std::string &path) = 0;
    virtual int collisions() = 0;
    virtual int generation() = 0;
    virtual std::string format() = 0;
};

inline void collect(const Forest &tree, const std::string &above, Strings &all, Strings &folders) {
    for (size_t i = 0; i < tree.size(); i++) {
        const std::string place = above + std::to_string(i);
        all.push_back(place);
        if (tree[i].folder) folders.push_back(place);
        collect(tree[i].children, place + '.', all, folders);
    }
}

inline Forest cleanForest(Random &r, size_t depth = 0) {
    static const Strings kNames = {"A", "B", "C", "D", "E", "Jazz", "\xC5\x98", "A \xC2\xBB B", "x\xC2\xBBy", "\"q\\"};
    Forest out;
    const size_t nodes = r.below(depth == 0 ? 7 : 4);
    for (size_t i = 0; i < nodes; i++) {
        tree_cases::Spec s;
        s.folder = depth < 3 && r.oneIn(2);
        s.name = r.oneIn(12) ? "" : r.of(kNames);
        if (s.folder) s.children = cleanForest(r, depth + 1);
        out.push_back(std::move(s));
    }
    return out;
}

inline std::string playlistName(Random &r) {
    std::string out;
    const size_t parts = r.oneIn(2) ? 1 : 1 + r.below(3);
    for (size_t i = 0; i < parts; i++) {
        static const Strings kNames = {"A", "B", "C", "D", "Jazz", "\xC5\x98", "A \xC2\xBB\xC2\xBB B", "x\xC2\xBBy", ""};
        if (i > 0) out += tree_cases::kSeparator;
        out += r.of(kNames);
    }
    return out;
}

inline std::string settings(Random &r) {
    static const Strings kTexts = {
        "", "", "", "tree:\n - playlist: \"old\"\n - folder: \"F\"\n   items:\n   - playlist: \"in\"\n", "node_format: \"%count%\"\n", "{", "[]",
        "{}", "{\"nodeFormat\": \"%count%\"}", "{\"nodeFormat\": 5, \"tree\": []}",
        "{\"tree\": [{\"folder\": \"F\", \"items\": [{\"playlist\": \"F \\u00bb P\"}]}, 7, {\"playlist\": \"Q\"}]}",
    };
    return r.of(kTexts);
}

// writer: the tree file of a forest, as the subject writes it.
inline std::string run(uint32_t seed, World &world, PlaylistTreeSubject &t, const std::function<std::string(const Forest &)> &writer) {
    Random r(seed);
    const size_t count = r.below(8);
    for (size_t i = 0; i < count; i++) world.playlists.push_back(playlistName(r));
    if (r.oneIn(20)) world.playlists.push_back("bad \xFF");
    if (r.oneIn(20)) world.playlists.push_back("\xEF\xBB\xBFmark");
    if (!r.oneIn(4)) world.file = writer(cleanForest(r));
    else if (r.oneIn(3)) world.file = "node_format: \"%count%\"\n";
    world.oldTree = settings(r);
    world.encoding = !r.oneIn(3);
    world.repaired = r.oneIn(2);

    const auto after = [&](const std::string &what) {
        world.note("changes told: " + what);
        t.tellChanges();
        world.note(shown(t.tree()));
        world.note(shown(world.playlists));
    };
    t.load();
    after("load");
    const size_t steps = 4 + r.below(8);
    for (size_t i = 0; i < steps; i++) {
        Strings all, folders;
        collect(t.tree(), "", all, folders);
        const size_t kind = r.below(16);
        const int index = static_cast<int>(r.below(6)) - 1;
        const std::string name = playlistName(r);
        const bool folder = r.oneIn(2);
        switch (kind) {
            case 0: t.load(); break;
            case 1: t.save(); break;
            case 2: case 3: t.sync(); break;
            case 4:                         // the names that an old version left behind: a whole name escaped as one part
                for (std::string &playlist : world.playlists) {
                    const size_t at = playlist.find(tree_cases::kSeparator);
                    if (at == std::string::npos || !r.oneIn(2)) continue;
                    std::string twice;
                    for (size_t c = 0; c < playlist.size(); c++) {
                        twice += playlist[c];
                        if (c > 0 && playlist[c - 1] == '\xC2' && playlist[c] == '\xBB') twice += "\xC2\xBB";
                    }
                    playlist = playlist.substr(0, at) + tree_cases::kSeparator + twice;
                }
                world.failing = r.oneIn(8);
                t.repair();
                world.failing = false;
                break;
            case 5: case 6:
                world.failing = r.oneIn(8);
                if (kind == 5) t.toEncoded();
                else t.fromEncoded();
                world.failing = false;
                break;
            case 7: world.playlists.push_back(name); t.created(name); break;
            case 8: case 9:
                if (!world.playlists.empty()) {
                    std::string &playlist = world.playlists[r.below(world.playlists.size())];
                    const std::string before = playlist;
                    playlist = name;
                    if (before.find('\xFF') == std::string::npos) t.renamed(before, name);
                }
                break;
            case 10: t.deleted(name); break;
            case 11: t.addRoot(name, folder); break;
            case 12: t.insertRoot(name, folder, index); break;
            case 13: if (!all.empty()) t.removeAtRoot(r.of(all)); break;
            case 14:
                if (!all.empty()) {
                    const std::string place = r.of(all);
                    const bool toTop = r.oneIn(3);
                    const bool anywhere = r.oneIn(6) || folders.empty();
                    const std::string parent = toTop ? "" : r.of(anywhere ? all : folders);
                    if (parent != place && parent.rfind(place + '.', 0) != 0) t.move(place, parent, index);
                }
                break;
            default: world.encoding = !world.encoding; t.setFormat(name); break;
        }
        after(std::to_string(kind));
    }
    world.note(shown(t.foobarNames()));
    for (int i = 0; i < 3; i++) {
        const std::string name = playlistName(r);
        world.note(t.find(name));
    }
    for (const char *path : {"A/B", "Jazz", ""}) world.note(t.findFolder(path));
    world.note(shown(t.tree()));
    world.note(std::to_string(t.collisions()) + ' ' + std::to_string(t.generation()) + ' ' + shown(t.format()));
    return world.log + "file " + shown(world.file) + (world.repaired ? " repaired\n" : " not repaired\n");
}

const uint32_t kSeeds = 1500;

} // namespace playlist_tree_cases
