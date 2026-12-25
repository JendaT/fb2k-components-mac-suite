//
//  OrganizerTests.cpp
//  foo_plorg
//
//  What the sequences of OrganizerCasesTests.cpp don't reach, or don't show as it is.
//

#include "common/tests/Check.h"
#include "plorg/OrganizerMenu.h"
#include "plorg/TreeDrag.h"
#include "plorg/tests/OrganizerFakes.h"

using namespace jl::plorg;
using namespace organizer_cases;

namespace {

NodePtr playlist(const char *name) { return makeNode(PlaylistNode::Kind::Playlist, name); }
NodePtr folder(const char *name) { return makeNode(PlaylistNode::Kind::Folder, name); }

struct ShownPrompts final : jl::Prompts {
    void ask(jl::Prompt p, std::function<void(int)>) override { shown.push_back(std::move(p)); }
    std::vector<jl::Prompt> shown;
};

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
