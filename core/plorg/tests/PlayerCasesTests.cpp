//
//  PlayerCasesTests.cpp
//
//  Imports from seeded databases of Strawberry and Vox, compared with what they gave before.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "common/tests/Fakes.h"
#include "plorg/StrawberryPreview.h"
#include "plorg/tests/Fixture.h"
#include "plorg/tests/OrganizerFakes.h"
#include "plorg/tests/PlayerCases.h"
#include "plorg/tests/TemporaryDatabase.h"

#include <algorithm>
#include <memory>
#include <string>
#include <utility>
#include <vector>

using namespace jl::plorg;
using namespace player_cases;

namespace {

class Sheet final : public StrawberrySubject {
public:
    Sheet(const std::string &sql, World &w)
        : db_(memoryDatabase(sql)), panel_(w), preview_({panel_.playlists, panel_.files, panel_.log, jl::path::Style::Posix}) {}

    void load() override { preview_.read(*db_); }
    size_t rows() override { return all().size(); }
    std::string row(size_t row) override {
        const auto [depth, item] = all().at(row);
        const auto tick = item->tick();
        return rowText(depth, item->isFolder, tick == StrawberryItem::Tick::On ? "on" : tick == StrawberryItem::Tick::Off ? "off" : "some", item->name, item->count());
    }
    std::string buttons() override { return buttonText(preview_.status(), preview_.toggleTitle(), preview_.canImport()); }
    void click(size_t row) override { preview_.click(*all().at(row).second); }
    void toggleAll() override { preview_.toggleAll(); }
    std::string chosen() override {
        std::string out;
        for (const FoundPlaylist &p : preview_.chosen()) out += chosenText(p.name, p.folder, p.tracks);
        return out;
    }

private:
    using Rows = std::vector<std::pair<size_t, StrawberryItem *>>;
    static void collect(const std::vector<std::unique_ptr<StrawberryItem>> &items, size_t depth, Rows &out) {
        for (const auto &item : items) {
            out.emplace_back(depth, item.get());
            collect(item->children, depth + 1, out);
        }
    }
    Rows all() const {
        Rows out;
        collect(preview_.top(), 0, out);
        return out;
    }

    std::unique_ptr<jl::Database> db_;
    organizer_cases::FakePanel panel_;
    StrawberryPreview preview_;
};

NodePtr node(const tree_cases::Spec &s) {
    const NodePtr out = makeNode(s.folder ? PlaylistNode::Kind::Folder : PlaylistNode::Kind::Playlist, s.name);
    out->expanded = s.expanded;
    for (const tree_cases::Spec &child : s.children) out->add(node(child));
    return out;
}

Forest forestOf(const Nodes &nodes) {
    Forest out;
    for (const NodePtr &n : nodes) out.push_back({n->isFolder(), n->expanded, n->name, forestOf(n->children())});
    return out;
}

class Vox final : public VoxSubject {
public:
    explicit Vox(World &w) : panel_(w) {}

    void setTree(const Forest &tree) override {
        for (const tree_cases::Spec &s : tree) panel_.tree.appendRoot(node(s));
        panel_.sync();
        panel_.tree.save();
    }
    void import(const std::string &sql, const std::string &selected) override {
        const TemporaryDatabase file(sql);
        const auto files = std::make_shared<jl::MemoryFiles>(panel_.clock);  // the path is one of the system's
        files->addFile(file.path, "");
        panel_.organizer.files = files;
        panel_.imports.importVox(file.path, PlaylistImports::folderFor(at(selected)));
        panel_.executor->runMain();
    }
    Forest tree() override { return forestOf(panel_.tree.roots()); }
    std::string savedTree() override { return panel_.saved->text; }

private:
    NodePtr at(const std::string &place) const {
        NodePtr out;
        const Nodes *level = &panel_.tree.roots();
        for (size_t i = 0; i < place.size();) {
            const size_t end = std::min(place.find('.', i), place.size());
            out = level->at(static_cast<size_t>(std::stoi(place.substr(i, end - i))));
            level = &out->children();
            i = end + 1;
        }
        return out;
    }

    organizer_cases::FakePanel panel_;
};

} // namespace

TEST(strawberryAsBefore) {
    checkFixture("strawberry.txt", kStrawberrySeeds, [](uint32_t seed) {
        return runStrawberry(seed, [](const std::string &sql, World &world) { return std::make_unique<Sheet>(sql, world); });
    });
}

TEST(voxAsBefore) {
    checkFixture("vox.txt", kVoxSeeds, [](uint32_t seed) { return runVox(seed, [](World &world) { return std::make_unique<Vox>(world); }); });
}
