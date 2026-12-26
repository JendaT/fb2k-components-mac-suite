//
//  PickerCases.h
//
//  What tests/fixtures/link_picker.txt was recorded from: the sheet with Traktor's playlists, while the user looks for one,
//  adds others and picks one. A PickerSubject takes what the user does and gives what the sheet shows.
//

#pragma once

#include "plorg/LinkModel.h"
#include "plorg/tests/TreeCases.h"

#include <cstddef>
#include <cstdint>
#include <cstdio>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace picker_cases {

using jl::plorg::LinkInfo;
using jl::plorg::LinkStart;
using jl::plorg::LinkState;
using jl::plorg::RemoteNode;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;

struct World {
    // How the sheet was opened.
    std::optional<std::string> playlistName;      // nothing: to import
    std::string title;
    std::optional<std::string> relinking;
    Strings folder;

    std::optional<RemoteNode> root;               // nothing: it can't be read
    std::optional<std::string> loadProblem;
    std::vector<LinkInfo> links;
    std::vector<int> playlists;                   // ids of those foobar2000 has
    bool ids = true;
    std::optional<std::string> refusal;           // for the next link
    std::string log;

    void note(const std::string &line) { log += line + '\n'; }
    std::optional<std::string> linked(const std::string &how) {
        note(how);
        return std::exchange(refusal, std::nullopt);
    }
    void asked(const std::string &title, const std::string &place, const std::string &suggestion, const std::optional<std::string> &whyNot) {
        note("ask " + shown(title) + ' ' + shown(place) + ' ' + shown(suggestion) + (whyNot ? " no: " + *whyNot : ""));
    }
    static std::optional<std::string> whyNotName(const std::string &name) {
        if (name.empty()) return "The name is empty.";
        return name.find('/') == std::string::npos ? std::nullopt : std::optional<std::string>("Traktor takes no / in a name.");
    }
};

inline std::string idText(int id) {
    char text[40];
    std::snprintf(text, sizeof text, "0A1B2C3D-0000-4000-8000-%012X", static_cast<unsigned>(id));
    return text;
}

struct PickerSubject {
    virtual ~PickerSubject() = default;
    virtual void open() = 0;
    virtual void answerLoad() = 0;
    virtual void search(const std::string &text) = 0;
    virtual size_t rows() = 0;                               // 0 too when the list takes nothing
    virtual void select(size_t row) = 0;                     // as a click
    virtual void toggle(size_t row) = 0;                     // opens or closes a folder
    virtual void keepLinked(bool on) = 0;
    virtual void create(bool isFolder, const std::string &name) = 0;  // notes the question, and adds if it may
    virtual void pick(LinkStart start) = 0;
    virtual void answerImport(const std::optional<std::string> &newName, const std::string &message) = 0;
    virtual bool closed() = 0;
    virtual std::string screen() = 0;
};

struct Screen {
    std::string text;
    void part(const std::string &name, const std::string &value) { text += name + ' ' + shown(value) + '\n'; }
    void row(bool selected, size_t level, std::optional<bool> open, const std::string &name, const std::string &note, const std::optional<std::string> &toolTip, bool usable) {
        text += selected ? "> " : "  ";
        text += std::string(2 * level, ' ') + (open ? *open ? "v " : "- " : "") + shown(name) + ' ' + shown(note) + (toolTip ? ' ' + shown(*toolTip) : "") + (usable ? "\n" : " grey\n");
    }
};

inline const Strings &names() {
    static const Strings all = {"Jazz", "jazz 2", "\u0158eka", "reka", "House", "Techno", "Stra\u00DFe", "Caf\u00E9", "cafe noir", "\uFF21\uFF22", "ab", "Deep House", "80s"};
    return all;
}

