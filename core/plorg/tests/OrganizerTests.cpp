//
//  OrganizerTests.cpp
//  foo_plorg
//
//  What the sequences of OrganizerCasesTests.cpp don't reach, or don't show as it is.
//

#include "common/tests/Check.h"
#include "plorg/DeadbeefPlaylists.h"
#include "plorg/OrganizerMenu.h"
#include "plorg/TreeDrag.h"
#include "plorg/tests/OrganizerFakes.h"

#include <algorithm>

using namespace jl::plorg;
using namespace organizer_cases;

namespace {

NodePtr playlist(const char *name) { return makeNode(PlaylistNode::Kind::Playlist, name); }
NodePtr folder(const char *name) { return makeNode(PlaylistNode::Kind::Folder, name); }

struct ShownPrompts final : jl::Prompts {
    void ask(jl::Prompt p, std::function<void(int)> onMain) override {
        shown.push_back(std::move(p));
        waiting.push_back(std::move(onMain));
    }
    void answer(int button) {  // to the oldest question
        const auto onMain = waiting.at(0);
        waiting.erase(waiting.begin());
        if (onMain) onMain(button);
    }
    std::vector<jl::Prompt> shown;
    std::vector<std::function<void(int)>> waiting;
};

const std::string kId = "0A1B2C3D-0000-4000-8000-000000000001", kOtherId = "0A1B2C3D-0000-4000-8000-000000000002";
constexpr auto kWindows = jl::path::Style::Windows;
const std::string kWindowsProfile = "C:\\Users\\me\\foobar2000-v2";

std::shared_ptr<ShownPrompts> prompts(FakePanel &panel) {
    const auto out = std::make_shared<ShownPrompts>();
    panel.organizer.prompts = out;
    return out;
}

std::string profileFile(FakePanel &panel, const std::string &name) { return panel.organizer.in(panel.profile, name); }
std::string textOf(FakePanel &panel, const std::string &path) {
    const auto text = panel.organizer.text(path);
    return text ? text.value() : "-";
}

// The tracks that the old organizer's playlist A gets.
Strings imported(FakePanel &panel, const std::string &fplite, const FolderMapping &mapping) {
    const std::string lists = "C:\\old\\playlists-v2.0";
    panel.files->addFile("C:\\old\\theme.fth", "<P>0-A\n");
    panel.files->addFile(lists + "\\index.txt", kId + ":A\n");
    panel.files->addFile(lists + "\\playlist-" + kId + ".fplite", fplite);
    panel.imports.importOldOrganizer("C:\\old\\theme.fth", lists, mapping, nullptr);
    return panel.world.playlists.at(0).tracks;
}

std::string dbplWith(const Strings &paths) {
    std::string out = std::string("DBPL\x01\x02", 6) + static_cast<char>(paths.size()) + std::string(3, '\0');
    for (const std::string &p : paths) out += std::string("\x04\0:URI", 6) + static_cast<char>(p.size()) + '\0' + p;
    return out;
}

const jl::MenuItem *submenuNamed(const std::vector<jl::MenuItem> &menu, const std::string &title) {
    const auto found = std::ranges::find(menu, title, &jl::MenuItem::title);
    return found == menu.end() ? nullptr : &*found;
}
bool has(const std::vector<jl::MenuItem> &menu, OrganizerCommand command) {
    return std::ranges::find(menu, static_cast<int>(command), &jl::MenuItem::id) != menu.end();
}

} // namespace

TEST(nameWithNoFreeNumber) {
    World world;
    FakePanel panel(world);
    world.playlists.push_back({"A", {}});
    for (int i = 1; i <= 100; i++) world.playlists.push_back({"A [" + std::to_string(i) + "]", {}});
    panel.files->addFile("/home/theme.fth", "<P>0-A\n");
    panel.imports.importOldOrganizer("/home/theme.fth", "/home/playlists-v2.0", {}, nullptr);
    CHECK_EQ(world.playlists.back().name, "A [1735787045]");
}

