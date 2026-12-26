//
//  WatchCasesTests.cpp
//  foo_plorg
//
//  PlaylistWatch and PlaylistRoles against tests/fixtures/watch.txt: a hash of all that a sequence of WatchCases.h did.
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "plorg/PlaylistWatch.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TreeText.h"
#include "plorg/tests/WatchCases.h"

#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <string>
#include <utility>

using namespace jl::plorg;
using namespace watch_cases;

namespace {

NodePtr node(const tree_cases::Spec &s) {
    const NodePtr out = makeNode(s.folder ? PlaylistNode::Kind::Folder : PlaylistNode::Kind::Playlist, s.name);
    out->expanded = s.expanded;
    for (const auto &child : s.children) out->add(node(child));
    return out;
}
Forest forestOf(const Nodes &nodes) {
    Forest out;
    for (const NodePtr &n : nodes) out.push_back({n->isFolder(), n->expanded, n->name, forestOf(n->children())});
    return out;
}
std::string writer(const Forest &tree) {
    Nodes roots;
    for (const auto &s : tree) roots.push_back(node(s));
    return treeText(roots, "%node_name%");
}

struct Host final : PlaylistHost, PlaylistIds, PlaylistPlayer {
    explicit Host(World &w) : world(w) {}
    size_t count() override { return world.playlists.size(); }
    std::string name(size_t index) override { return world.playlists.at(index).name; }
    std::optional<size_t> find(const std::string &name) override {
        for (size_t i = 0; i < world.playlists.size(); i++) {
            if (world.playlists[i].name == name) return i;
        }
        return std::nullopt;
    }
    bool rename(size_t index, const std::string &name) override {
        const bool done = world.rename(index, name);
        if (done) renamed(index);
        return done;
    }
    bool available() override { return world.ids; }
    std::optional<jl::Uuid> at(size_t index) override {
        if (!world.ids || index >= world.playlists.size()) return std::nullopt;
        return jl::Uuid::parse(idText(world.playlists[index].id));
    }
    std::optional<size_t> find(const jl::Uuid &id) override {
        if (failing) throw std::runtime_error("no playlists");
        for (size_t i = 0; i < world.playlists.size(); i++) {
            if (at(i) == id) return i;
        }
        return std::nullopt;
    }
    bool isPlaying() override { return world.isPlaying; }
    std::optional<size_t> playlist() override { return world.playing; }

    World &world;
    std::function<void(size_t)> renamed;
    bool failing = false;
};

struct WorldFile final : TreeFile {
    explicit WorldFile(World &w) : world(w) {}
    std::string path() override { return ""; }
    std::optional<std::string> load() override { return world.file; }
    void save(const std::string &text) override { world.file = text; }
    World &world;
};
struct WorldLog final : jl::Log {
    explicit WorldLog(World &w) : world(w) {}
    void line(std::string_view text) override {
        // The tree's own lines are PlaylistTreeCases.h's.
        for (const char *ours : {"Rename not followed", "Playlists removed", "Can't put"}) {
            if (text.starts_with(ours)) lines.push_back("log [Plorg] " + std::string(text));
        }
    }
    World &world;
    Strings lines;
};

class Subject final : public WatchSubject {
public:
    explicit Subject(World &w) : world_(w) {
        host->renamed = [this](size_t index) { watch.playlistRenamed(index, world_.playlists[index].name); };
        active_ = watch.activeChanged.add([this](size_t index) { world_.note("active " + std::to_string(index)); });
        playing_ = watch.playingChanged.add([this](const auto &name) { world_.note(name ? "playing " + shown(*name) : "playing nothing"); });
        roles_ = roles_part.changed.add([this] { world_.note("roles"); });
    }
    void start() override {
        store();
        tree_.load();
        tree_.repairCorruptedNames();
        watch.start();
        roles_part.place();
        back();
    }
    void activated(size_t index) override { watch.playlistActivated(index); }
    void created(size_t index) override { watch.playlistCreated(index, world_.playlists[index].name); }
    void renamed(size_t index) override { watch.playlistRenamed(index, world_.playlists[index].name); }
    void removed(size_t before, size_t after) override { watch.playlistsRemoved(before, after); }
    void newTrack() override { watch.trackStarted(); }
    void stopped(Stop reason) override {
        if (reason != Stop::StartingAnother && reason != Stop::ShuttingDown) watch.playbackStopped();
    }
    void settingChanged(const std::string &) override { roles_part.keyChanged()(); }
    void renameOurselves(size_t index, const std::string &name) override { tree_.renamePlaylist(index, name); }
    void countMigration() override { tree_.migrationGeneration++; }
    void runMain() override {
        store();
        executor_->runMain();
        back();
        for (const std::string &line : std::exchange(log_->lines, {})) world_.note(line);
    }
    Forest tree() override { return forestOf(tree_.roots()); }
    std::map<std::string, int> roles() override {
        std::map<std::string, int> out;
        for (const auto &[name, role] : roles_part.byName()) out[name] = static_cast<int>(role);
        return out;
    }

private:
    void store() {
        settings_->setBool(settings::kPathEncodedNames, world_.encoding);
        for (const auto &[key, value] : world_.numbers) settings_->setInt(key, value);
        for (const auto &[key, value] : world_.texts) settings_->setString(key, value);
    }
    void back() { world_.texts[kPlaced] = settings_->getString(kPlaced, ""); }