inline void fill(Random &r, World &world, RemoteNode &folder, int &made, size_t depth) {
    const size_t count = r.below(depth == 0 ? 7 : 5);
    for (size_t i = 0; i < count; i++) {
        RemoteNode node;
        node.name = r.of(names());
        node.isFolder = depth < 3 && r.oneIn(3);
        node.path = folder.path;
        if (depth > 0) node.path.push_back(folder.name);
        if (node.isFolder) {
            fill(r, world, node, made, depth + 1);
        } else {
            node.remoteId = "uuid" + std::to_string(made++);
            node.trackCount = r.oneIn(4) ? 1 : r.below(400);
            if (r.oneIn(8)) node.problem = r.of(Strings{"smart playlist", "\u010D. 2", ""});
            for (size_t links = r.oneIn(3) ? 1 + r.oneIn(6) : 0; links > 0; links--) {
                LinkInfo link;
                link.id = "link" + std::to_string(world.links.size());
                link.remoteId = node.remoteId;
                link.playlistName = "P" + link.id;
                link.state = r.oneIn(2) ? LinkState::Broken : LinkState::InSync;
                const int id = static_cast<int>(world.links.size());
                link.playlistId = r.oneIn(9) ? "" : idText(id);
                if (r.oneIn(2)) world.playlists.push_back(id);
                world.links.push_back(link);
            }
        }
        folder.children.push_back(node);
    }
}

inline std::string run(uint32_t seed, World &world, PickerSubject &t) {
    Random r(seed);
    if (!r.oneIn(3)) {
        world.playlistName = "Folder \u00BB Mine";
        world.title = "Mine";
        if (r.oneIn(3)) world.relinking = "old link";
    } else if (r.oneIn(2)) {
        world.folder = {"Folder", "In it"};
    }
    world.ids = !r.oneIn(10);
    int made = 0;
    if (r.oneIn(15)) {
        if (r.oneIn(2)) world.loadProblem = "Traktor's collection isn't there.";
    } else {
        world.root = RemoteNode();
        world.root->name = "Traktor";
        world.root->isFolder = true;
        fill(r, world, *world.root, made, 0);
    }
    const bool importing = !world.playlistName;

    const auto after = [&](const std::string &what) { world.note(what + '\n' + t.screen()); };
    t.open();
    after("open");
    bool loaded = false, importRuns = false;
    const size_t steps = 6 + r.below(20);
    for (size_t step = 0; step < steps && !t.closed(); step++) {
        if (!loaded && r.oneIn(3)) {
            loaded = true;
            t.answerLoad();
            after("loaded");
            continue;
        }
        const size_t kind = r.below(16);
        const size_t some = r.below(12);
        const size_t rows = t.rows();
        std::string what = "step " + std::to_string(kind);
        if (importRuns) {
            importRuns = false;
            const std::optional<std::string> newName = r.oneIn(4) ? std::nullopt : std::optional<std::string>("New name");
            t.answerImport(newName, r.oneIn(2) ? "Three tracks aren't there." : "");
            what = "imported";
        } else if (kind < 5) {
            if (rows == 0) continue;
            t.select(some % rows);
        } else if (kind < 8) {
            if (rows == 0) continue;
            t.toggle(some % rows);
        } else if (kind < 11) {
            const std::string text = r.of(Strings{"", "", " ", "JAZZ", "reka", "e", "CAFE", "house", "ab", "strasse", "\u00DF", "nothing like it", " 80", "\u0159"});
            t.search(text);
            what += ' ' + shown(text);
        } else if (kind == 11) {
            const bool on = r.oneIn(2);
            if (importing) t.keepLinked(on);
        } else if (kind < 14) {
            const bool isFolder = kind == 12;
            const std::string name = r.oneIn(4) ? r.of(Strings{"", " ", "a/b"}) : r.oneIn(4) ? " New one " : r.of(names());
            if (importing || !loaded || !world.root) continue;
            t.create(isFolder, name);
        } else {
            const auto start = static_cast<LinkStart>(r.below(3));
            if (r.oneIn(3)) world.refusal = "Traktor's playlist is linked already.";
            const size_t before = world.log.size();
            t.pick(start);
            importRuns = importing && world.log.find("import ", before) != std::string::npos;
        }
        after(what);
    }
    return world.log + (t.closed() ? "closed\n" : "");
}

inline constexpr uint32_t kSeeds = 600;

} // namespace picker_cases