TEST(summaryOfAnImport) {
    World world;
    FakePanel panel(world);
    const auto prompts = std::make_shared<ShownPrompts>();
    panel.organizer.prompts = prompts;
    panel.files->addFile("/home/theme.fth", "<P>0-A\n");
    panel.files->addFile("/home/lists/index.txt", "0A1B2C3D-0000-4000-8000-000000000001:A\n");
    panel.files->addFile("/home/lists/playlist-0A1B2C3D-0000-4000-8000-000000000001.fplite", "/library/gone.flac\n");
    panel.imports.importOldOrganizer("/home/theme.fth", "/home/lists", {}, nullptr);
    CHECK_EQ(prompts->shown.size(), 1u);
    CHECK_EQ(prompts->shown.at(0).message,
             "Playlists processed: 1\nTracks added: 1\nTracks found on disk: 0\nTracks missing: 1\n\nPlaylists with missing tracks:\n  A: 1 missing\n\n"
             "Missing tracks are kept in playlists - use SimPlaylist to refresh metadata after fixing paths.");
}

TEST(waitingOverANodeThatGoes) {
    World world;
    FakePanel panel(world);
    std::vector<TreeDrag::Waited> waited;
    TreeDrag drag(panel.organizer, panel.executor,
                  {[](const NodePtr &) { return false; }, [](const NodePtr &) {}, [&](TreeDrag::Waited w) { waited.push_back(w); }});
    const NodePtr top = folder("Folder"), inside = playlist("A");
    top->add(inside);
    panel.tree.appendRoot(top);
    const auto noRows = [] { return std::nullopt; };
    (void)drag.over(TreeDrag::Payload::Tracks, inside, false, noRows);
    top->remove(inside);
    panel.executor->advance(kHoverDelay);
    (void)drag.over(TreeDrag::Payload::Tracks, top, false, noRows);
    panel.executor->advance(kHoverDelay - jl::Millis(1));
    CHECK_EQ(waited.size(), 1u);
    panel.executor->advance(jl::Millis(1));
    CHECK(waited == (std::vector{TreeDrag::Waited::Gone, TreeDrag::Waited::Folder}));
    CHECK(top->expanded);

    // What was expanded is saved once the drag is over.
    CHECK_EQ(panel.saved->text, "");
    drag.ended();
    CHECK(!panel.saved->text.empty());
    CHECK(!drag.holdsSelection() && !drag.inProgress());
}

// A share's folder can come from a playlist as a path that isn't one here.
TEST(relativePathsAreNoFiles) {
    World world;
    FakePanel panel(world);
    panel.files->addFile("/home/theme.fth", "<P>0-A\n");
    panel.files->addFile("/home/lists/index.txt", "0A1B2C3D-0000-4000-8000-000000000001:A\n");
    panel.files->addFile("/home/lists/playlist-0A1B2C3D-0000-4000-8000-000000000001.fplite", "music/one.flac\n");
    panel.imports.importOldOrganizer("/home/theme.fth", "/home/lists", {}, nullptr);
    CHECK(world.log.find("0 found, 1 missing") != std::string::npos);
    CHECK_EQ(world.playlists.at(0).tracks.at(0), "music/one.flac");
}

TEST(unlinking) {
    const jl::Prompt q = unlinkQuestion(*playlist("Folder \xC2\xBB A"));
    CHECK_EQ(q.title, "Unlink \xE2\x80\x9C" "A\xE2\x80\x9D from Traktor?");
    CHECK_EQ(q.message, "Neither playlist is changed.");
    CHECK(q.buttons == (std::vector<std::string>{"Unlink", "Cancel"}));
}

// --- The check for damaged playlists

