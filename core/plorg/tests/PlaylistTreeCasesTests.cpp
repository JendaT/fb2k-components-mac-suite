//
//  PlaylistTreeCasesTests.cpp
//  foo_plorg
//
//  The tree model against tests/fixtures/playlist_tree.txt: a hash of all that a sequence of PlaylistTreeCases.h did.
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "plorg/PlaylistTree.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TreeText.h"
#include "plorg/tests/PlaylistTreeCases.h"

#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <stdexcept>
#include <string>

using namespace jl::plorg;
using namespace playlist_tree_cases;

namespace {

NodePtr node(const tree_cases::Spec &s) {
    const NodePtr out = makeNode(s.folder ? PlaylistNode::Kind::Folder : PlaylistNode::Kind::Playlist, s.name);
    out->expanded = s.expanded;
    for (const auto &child : s.children) out->add(node(child));
    return out;
}

Forest forestOf(const Nodes &nodes, const PlaylistNode *parent = nullptr) {
    Forest out;
    for (const NodePtr &n : nodes) {
        CHECK(n->parent() == parent);
        out.push_back({n->isFolder(), n->expanded, n->name, forestOf(n->children(), n.get())});
    }
    return out;
}

std::string writer(const Forest &tree) {
    Nodes roots;
    for (const auto &s : tree) roots.push_back(node(s));
    return treeText(roots, "%node_name%");
}

std::string placeOf(const NodePtr &node, const Nodes &level) {
    for (size_t i = 0; i < level.size(); i++) {
        if (level[i] == node) return std::to_string(i);
        const std::string below = placeOf(node, level[i]->children());
        if (!below.empty()) return std::to_string(i) + '.' + below;
    }
    return "";
}

struct FakePlaylists final : PlaylistHost {
    World &world;
    const PlaylistTree *tree = nullptr;
    explicit FakePlaylists(World &w) : world(w) {}
    size_t count() override { return world.playlists.size(); }
    std::string name(size_t index) override { return world.playlists[index]; }
    std::optional<size_t> find(const std::string &name) override {
        if (world.failing) throw std::runtime_error("no playlists");
        const size_t index = world.indexOf(name);
        return index == SIZE_MAX ? std::nullopt : std::optional(index);
    }
    bool rename(size_t index, const std::string &name) override { return world.rename(index, name, tree->ownRenameInProgress()); }
};

struct FakeFile final : TreeFile {
    World &world;
    explicit FakeFile(World &w) : world(w) {}
    std::string path() override { return "/config/foo_plorg.yaml"; }
    std::optional<std::string> load() override { return world.file; }
    void save(const std::string &text) override {
        world.file = text;
        world.note("saved " + tree_cases::hashed(text));
    }
};

struct WorldLog final : jl::Log {
    World &world;
    explicit WorldLog(World &w) : world(w) {}
    void line(std::string_view text) override { world.note("log [Plorg] " + std::string(text)); }
};

class Subject final : public PlaylistTreeSubject {
public:
    explicit Subject(World &world)
        : world_(world), playlists_(std::make_shared<FakePlaylists>(world)), settings_(jl::makeMemorySettings()),
          executor_(std::make_shared<jl::ManualExecutor>()),
          tree_({playlists_, std::make_shared<FakeFile>(world), settings_, std::make_shared<WorldLog>(world), executor_}) {
        playlists_->tree = &tree_;
        told_ = tree_.changed.add([this](const TreeChange &c) {
            world_.note("changed " + std::to_string(static_cast<int>(c.kind)) + ' ' + (c.node ? shown(c.node->name) : "-") + ' ' +
                        (c.index >= 0 ? std::to_string(c.index) : "-"));
        });
    }

