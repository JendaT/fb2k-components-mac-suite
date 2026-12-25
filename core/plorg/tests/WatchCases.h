//
//  WatchCases.h
//
//  What tests/fixtures/watch.txt was recorded from: what foobar2000 tells the organizer about its playlists and the player,
//  and what then becomes of the tree, its marks and SimPlaylist's two playlists.
//

#pragma once

#include "plorg/tests/PlaylistTreeCases.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <optional>
#include <string>
#include <vector>

namespace watch_cases {

using tree_cases::Forest;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;

// The id of the playlist that was made as the nth.
inline std::string idText(int n) {
    const std::string digits = std::to_string(100 + n);
    return "ABCDE" + digits + "-1111-2222-3333-4444444444" + digits.substr(1);
}

struct Playlist {
    std::string name;
    int id = 0;
};
struct World {
    std::vector<Playlist> playlists;
    std::optional<size_t> playing;      // foobar2000 remembers it while stopped
    bool isPlaying = false;
    bool ids = true;                    // foobar2000 has ids for playlists
    bool encoding = true;
    std::optional<std::string> file;    // the tree
    std::map<std::string, int64_t> numbers;
    std::map<std::string, std::string> texts;
    std::string log;

    void note(const std::string &line) { log += line + '\n'; }
    bool rename(size_t index, const std::string &name) {
        if (index >= playlists.size()) return false;
        playlists[index].name = name;
        return true;
    }
    Strings names() const {
        Strings out;
        for (const Playlist &p : playlists) out.push_back(p.name + '#' + std::to_string(p.id));
        return out;
    }
};

inline const std::string kMode = "jl.browsing.enabled", kBrowser = "jl.browsing.owner.browser", kNowPlaying = "jl.browsing.owner.nowplaying",
                         kPlaced = "foo_plorg.roles_placed";

enum class Stop { User, EndOfFile, StartingAnother, ShuttingDown };

// Each call after start() is one of foobar2000's; the World is as it is after it. What is told goes to World::note:
// "active 2", "playing X" or "playing nothing", "roles".
struct WatchSubject {
    virtual ~WatchSubject() = default;
    virtual void start() = 0;                               // reads the World's file and settings
    virtual void activated(size_t index) = 0;
    virtual void created(size_t index) = 0;
    virtual void renamed(size_t index) = 0;
    virtual void removed(size_t before, size_t after) = 0;
    virtual void newTrack() = 0;
    virtual void stopped(Stop reason) = 0;
    virtual void settingChanged(const std::string &key) = 0;
    virtual void renameOurselves(size_t index, const std::string &name) = 0;    // foobar2000 calls renamed() in it
    virtual void countMigration() = 0;                      // as if names were migrated now
    virtual void runMain() = 0;                             // the main thread's turn
    virtual Forest tree() = 0;
    virtual std::map<std::string, int> roles() = 0;         // 1 Browser, 2 Now Playing
};

inline std::string owner(Random &r, const World &world) {
    switch (r.below(9)) {
        case 0: return "";
        case 1: return "not an id";
        case 2: return idText(77);
        case 3: return "00000000-0000-0000-0000-000000000000";
        default: return world.playlists.empty() ? "" : idText(r.of(world.playlists).id);
    }
}

// foobar2000's name of a playlist in the tree, or of one that could be; or any name.
inline std::string someName(Random &r, const Forest &tree) {
    if (r.oneIn(4)) return playlist_tree_cases::playlistName(r);
    std::string out;
    for (const std::string &part : tree_cases::way(r, tree)) {
        if (part.empty()) continue;
        if (!out.empty()) out += tree_cases::kSeparator;
        for (size_t i = 0; i < part.size(); i++) {
            if (part[i] != '\0') out += part[i];                 // foobar2000's names end there
            if (i > 0 && part[i - 1] == '\xC2' && part[i] == '\xBB') out += "\xC2\xBB";
        }
    }
    return out;
}

inline std::string run(uint32_t seed, World &world, WatchSubject &t, const std::function<std::string(const Forest &)> &writer) {
    Random r(seed);
    int made = 0;
    const Forest first = playlist_tree_cases::cleanForest(r);
    world.file = writer(first);
    const size_t count = r.below(7);
    for (size_t i = 0; i < count; i++) world.playlists.push_back({someName(r, first), made++});
    world.ids = !r.oneIn(12);
    world.encoding = !r.oneIn(4);
    if (!r.oneIn(5)) world.numbers[kMode] = r.oneIn(8) ? 2 : 1;
    if (!r.oneIn(5)) world.texts[kBrowser] = owner(r, world);
    if (!r.oneIn(5)) world.texts[kNowPlaying] = owner(r, world);
    if (r.oneIn(3)) {
        std::string placed;
        const size_t parts = 1 + r.below(4);
        for (size_t i = 0; i < parts; i++) {
            if (i > 0 || r.oneIn(5)) placed += ' ';
            placed += owner(r, world);
        }
        world.texts[kPlaced] = placed;
    }

    const auto after = [&](const std::string &what) {
        world.note(what);
        t.runMain();
        world.note(shown(t.tree()) + ' ' + shown(world.names()));
        std::string roles;
        for (const auto &[name, role] : t.roles()) roles += ' ' + shown(name) + '=' + std::to_string(role);
        world.note("roles" + roles + " placed " + shown(world.texts[kPlaced]));
    };
    t.start();
    after("start");
    const size_t steps = 4 + r.below(10);
    for (size_t step = 0; step < steps; step++) {
        std::string what;
        const size_t calls = r.oneIn(3) ? 1 + r.below(3) : 1;       // that many before the main thread gets its turn
        for (size_t i = 0; i < calls; i++) {
            const size_t kind = r.below(16);
            const std::string name = someName(r, first);
            const size_t some = world.playlists.empty() ? 0 : r.below(world.playlists.size());
            what += ' ' + std::to_string(kind);
            if (kind < 3) {
                const size_t at = r.below(world.playlists.size() + 1);
                world.playlists.insert(world.playlists.begin() + static_cast<std::ptrdiff_t>(at), {name, made++});
                if (world.playing && *world.playing >= at) ++*world.playing;
                t.created(at);
            } else if (kind == 3) {
                const std::string key = r.of(Strings{kMode, kBrowser, kNowPlaying});
                if (key == kMode) world.numbers[key] = r.oneIn(3) ? 0 : 1;
                else world.texts[key] = owner(r, world);
                t.settingChanged(key);
            } else if (kind == 4) {
                t.countMigration();
            } else if (kind == 5) {
                t.stopped(static_cast<Stop>(r.below(4)));
            } else if (world.playlists.empty()) {
                continue;
            } else if (kind < 10) {
                world.playlists[some].name = name;
                t.renamed(some);
            } else if (kind == 10) {
                t.renameOurselves(some, name);
            } else if (kind == 11) {
                const size_t before = world.playlists.size();
                world.playlists.erase(world.playlists.begin() + static_cast<std::ptrdiff_t>(some));
                if (world.playing == some) world.playing.reset();
                else if (world.playing && *world.playing > some) --*world.playing;
                t.removed(before, before - 1);
            } else if (kind == 12) {
                t.activated(some);
            } else {
                world.playing = some;
                world.isPlaying = kind != 13;
                t.newTrack();
            }
        }
        after("calls" + what);
    }
    return world.log;
}

inline constexpr uint32_t kSeeds = 800;

} // namespace watch_cases