// Two panels ask for a check. The second must not offer, and so remove, what the first has removed.
TEST(checksWaitForTheAnswer) {
    World world;
    world.encoding = false;
    world.playlists = {{"A", {}}};
    FakePanel panel(world);
    panel.sync();
    const auto asked = prompts(panel);
    const NodePtr first = folder("F1"), second = folder("F2");
    first->add(playlist("A"));
    second->add(playlist("A"));
    panel.tree.appendRoot(first);
    panel.tree.appendRoot(second);
    panel.files->addFile(profileFile(panel, "playlists-v2.0/index.txt"), kId + ":A\n");
    panel.files->addFile(profileFile(panel, "playlists-v2.0/playlist-" + kId + ".fplite"), "");

    int removed = 0;
    panel.check.check(false, [&] { removed++; });
    panel.check.check(false, [&] { removed += 10; });
    CHECK_EQ(asked->shown.size(), 1u);
    CHECK_EQ(asked->shown.at(0).title, "Found 1 Playlist Issue");
    asked->answer(0);
    CHECK_EQ(removed, 1);
    CHECK_EQ(asked->shown.size(), 2u);
    CHECK_EQ(asked->shown.at(1).title, "Playlists Removed");
    asked->answer(0);
    CHECK_EQ(asked->shown.size(), 2u);
    CHECK(first->children().empty());
    CHECK_EQ(second->children().size(), 1u);

    // Nor does an open question keep a later check from being made.
    panel.check.check(true, nullptr);
    CHECK_EQ(asked->shown.back().title, "No Issues Found");
    panel.check.check(true, nullptr);
    CHECK_EQ(asked->shown.size(), 3u);
    asked->answer(0);
    CHECK_EQ(asked->shown.size(), 4u);
}

TEST(cancelledCheckAsksAgain) {
    World world;
    FakePanel panel(world);
    const auto asked = prompts(panel);
    panel.files->addFile(profileFile(panel, "playlists-v2.0/index.txt"), kId + ":A\n");
    panel.check.check(false, nullptr);
    panel.check.check(false, nullptr);
    asked->answer(1);
    CHECK_EQ(asked->shown.size(), 2u);
    CHECK_EQ(asked->shown.at(1).message, asked->shown.at(0).message);
}

TEST(crashOfAnEarlierNameOfAnId) {
    World world;
    FakePanel panel(world);
    const auto asked = prompts(panel);
    panel.files->addFile(profileFile(panel, "playlists-v2.0/index.txt"), kId + ":A\n" + kId + ":B\n");
    panel.files->addFile(profileFile(panel, "playlists-v2.0/playlist-" + kId + ".fplite"), "file:///library/one.flac\n");
    panel.files->addFile(profileFile(panel, "plorg_crash_marker.txt"), "A");
    panel.check.check(false, nullptr);
    CHECK_EQ(textOf(panel, profileFile(panel, "plorg_bad_playlists.txt")), kId);
    CHECK(asked->shown.at(0).message.find("\n- A (Caused crash on previous run)\n- B (Previously caused crash)\n") != std::string::npos);
}

TEST(crashOfANameWithTwoIds) {
    World world;
    FakePanel panel(world);
    const auto asked = prompts(panel);
    panel.files->addFile(profileFile(panel, "playlists-v2.0/index.txt"), kId + ":A\n" + kOtherId + ":A\n");
    panel.files->addFile(profileFile(panel, "plorg_crash_marker.txt"), "A");
    panel.check.check(false, nullptr);
    CHECK_EQ(textOf(panel, profileFile(panel, "plorg_bad_playlists.txt")), kOtherId);
}

// Playable, but taken for damage.
TEST(otherLocationsCountAsDamage) {
    World world;
    FakePanel panel(world);
    const auto asked = prompts(panel);
    panel.files->addFile(profileFile(panel, "playlists-v2.0/index.txt"), kId + ":A\n");
    panel.files->addFile(profileFile(panel, "playlists-v2.0/playlist-" + kId + ".fplite"), "tidal://track/1\n");
    panel.check.check(false, nullptr);
    CHECK_EQ(asked->shown.size(), 1u);
    CHECK(asked->shown.at(0).message.find("- A (Invalid format (Windows paths from bad import))") != std::string::npos);
}

// If foobar2000 crashes in the count, the file has to be there already.
TEST(markerIsThereDuringTheCount) {
    World world;
    world.playlists = {{"A", {"/library/one.flac"}}, {"B", {}}};
    FakePanel panel(world);
    (void)panel.files->makeFolder(panel.profile, true);
    const std::string marker = profileFile(panel, "plorg_crash_marker.txt");
    Strings during;
    panel.playlists->counting = [&] { during.push_back(textOf(panel, marker)); };
    CHECK_EQ(panel.check.trackCount("A"), 1);
    CHECK_EQ(panel.check.trackCount("B"), 0);
    CHECK(during == (Strings{"A", "B"}));
    CHECK(!panel.organizer.exists(marker));
}