    void load() override {
        settings_->setString(settings::kOldTree, world_.oldTree);
        with([&] { tree_.load(); });
    }
    void save() override { tree_.save(); }
    void sync() override { with([&] { tree_.sync(); }); }
    void repair() override { with([&] { tree_.repairCorruptedNames(); }); }
    void toEncoded() override { with([&] { tree_.migrateToEncodedNames(); }); }
    void fromEncoded() override { with([&] { tree_.migrateFromEncodedNames(); }); }
    void created(const std::string &name) override { with([&] { tree_.playlistCreated(name); }); }
    void renamed(const std::string &from, const std::string &to) override { with([&] { tree_.playlistRenamed(from, to); }); }
    void deleted(const std::string &name) override { tree_.playlistDeleted(name); }
    void addRoot(const std::string &name, bool folder) override { tree_.addRoot(made(name, folder)); }
    void insertRoot(const std::string &name, bool folder, int index) override { tree_.insertRoot(made(name, folder), index); }
    void removeAtRoot(const std::string &place) override { tree_.removeRoot(at(place)); }
    void move(const std::string &place, const std::string &parent, int index) override {
        tree_.move(at(place), parent.empty() ? nullptr : at(parent), index);
    }
    void setFormat(const std::string &format) override { tree_.nodeFormat = format; }
    void tellChanges() override { executor_->runMain(); }
    Forest tree() override { return forestOf(tree_.roots()); }
    Strings foobarNames() override {
        Strings out;
        with([&] { collectNames(tree_.roots(), out); });
        return out;
    }
    std::string find(const std::string &name) override { return placed(tree_.findPlaylistForFoobarName(name)); }
    std::string findFolder(const std::string &path) override { return placed(tree_.findFolderAtPath(path)); }
    int collisions() override { return static_cast<int>(tree_.countCollisions()); }
    int generation() override { return static_cast<int>(tree_.migrationGeneration); }
    std::string format() override { return tree_.nodeFormat; }

private:
    template <class F> void with(F work) {
        settings_->setBool(settings::kPathEncodedNames, world_.encoding);
        settings_->setBool(settings::kNamesRepaired, world_.repaired);
        work();
        world_.repaired = settings_->getBool(settings::kNamesRepaired, false);
    }
    void collectNames(const Nodes &nodes, Strings &out) {
        for (const NodePtr &n : nodes) {
            const auto name = tree_.foobarName(*n);
            CHECK(name.has_value() != n->isFolder());
            if (name) out.push_back(*name);
            collectNames(n->children(), out);
        }
    }
    static NodePtr made(const std::string &name, bool folder) { return node({folder, false, name, {}}); }
    NodePtr at(const std::string &place) {
        const Nodes *level = &tree_.roots();
        NodePtr out;
        for (size_t i = 0; i <= place.size();) {
            const size_t end = std::min(place.find('.', i), place.size());
            out = level->at(static_cast<size_t>(std::atoi(place.substr(i, end - i).c_str())));
            level = &out->children();
            i = end + 1;
        }
        return out;
    }
    std::string placed(const NodePtr &found) { return found ? placeOf(found, tree_.roots()) : "none"; }

    World &world_;
    std::shared_ptr<FakePlaylists> playlists_;
    std::shared_ptr<jl::SettingsStore> settings_;
    std::shared_ptr<jl::ManualExecutor> executor_;
    PlaylistTree tree_;
    decltype(PlaylistTree::changed)::Token told_;
};

} // namespace

TEST(recordedSequences) {
    std::ifstream file(JL_FIXTURES "/playlist_tree.txt", std::ios::binary);
    std::string line;
    int shownCases = 0;
    for (uint32_t seed = 0; seed < kSeeds; seed++) {
        std::getline(file, line);
        World world;
        Subject subject(world);
        const std::string result = run(seed, world, subject, writer);
        const std::string got = tree_cases::hashed(result) + ' ' + std::to_string(seed);
        CHECK_EQ(got, line);
        if (got != line && ++shownCases <= 2) std::printf("%u gave\n%s\n", seed, result.c_str());
    }
    CHECK(!std::getline(file, line));
}
