//
//  PlayerCases.h
//
//  What tests/fixtures/strawberry.txt and vox.txt were recorded from: seeded databases of the Strawberry and Vox
//  players, and what a user does with the sheet that shows Strawberry's playlists.
//

#pragma once

#include "plorg/tests/OrganizerCases.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>
#include <vector>

namespace player_cases {

using organizer_cases::World;
using tree_cases::Forest;
using tree_cases::Random;
using tree_cases::Strings;

inline constexpr uint32_t kStrawberrySeeds = 800, kVoxSeeds = 600;

// The sheet. Rows are those of the list with all its folders open.
struct StrawberrySubject {
    virtual ~StrawberrySubject() = default;
    virtual void load() = 0;
    virtual size_t rows() = 0;
    virtual std::string row(size_t row) = 0;       // see rowText
    virtual std::string buttons() = 0;             // see buttonText
    virtual void click(size_t row) = 0;            // its tick
    virtual void toggleAll() = 0;
    virtual std::string chosen() = 0;              // what would be imported, see chosenText
};
// sql makes the database, the World has foobar2000's playlists and takes the log.
using MakeStrawberry = std::function<std::unique_ptr<StrawberrySubject>(const std::string &sql, World &world)>;

inline std::string rowText(size_t depth, bool folder, const std::string &tick, const std::string &name, const std::string &count) {
    return std::string(depth * 2, ' ') + (folder ? "folder " : "playlist ") + tick + ' ' + tree_cases::shown(name) + ' ' + tree_cases::shown(count);
}
inline std::string buttonText(const std::string &status, const std::string &toggle, bool import) {
    return tree_cases::shown(status) + ' ' + tree_cases::shown(toggle) + (import ? " import" : " -");
}
inline std::string chosenText(const std::string &name, const std::string &folder, const Strings &tracks) {
    return tree_cases::shown(name) + ' ' + tree_cases::shown(folder) + ' ' + tree_cases::shown(tracks) + '\n';
}

struct VoxSubject {
    virtual ~VoxSubject() = default;
    virtual void setTree(const Forest &tree) = 0;
    virtual void import(const std::string &sql, const std::string &selected) = 0;   // selected: a place as in OrganizerCases.h
    virtual Forest tree() = 0;
    virtual std::string savedTree() = 0;
};

// --- The databases

inline std::string sqlText(const std::string &bytes) {
    std::string out = "CAST(x'";
    for (const char c : bytes) {
        const auto u = static_cast<unsigned char>(c);
        (out += "0123456789ABCDEF"[u >> 4]) += "0123456789ABCDEF"[u & 15];
    }
    return out + "' AS TEXT)";
}

inline const std::string kMark = "\xEF\xBB\xBF";  // a byte order mark

inline std::string sqlName(Random &r) {
    static const std::vector<std::string> kOdd = {
        "NULL", "''", "x''", "x'41'", "42", "1.5", sqlText("Playlist"), sqlText(kMark + "Marked"), sqlText(kMark), sqlText("\xA9 1999"),
        sqlText("bad \xFF"), sqlText(std::string("cut\0off", 7)), sqlText(std::string("\0off", 4)), sqlText("two\nlines"), sqlText("a/b")};
    if (r.oneIn(4)) return r.of(kOdd);
    return sqlText(organizer_cases::someName(r));
}

inline std::string sqlFolder(Random &r) {
    static const std::vector<std::string> kPaths = {
        "NULL", "''", "''", "''", "'A'", "'A/B'", "'A/B/C'", "'A//B'", "'/A'", "'A/'", "'/'", "'//'", "'B'", "'B/A'", "'C/A/B'", "7",
        sqlText("A/\xCC\x81" "B"), sqlText("\xCC\x81/B"), sqlText("bad \xFF/A"), sqlText(kMark + "A/B"), sqlText("\xC5\x98/R\xCC\x8C"), sqlText("R\xCC\x8C")};
    return r.of(kPaths);
}

inline std::string sqlLocation(Random &r) {
    static const std::vector<std::string> kPlaces = {
        "'file:///library/one.flac'", "'file:///library/two%20words.flac'", "'file:///library/%C5%98.flac'", "'/library/plain.flac'", "'/library/100%25.flac'",
        "'file:///library/one.flac'", "'file:///library/three.flac'", "'file:///library/a+b;c=d.flac'", "'file:///library/a%2Bb%3B.flac'",
        "'file:///library/bad%zz.flac'", "'file:///library/bad%FF.flac'", "'file:///library/zero%00.flac'", "'file:///library/slash%2Fin.flac'",
        "'file:///library/a?b#c.flac'", "'file:///library/a%3Fb%23c.flac'", "'file:///library/not coded.flac'", "'file:///library/folder/'", "'file:///library//two///slashes'",
        "'file:///library/./a/../b.flac'", "'file://nas/share/one.flac'", "'file://localhost/library/one.flac'", "'file://'", "'file:///'", "'file:/library/one.flac'",
        "'FILE:///library/one.flac'", "'http://radio.example/stream'", "'library/one.flac'", "'/'", "''", "NULL", "5", "x''", sqlText("/\xCC\x81x.flac"),
        sqlText("file://\xCC\x81/x.flac"), sqlText("file:///library/\xC5\x98.flac"), sqlText("file:///library/R\xCC\x8C.flac"), sqlText("file:///library/bad \xFF.flac"),
        sqlText("/library/bad \xFF.flac"), sqlText("/library/\xA9.flac"), sqlText(kMark + "/library/one.flac"), sqlText(kMark + "file:///library/one.flac"),
        "'file:///library/%EF%BB%BFx.flac'", "'file://%EF%BB%BF/library/x.flac'", "'file:///library/[a].flac'", "'file:///library/a%5Bb.flac'",
        sqlText(std::string("/library/cut\0off", 16)), "'file:///library/50%.flac'", "'file:///library/a b%20c.flac'"};
    if (r.oneIn(3)) return "'file:///library/" + std::to_string(r.below(9)) + ".flac'";
    return r.of(kPlaces);
}

inline std::string insert(const char *table, const std::vector<std::string> &values) {
    std::string out = std::string("INSERT INTO ") + table + " VALUES(";
    for (size_t i = 0; i < values.size(); i++) out += (i ? "," : "") + values[i];
    return out + ");\n";
}

inline std::string strawberry(Random &r) {
    std::string out;
    const size_t broken = r.below(40);   // tables or columns of another version
    if (broken != 0) out += broken == 1 ? "CREATE TABLE playlists(name, ui_order);\n" : "CREATE TABLE playlists(name, ui_path, ui_order);\n";
    if (broken != 2) out += "CREATE TABLE songs(url, title);\n";
    if (broken != 3) out += "CREATE TABLE playlist_items(playlist, collection_id);\n";
    const size_t songs = 1 + r.below(12), playlists = r.below(9);
    for (size_t i = 0; broken != 2 && i < songs; i++) out += insert("songs", {sqlLocation(r), "'title'"});
    for (size_t i = 0; broken > 1 && i < playlists; i++) {
        const std::string called = sqlName(r), in = sqlFolder(r);
        out += insert("playlists", {called, in, std::to_string((i * 7 + 3) % 10)});
        const size_t items = r.below(6);
        for (size_t k = 0; broken != 3 && k < items; k++) {
            const size_t song = 1 + r.below(songs + 1);  // the last one is gone
            out += insert("playlist_items", {std::to_string(i + 1), std::to_string(song)});
        }
    }
    return out;
}

// As Core Data makes it.
inline std::string vox(Random &r) {
    std::string out;
    const size_t broken = r.below(30);
    if (broken != 0) out += "CREATE TABLE ZVXLOCALOBJECT(Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, ZNAME VARCHAR, ZURL VARCHAR);\n";
    if (broken != 1) out += "CREATE TABLE Z_7TRACKS(Z_7PLAYLISTS INTEGER, Z_10TRACKS INTEGER, PRIMARY KEY(Z_7PLAYLISTS, Z_10TRACKS));\n";
    if (broken == 0) return out;
    const size_t songs = 1 + r.below(12), playlists = r.below(7);
    for (size_t i = 0; i < songs; i++) out += insert("ZVXLOCALOBJECT", {std::to_string(i + 1), "10", "'title'", sqlLocation(r)});
    for (size_t i = 0; i < playlists; i++) {
        const std::string id = std::to_string(100 + i);
        out += insert("ZVXLOCALOBJECT", {id, r.oneIn(8) ? "9" : "8", sqlName(r), "NULL"});
        for (size_t song = 1; broken != 1 && song <= songs + 1; song++) {
            if (r.oneIn(4)) out += insert("Z_7TRACKS", {id, std::to_string(song)});
        }
    }
    return out;
}

// --- What is done

inline std::string shownSheet(StrawberrySubject &s) {
    std::string out = s.buttons() + '\n';
    const size_t rows = s.rows();
    for (size_t i = 0; i < rows; i++) out += s.row(i) + '\n';
    return out;
}

inline std::string runStrawberry(uint32_t seed, const MakeStrawberry &make) {
    Random r(50000 + seed);
    World world;
    const std::string sql = strawberry(r);
    const size_t playlists = r.below(4);
    for (size_t i = 0; i < playlists; i++) world.playlists.push_back({organizer_cases::someName(r), {}});
    if (r.oneIn(12)) world.playlists.insert(world.playlists.begin(), {"bad \xFF", {}});
    const auto sheet = make(sql, world);
    std::string out = shownSheet(*sheet);
    sheet->load();
    out += shownSheet(*sheet);
    const size_t steps = r.below(7);
    for (size_t i = 0; i < steps; i++) {
        const size_t rows = sheet->rows();
        if (r.oneIn(4) || rows == 0) sheet->toggleAll();
        else sheet->click(r.below(rows));
        out += shownSheet(*sheet);
    }
    return out + sheet->chosen() + world.log;
}

inline std::string runVox(uint32_t seed, const std::function<std::unique_ptr<VoxSubject>(World &)> &make) {
    Random r(90000 + seed);
    World world;
    const Forest tree = organizer_cases::someTree(r);
    organizer_cases::fillPlaylists(r, tree, world);
    world.createRefuses = r.oneIn(15);
    Strings places, folders;
    organizer_cases::collect(tree, "", places, folders);
    const std::string sql = vox(r), selected = organizer_cases::place(r, places);
    const auto subject = make(world);
    subject->setTree(tree);
    subject->import(sql, selected);
    return world.log + tree_cases::shown(subject->tree()) + '\n' + subject->savedTree();
}

} // namespace player_cases