TEST(damageInAWindowsProfile) {
    World world;
    world.encoding = false;
    world.playlists = {{"A", {}}};
    FakePanel panel(world, kWindows, kWindowsProfile);
    panel.sync();
    const auto asked = prompts(panel);
    panel.tree.appendRoot(playlist("A"));
    const std::string lists = kWindowsProfile + "\\playlists-v2.0\\", file = "playlist-" + kId + ".fplite";
    panel.files->addFile(lists + "index.txt", kId + ":A\n" + kOtherId + ":B\n");
    panel.files->addFile(lists + file, "C:\\one.flac\n");
    panel.files->addFile(lists + "playlist-" + kOtherId + ".fplite", "file://C:\\one.flac\n");
    Strings during;
    panel.playlists->counting = [&] { during.push_back(textOf(panel, kWindowsProfile + "\\plorg_crash_marker.txt")); };
    (void)panel.check.trackCount("A");
    CHECK(during == Strings{"A"});
    panel.check.check(false, nullptr);
    CHECK_EQ(asked->shown.at(0).title, "Found 1 Playlist Issue");
    asked->answer(0);
    CHECK(panel.tree.roots().empty());
    CHECK_EQ(textOf(panel, lists + "index.txt"), kOtherId + ":B");
    CHECK(!panel.organizer.exists(lists + file));
    CHECK_EQ(textOf(panel, lists + "backup_corrupted_2025-01-02_030405\\" + file), "C:\\one.flac\n");
}

// --- Imports with Windows paths

TEST(oldPathsStayOnWindows) {
    World world;
    FakePanel panel(world, kWindows, kWindowsProfile);
    panel.files->addFile("C:\\Music\\one.flac", "music");
    const Strings tracks = imported(panel, "file://C:\\Music\\one.flac\nfile://\\\\nas\\music\\two.flac\nC:/x.flac\nD:\\y.flac\n/unix.flac\nhttp://radio.example/\n..\\z.flac\n", {});
    CHECK(tracks == (Strings{"file://C:\\Music\\one.flac", "file://\\\\nas\\music\\two.flac", "file://C:\\x.flac", "file://D:\\y.flac", "/unix.flac",
                             "http://radio.example/"}));
    CHECK(world.log.find("1 found, 5 missing") != std::string::npos);
}

TEST(oldPathsMappedOnWindows) {
    const std::string fplite = "file://C:\\Music\\one.flac\nc:\\two.flac\nD:\\three.flac\n\\\\NAS\\music\\a\\four.flac\n\\\\nas\\music2\\five.flac\n"
                               "..\\Downloads\\six.flac\nE:\\seven.flac\n";
    const Strings expected = {"file://F:\\New\\Music\\one.flac", "file://F:\\New\\two.flac", "file://D:\\three.flac",
                              "file://\\\\new\\share\\a\\four.flac", "file://\\\\nas\\music2\\five.flac", "file://G:\\Rest\\six.flac",
                              "file://E:\\seven.flac"};
    for (const char *mapped : {"F:\\New", "F:/New/"}) {
        World world;
        FakePanel panel(world, kWindows, kWindowsProfile);
        const Strings tracks = imported(panel, fplite, {{{"C:", mapped}, {"E:", ""}, {"\\\\nas\\music", "\\\\new\\share"}}, "G:\\Rest"});
        CHECK(tracks == expected);
    }
}

TEST(oldPathsElsewhere) {
    const std::string fplite = "file://C:\\Music\\one.flac\n\\\\nas\\music\\two.flac\nD:\\x.flac\n";
    World world;
    WorldLog log(world);
    CHECK(oldPlaylistTracks(fplite, {}, jl::path::Style::Posix, log).empty());
    CHECK(oldPlaylistTracks(fplite, {{{"C:", "/c"}, {"\\\\nas", "/nas"}}, "/rest"}, jl::path::Style::Posix, log) ==
          (Strings{"/c/Music/one.flac", "/nas/music/two.flac", "/rest/x.flac"}));
}