    World &world_;

public:
    std::shared_ptr<Host> host = std::make_shared<Host>(world_);

private:
    std::shared_ptr<jl::SettingsStore> settings_ = jl::makeMemorySettings();
    std::shared_ptr<jl::ManualExecutor> executor_ = std::make_shared<jl::ManualExecutor>();
    std::shared_ptr<WorldLog> log_ = std::make_shared<WorldLog>(world_);
    PlaylistTree tree_{{host, std::make_shared<WorldFile>(world_), settings_, log_, executor_}};

public:
    PlaylistRoles roles_part{{tree_, host, host, settings_, log_, executor_}};
    PlaylistWatch watch{{tree_, roles_part, host, host, host, log_, executor_}};

private:
    decltype(PlaylistWatch::activeChanged)::Token active_;
    decltype(PlaylistWatch::playingChanged)::Token playing_;
    decltype(PlaylistRoles::changed)::Token roles_;
};

World browsing() {
    World world;
    world.playlists = {{"A", 0}, {"B", 1}, {"C", 2}};
    world.file = writer({{false, false, "A", {}}, {false, false, "B", {}}, {false, false, "C", {}}});
    world.numbers[kMode] = 1;
    return world;
}

} // namespace

TEST(recordedSequences) {
    std::ifstream file(JL_FIXTURES "/watch.txt", std::ios::binary);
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

TEST(rolesAtTheTopOnce) {
    World world = browsing();
    world.texts[kBrowser] = idText(2);
    world.texts[kNowPlaying] = idText(1);
    Subject subject(world);
    subject.start();
    CHECK_EQ(shown(subject.tree()), "(\"C\" \"B\" \"A\")");
    CHECK_EQ(world.texts[kPlaced], idText(2) + ' ' + idText(1));
    CHECK(subject.roles() == (std::map<std::string, int>{{"C", 1}, {"B", 2}}));

    // Another Now Playing goes behind the Browser; the old one stays where it is.
    world.texts[kNowPlaying] = idText(0);
    subject.settingChanged(kNowPlaying);
    subject.runMain();
    CHECK_EQ(shown(subject.tree()), "(\"C\" \"A\" \"B\")");
    world.texts[kNowPlaying] = idText(1);
    subject.settingChanged(kNowPlaying);
    subject.runMain();
    CHECK_EQ(shown(subject.tree()), "(\"C\" \"A\" \"B\")");
}

TEST(nothingAfterStop) {
    World world = browsing();
    Subject subject(world);
    subject.start();
    world.texts[kBrowser] = idText(2);
    subject.settingChanged(kBrowser);
    subject.roles_part.stop();
    subject.runMain();
    CHECK_EQ(shown(subject.tree()), "(\"A\" \"B\" \"C\")");
}

TEST(failingHost) {
    World world = browsing();
    world.texts[kBrowser] = idText(2);
    Subject subject(world);
    subject.host->failing = true;
    subject.start();
    subject.host->failing = false;
    subject.runMain();
    CHECK(world.log.find("log [Plorg] Can't put SimPlaylist's Browser and Now Playing at the top") != std::string::npos);
    CHECK_EQ(world.texts[kPlaced], "");
}

// Texts that aren't UTF-8, which foobar2000 can hold in names from old versions.
TEST(namesThatCantBeShown) {
    World world = browsing();
    world.playlists[1].name = "B\xFF";
    world.playing = 1;
    world.texts[kBrowser] = idText(1);
    Subject subject(world);
    subject.start();
    subject.newTrack();
    subject.created(1);
    subject.renamed(1);
    subject.runMain();
    CHECK_EQ(world.log, "playing nothing\n");
    CHECK(subject.roles().empty());
    CHECK_EQ(shown(subject.tree()), "(\"A\" \"B\" \"C\")");
}
