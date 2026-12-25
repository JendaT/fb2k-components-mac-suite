//
//  PlaylistTreeTests.cpp
//  foo_plorg
//
//  The tree model by itself: what it keeps, tells, saves and renames.
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "plorg/PathCodec.h"
#include "plorg/PlaylistTree.h"
#include "plorg/PlorgSettings.h"

#include <algorithm>
#include <functional>
#include <stdexcept>
#include <string>
#include <vector>

using namespace jl::plorg;
using Names = std::vector<std::string>;

namespace {

const std::string kSep(kPathSeparator);

struct Playlists final : PlaylistHost {
    Names names;
    std::function<void()> renaming;
    bool failing = false;
    size_t count() override { return names.size(); }
    std::string name(size_t index) override { return names[index]; }
    std::optional<size_t> find(const std::string &name) override {
        if (failing) throw std::runtime_error("no playlists");
        const auto found = std::find(names.begin(), names.end(), name);
        return found == names.end() ? std::nullopt : std::optional(static_cast<size_t>(found - names.begin()));
    }
    bool rename(size_t index, const std::string &name) override {
        if (renaming) renaming();
        names[index] = name;
        return true;
    }
};

struct File final : TreeFile {
    std::optional<std::string> text;
    int saves = 0;
    std::string path() override { return "tree.yaml"; }
    std::optional<std::string> load() override { return text; }
    void save(const std::string &t) override { text = t; saves++; }
};

struct Lines final : jl::Log {
    Names lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

struct Setup {
    std::shared_ptr<Playlists> playlists = std::make_shared<Playlists>();
    std::shared_ptr<File> file = std::make_shared<File>();
    std::shared_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>();
    std::unique_ptr<PlaylistTree> tree =
        std::make_unique<PlaylistTree>(PlaylistTree::Services{playlists, file, settings, log, executor});
};

NodePtr folder(const std::string &name, const Names &playlists = {}) {
    const NodePtr out = makeNode(PlaylistNode::Kind::Folder, name);
    for (const std::string &p : playlists) out->add(makeNode(PlaylistNode::Kind::Playlist, p));
    return out;
}
NodePtr playlist(const std::string &name) { return makeNode(PlaylistNode::Kind::Playlist, name); }

} // namespace

TEST(changesAreToldLaterAndSavedAtOnce) {
    Setup s;
    std::vector<TreeChange> told;
    const auto token = s.tree->changed.add([&](const TreeChange &c) { told.push_back(c); });
    const NodePtr a = playlist("A"), f = folder("F");
    s.tree->addRoot(a);
    s.tree->insertRoot(f, 99);
    CHECK_EQ(s.file->saves, 2);
    CHECK(told.empty());
    s.executor->runMain();
    CHECK(told.size() == 2 && told[1].node == f && told[1].index == 1);

    s.tree->move(a, f, -5);
    CHECK(f->children() == Nodes{a} && s.tree->roots() == Nodes{f});
    s.tree->removeRoot(a);                                         // not at the top: nothing happens
    CHECK_EQ(s.file->saves, 3);
    s.tree->move(a, nullptr, 0);
    CHECK(s.tree->roots() == (Nodes{a, f}) && !a->parent());
    s.tree->appendRoot(playlist("B"));
    CHECK_EQ(s.file->saves, 4);
    s.executor->runMain();
    CHECK_EQ(told.size(), size_t(4));
}

TEST(nothingIsToldAfterTheTreeIsGone) {
    Setup s;
    int told = 0;
    const auto token = s.tree->changed.add([&](const TreeChange &) { told++; });
    s.tree->addRoot(playlist("A"));
    s.tree.reset();
    s.executor->runMain();
    CHECK_EQ(told, 0);
}

TEST(savedTreeComesBack) {
    Setup s;
    s.tree->nodeFormat = "%node_name% (%count%)";
    const NodePtr f = folder("F \"x\"", {"P"});
    f->expanded = true;
    s.tree->addRoot(f);
    PlaylistTree other({s.playlists, s.file, s.settings, s.log, s.executor});
    other.load();
    CHECK_EQ(other.text(), s.tree->text());
    CHECK_EQ(other.nodeFormat, "%node_name% (%count%)");
    CHECK_EQ(s.log->lines.back(), "Loaded tree from tree.yaml");
}

TEST(firstStartImportsThePlaylists) {
    Setup s;
    s.playlists->names = {"A", "", "bad \xFF", "F" + kSep + "B"};
    s.tree->load();
    CHECK_EQ(s.tree->roots().size(), size_t(2));                   // names stay whole until sync() puts them in their folders
    CHECK_EQ(s.log->lines.back(), "Imported 4 existing playlists");
    s.tree->sync();
    CHECK_EQ(s.tree->roots().size(), size_t(2));
    CHECK_EQ(s.tree->findFolderAtPath("F")->childAt(0)->name, "B");
}

// The file can't be read, or holds no node: what is there is replaced.
TEST(unusableFileIsReplaced) {
    Setup s;
    s.file->text = "tree: []\n";
    s.playlists->names = {"A"};
    s.tree->load();
    CHECK_EQ(*s.file->text, "# Playlist Organizer Configuration\nnode_format: \"%node_name%\"\n\ntree:\n - playlist: \"A\"\n");
}

// Written by hand in an editor that puts a byte order mark at the start.
TEST(markBeforeTheTreeIsDropped) {
    Setup s;
    const std::string text = "\xEF\xBB\xBFtree:\n  - playlist: \"P\"\n";
    s.file->text = text;
    s.tree->load();
    CHECK(s.tree->roots().size() == 1 && s.tree->roots()[0]->name == "P");
    CHECK(s.file->saves == 0 && *s.file->text == text);
}

// It counts as unreadable; none of its names come in with wrong letters.
TEST(fileThatIsNotUtf8) {
    Setup s;
    s.file->text = "tree:\n  - playlist: \"Bj\xF6rk\"\n";
    s.playlists->names = {"A"};
    s.tree->load();
    CHECK(s.tree->roots().size() == 1 && s.tree->roots()[0]->name == "A");
    CHECK_EQ(s.file->saves, 1);
}

TEST(namesFollowTheSetting) {
    Setup s;
    const NodePtr f = folder("F \u00BB", {"P"});
    s.tree->addRoot(f);
    CHECK(!s.tree->foobarName(*f));
    CHECK_EQ(*s.tree->foobarName(*f->childAt(0)), "F \u00BB\u00BB" + kSep + "P");
    s.settings->setBool(settings::kPathEncodedNames, false);
    CHECK_EQ(*s.tree->foobarName(*f->childAt(0)), "P");
    CHECK(s.tree->findPlaylistForFoobarName("F \u00BB\u00BB" + kSep + "P") == f->childAt(0));
}

TEST(migrationThereAndBack) {
    Setup s;
    s.tree->addRoot(folder("F", {"P", "Gone"}));
    s.tree->addRoot(folder("G", {"P"}));
    s.playlists->names = {"P"};
    bool own = false;
    s.playlists->renaming = [&] { own = s.tree->ownRenameInProgress(); };
    s.tree->migrateToEncodedNames();
    CHECK(own && !s.tree->ownRenameInProgress());
    CHECK(s.playlists->names == Names{"F" + kSep + "P"});
    CHECK_EQ(s.tree->countCollisions(), int64_t(2));

    s.playlists->names.push_back("G" + kSep + "P");
    s.tree->migrateFromEncodedNames();
    CHECK(s.playlists->names == (Names{"P", "P (2)"}));
    CHECK_EQ(s.tree->roots()[1]->childAt(0)->name, "P (2)");
    CHECK_EQ(s.tree->migrationGeneration, uint64_t(2));
}

TEST(failedRenameEndsTheMark) {
    Setup s;
    s.playlists->names = {"P"};
    s.playlists->renaming = [] { throw std::runtime_error("refused"); };
    bool thrown = false;
    try { s.tree->renamePlaylist(0, "Q"); } catch (const std::exception &) { thrown = true; }
    CHECK(thrown && !s.tree->ownRenameInProgress());
    CHECK(!s.tree->renamePlaylist(0, ""));
}

TEST(repairRunsOnce) {
    Setup s;
    s.tree->addRoot(folder("F", {"P"}));
    const std::string twice = "F" + kSep + "F \u00BB\u00BB P";
    s.playlists->names = {twice};
    s.playlists->failing = true;
    s.tree->repairCorruptedNames();
    CHECK(!s.settings->getBool(settings::kNamesRepaired, false));  // the next start tries again
    s.playlists->failing = false;
    s.tree->repairCorruptedNames();
    CHECK(s.playlists->names == Names{twice});                     // not again in this session

    PlaylistTree next({s.playlists, s.file, s.settings, s.log, s.executor});
    next.load();
    next.repairCorruptedNames();
    CHECK(s.playlists->names == Names{"F" + kSep + "P"});
    CHECK(s.settings->getBool(settings::kNamesRepaired, false));
}

TEST(playlistsMadeElsewhere) {
    Setup s;
    int made = 0;
    PlaylistTree tree({s.playlists, s.file, s.settings, s.log, s.executor, [&](PlaylistNode::Kind kind, std::string name) {
                           made++;
                           return makeNode(kind, std::move(name));
                       }});
    tree.playlistCreated("F" + kSep + "P");
    tree.playlistCreated("F" + kSep + "P");
    CHECK_EQ(made, 2);
    CHECK_EQ(s.file->saves, 0);                                    // whoever reports it syncs and saves
    tree.playlistRenamed("F" + kSep + "P", "G" + kSep + "P");
    CHECK_EQ(made, 3);
    CHECK(tree.findFolderAtPath("F")->children().empty());
    CHECK_EQ(tree.findFolderAtPath("G")->childAt(0)->name, "P");
    tree.playlistRenamed("Unknown", "New");
    CHECK_EQ(s.file->saves, 1);
    tree.playlistDeleted("P");
    CHECK(tree.findFolderAtPath("G")->children().empty());
}

// The node is out of the tree then, and its playlist comes back at the next sync.
TEST(movingIntoAPlaylistLosesTheNode) {
    Setup s;
    const NodePtr a = playlist("A"), b = playlist("B");
    s.tree->addRoot(a);
    s.tree->addRoot(b);
    s.tree->move(a, b, 0);
    CHECK(s.tree->roots() == Nodes{b} && b->children().empty());
}