TEST(deadbeefTracksByStyle) {
    const std::string data = dbplWith({"C:\\one.flac", "\\\\nas\\music\\two.flac", "/three.flac", "four.flac", "http://radio.example/"});
    const jl::ByteView bytes(reinterpret_cast<const uint8_t *>(data.data()), data.size());
    World world;
    WorldLog log(world);
    CHECK(deadbeefTracks(bytes, "", kWindows, log) == (Strings{"C:\\one.flac", "\\\\nas\\music\\two.flac"}));
    CHECK(deadbeefTracks(bytes, "", jl::path::Style::Posix, log) == Strings{"/three.flac"});
}

TEST(deadbeefOnWindows) {
    World world;
    FakePanel panel(world, kWindows, kWindowsProfile);
    const auto asked = prompts(panel);
    CHECK(!panel.imports.importDeadbeef("C:\\deadbeef", "%APPDATA%\\deadbeef", nullptr));
    CHECK_EQ(asked->shown.at(0).message, "Could not find DeaDBeeF playlists at %APPDATA%\\deadbeef\\playlists");
    panel.files->addFile("C:\\deadbeef\\config", "playlist.tab.00000 Jazz\n");
    panel.files->addFile("C:\\deadbeef\\playlists\\0.dbpl", dbplWith({"C:\\one.flac"}));
    CHECK(panel.imports.importDeadbeef("C:\\deadbeef", "", nullptr));
    CHECK_EQ(world.playlists.at(0).name, "Jazz");
    CHECK(world.playlists.at(0).tracks == Strings{"C:\\one.flac"});
}

TEST(dropsWithWindowsPaths) {
    World world;
    world.encoding = false;
    world.playlists = {{"A", {}}};
    FakePanel panel(world, kWindows, kWindowsProfile);
    panel.sync();
    const NodePtr target = playlist("A");
    panel.tree.appendRoot(target);
    CHECK(dropFiles(panel.organizer, target, {"C:\\one.flac", "\\\\nas\\music\\two.flac"}));
    CHECK(dropTracks(panel.organizer, target, {{"file://C:\\three.flac", 2}}, true));
    CHECK(world.playlists.at(0).tracks == (Strings{"C:\\one.flac", "\\\\nas\\music\\two.flac", "file://C:\\three.flac#2"}));
}

// --- What foobar2000 is told

TEST(onlyDroppedTracksAreSelected) {
    World world;
    world.encoding = false;
    FakePanel panel(world, kWindows, kWindowsProfile);
    panel.sync();
    (void)imported(panel, "C:\\one.flac\n", {});
    CHECK(panel.playlists->selected == std::vector<bool>{false});
    CHECK(dropTracks(panel.organizer, panel.tree.roots().at(0), {{"file://C:\\two.flac", 0}}, true));
    CHECK(panel.playlists->selected == (std::vector<bool>{false, true}));
}

// The callbacks for playlists that were made or renamed before it are then out of date.
TEST(movesAndRenamesBeginAGeneration) {
    for (const bool encoding : {true, false}) {
        World world;
        world.encoding = encoding;
        FakePanel panel(world);
        panel.sync();
        const NodePtr top = folder("F"), inside = playlist("A");
        panel.tree.appendRoot(top);
        panel.tree.appendRoot(inside);
        const auto start = panel.tree.migrationGeneration;
        panel.commands.move({"A"}, top, 0);
        CHECK_EQ(panel.tree.migrationGeneration - start, encoding ? 1u : 0u);
        (void)panel.commands.rename(top, "G");
        CHECK_EQ(panel.tree.migrationGeneration - start, encoding ? 2u : 0u);
        (void)panel.commands.rename(inside, "B");
        CHECK_EQ(panel.tree.migrationGeneration - start, encoding ? 2u : 0u);
    }
}

// --- The menu

TEST(menuWithoutWhatIsForTheMac) {
    const auto plain = organizerMenu({});
    CHECK(submenuNamed(plain, "Tools") == nullptr);
    CHECK_EQ(submenuNamed(plain, "Import")->children.size(), 6u);
    CHECK(!has(submenuNamed(plain, "Import")->children, OrganizerCommand::ImportVox));

    const auto all = organizerMenu({.voxImport = true, .volumeRepair = true});
    CHECK(has(submenuNamed(all, "Import")->children, OrganizerCommand::ImportVox));
    CHECK(has(submenuNamed(all, "Tools")->children, OrganizerCommand::RepairVolumes));
}
