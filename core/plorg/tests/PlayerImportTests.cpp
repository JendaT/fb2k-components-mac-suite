//
//  PlayerImportTests.cpp
//
//  The databases of other players that can't be read, their files on Windows, and the export of the tree.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "plorg/OrganizerMenu.h"
#include "plorg/StrawberryPreview.h"
#include "plorg/tests/OrganizerFakes.h"
#include "plorg/tests/TemporaryDatabase.h"

#include <cstdio>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

using namespace jl::plorg;
using organizer_cases::FakePanel;
using organizer_cases::World;

namespace {

using Strings = std::vector<std::string>;

const std::string kStrawberry = "CREATE TABLE playlists(name, ui_path, ui_order);"
                                "CREATE TABLE songs(url);"
                                "CREATE TABLE playlist_items(playlist, collection_id);";

StrawberryPreview previewOf(FakePanel &panel) {
    return StrawberryPreview({panel.playlists, panel.files, panel.log, panel.style});
}

// Files there are the system's, for SQLite.
struct NativePanel : FakePanel {
    explicit NativePanel(World &w) : FakePanel(w, jl::path::kNative) {}
};

void overwrite(const std::string &path, const std::string &text) {
    std::FILE *file = std::fopen(path.c_str(), "wb");
    CHECK(file != nullptr);
    if (!file) return;
    std::fwrite(text.data(), 1, text.size(), file);
    std::fclose(file);
}

struct Throwing final : PlaylistHost {
    size_t count() override { return 3; }
    std::string name(size_t index) override {
        if (index == 1) throw std::runtime_error("name");
        return index == 0 ? "A" : "B";
    }
    std::optional<size_t> find(const std::string &) override { return std::nullopt; }
    bool rename(size_t, const std::string &) override { return false; }
};

} // namespace

TEST(strawberryFromItsFile) {
    World world;
    NativePanel panel(world);
    const TemporaryDatabase file(kStrawberry + "INSERT INTO playlists VALUES('A', 'F', 1);");
    CHECK(!panel.imports.hasStrawberry(file.path));
    panel.executor->runMain();
    CHECK_EQ(world.log, "ask \"Strawberry Not Found\" \"Could not find Strawberry database at the expected location.\" [\"OK\"] ! []\n");

    StrawberryPreview missing = previewOf(panel);
    CHECK_EQ(missing.status(), "Loading...");
    CHECK(missing.canImport());
    missing.load(file.path);
    CHECK_EQ(missing.status(), "Strawberry database not found");
    CHECK(!missing.canImport());
    CHECK_EQ(missing.toggleTitle(), "Select All");
    missing.toggleAll();
    CHECK_EQ(missing.status(), "0 of 0 playlists selected (0 tracks)");
    CHECK_EQ(missing.toggleTitle(), "Deselect All");

    panel.files->addFile(file.path, "");
    CHECK(panel.imports.hasStrawberry(file.path));
    StrawberryPreview preview = previewOf(panel);
    preview.load(file.path);
    CHECK_EQ(preview.status(), "1 playlists, 0 tracks");
    CHECK_EQ(preview.top().size(), 1u);
    CHECK_EQ(preview.top().at(0)->children.at(0)->playlist.folder, "F");
}

TEST(strawberryFileThatIsNone) {
    World world;
    NativePanel panel(world);
    const TemporaryDatabase file("");
    panel.files->addFile(file.path, "");
    overwrite(file.path, std::string(2000, 'x'));
    StrawberryPreview junk = previewOf(panel);
    junk.load(file.path);
    CHECK_EQ(junk.status(), "Failed to read Strawberry database");
    CHECK(!junk.canImport());
    CHECK_EQ(world.log, "> \"[Plorg] Strawberry import: failed to query playlists: file is not a database\"\n");

    // It went after it was seen.
    world.log.clear();
    std::remove(file.path.c_str());
    StrawberryPreview gone = previewOf(panel);
    gone.load(file.path);
    CHECK_EQ(gone.status(), "Failed to open database");
    CHECK_EQ(world.log, "");
}

TEST(voxFileThatIsNone) {
    World world;
    NativePanel panel(world);
    const TemporaryDatabase file("");
    CHECK(!panel.imports.importVox(file.path, nullptr));
    panel.executor->runMain();
    CHECK_EQ(world.log, "ask \"Vox Not Found\" \"Could not find Vox database at ~/Library/Containers/com.coppertino.Vox\" [\"OK\"] ! []\n");

    world.log.clear();
    panel.files->addFile(file.path, "");
    overwrite(file.path, std::string(2000, 'x'));
    CHECK(!panel.imports.importVox(file.path, nullptr));
    std::remove(file.path.c_str());
    CHECK(!panel.imports.importVox(file.path, nullptr));
    CHECK_EQ(world.log, "> \"[Plorg] Failed to query Vox playlists\"\n> \"[Plorg] Failed to open Vox database\"\n");
    CHECK_EQ(panel.saved->text, "");
}

// Behind a name that can't be read, foobar2000's playlists count as missing and are offered again.
TEST(unreadableNameHidesTheRest) {
    const std::string sql = kStrawberry + "INSERT INTO playlists VALUES('A', '', 1), ('B', '', 2);";
    World world;
    world.playlists = {{"A", {}}, {"bad \xFF", {}}, {"B", {}}};
    FakePanel panel(world);
    StrawberryPreview preview = previewOf(panel);
    preview.read(*memoryDatabase(sql));
    CHECK_EQ(preview.status(), "1 playlists, 0 tracks (1 already exist)");
    CHECK_EQ(preview.top().at(0)->name, "B");

    StrawberryPreview other({std::make_shared<Throwing>(), panel.files, panel.log, jl::path::Style::Posix});
    other.read(*memoryDatabase(sql));
    CHECK_EQ(other.status(), "1 playlists, 0 tracks (1 already exist)");
    CHECK_EQ(world.log, "");
}

// The name in foobar2000 has the folder in it, but it is the bare one that is looked for.
TEST(importedIntoAFolderIsOfferedAgain) {
    const std::string sql = kStrawberry + "INSERT INTO playlists VALUES('A', 'Jazz', 1), ('B', '', 2);";
    World world;
    FakePanel panel(world);
    StrawberryPreview first = previewOf(panel);
    first.read(*memoryDatabase(sql));
    panel.imports.importStrawberry(first.chosen(), nullptr);
    CHECK_EQ(world.playlists.size(), 2u);
    CHECK_EQ(world.playlists.at(0).name, "Jazz \xC2\xBB A");
    StrawberryPreview second = previewOf(panel);
    second.read(*memoryDatabase(sql));
    CHECK_EQ(second.status(), "1 playlists, 0 tracks (1 already exist)");
}

// foobar2000's playlist gets the bare name, so the row in the folder doesn't lead to it.
TEST(voxIntoAFolderLosesItsPlaylist) {
    World world;
    NativePanel panel(world);
    const NodePtr folder = makeNode(PlaylistNode::Kind::Folder, "Jazz");
    panel.tree.appendRoot(folder);
    const TemporaryDatabase file("CREATE TABLE ZVXLOCALOBJECT(Z_PK, Z_ENT, ZNAME, ZURL); INSERT INTO ZVXLOCALOBJECT VALUES(1, 8, 'A', NULL);");
    panel.files->addFile(file.path, "");
    CHECK(panel.imports.importVox(file.path, folder.get()));
    CHECK_EQ(world.playlists.at(0).name, "A");
    CHECK_EQ(folder->children().size(), 1u);
    CHECK(!panel.organizer.find(folder->children().at(0)));
}

TEST(strawberryTracksOnWindows) {
    const auto db = memoryDatabase(kStrawberry + "INSERT INTO playlists VALUES('A', '', 1);"
                                   "INSERT INTO songs VALUES('file:///C:/Music/one%20%C5%98.flac'), ('file://nas/share/two.flac'), ('D:\\Music\\three.flac'), "
                                   "('/library/four.flac'), ('file:///library/five.flac'), ('http://radio.example/stream'), ('file:///C:/bad%zz.flac'), "
                                   "('file:///C:/Music/C# Minor.flac'), ('file:///C:/Music/C%23%20Major.flac'), ('file:///C:/a.flac?b');"
                                   "INSERT INTO playlist_items VALUES(1, 1), (1, 2), (1, 3), (1, 4), (1, 5), (1, 6), (1, 7), (1, 8), (1, 9), (1, 10);");
    World world;
    FakePanel panel(world);
    const auto found = strawberryPlaylists(*db, {}, jl::path::Style::Windows, *panel.log);
    CHECK(found);
    CHECK_EQ(found.value().playlists.size(), 1u);
    CHECK(found.value().playlists.at(0).tracks == (Strings{"C:\\Music\\one \xC5\x98.flac", "\\\\nas\\share\\two.flac", "D:\\Music\\three.flac",
                                                                    "C:\\Music\\C# Minor.flac", "C:\\Music\\C# Major.flac", "C:\\a.flac?b"}));
}

TEST(exportOfTheTree) {
    World world;
    FakePanel panel(world);
    panel.tree.appendRoot(makeNode(PlaylistNode::Kind::Playlist, "R \xC2\xBB \xC5\x98"));
    panel.files->addFile("/home/tree.yaml", "old");
    panel.commands.exportTree("/home/tree.yaml");
    const auto text = panel.files->read("/home/tree.yaml");
    CHECK(text);
    CHECK_EQ(std::string(text.value().begin(), text.value().end()), panel.tree.text());
    CHECK_EQ(world.log, "> \"[Plorg] Tree exported successfully\"\n");
    CHECK_EQ(panel.saved->text, "");

    world.log.clear();
    panel.commands.exportTree("/nowhere/tree.yaml");
    CHECK(world.log.find("[Plorg] Failed to export tree: /nowhere") != std::string::npos);
}

// Neither the mark of a read-only file nor a link is in the way, and what the link leads to stays.
TEST(exportOverReadOnlyFileAndLink) {
    for (const jl::path::Style style : {jl::path::Style::Posix, jl::path::Style::Windows}) {
        World world;
        FakePanel panel(world, style);
        const std::string folder = style == jl::path::Style::Windows ? "C:\\out\\" : "/out/";
        panel.tree.appendRoot(makeNode(PlaylistNode::Kind::Playlist, "A"));
        panel.files->addFile(folder + "locked.yaml", "old");
        panel.files->setInfo(folder + "locked.yaml", [](jl::FileInfo &info) { info.readOnly = true; });
        panel.files->addFile(folder + "real.yaml", "old");
        panel.files->addLink(folder + "link.yaml", folder + "real.yaml");
        const size_t before = panel.files->paths().size();
        panel.commands.exportTree(folder + "locked.yaml");
        panel.commands.exportTree(folder + "link.yaml");
        CHECK_EQ(world.log, "> \"[Plorg] Tree exported successfully\"\n> \"[Plorg] Tree exported successfully\"\n");
        CHECK(panel.files->textAt(folder + "locked.yaml") == panel.tree.text());
        CHECK(panel.files->textAt(folder + "link.yaml") == panel.tree.text());
        CHECK_EQ(panel.files->textAt(folder + "real.yaml").value_or(""), "old");
        CHECK_EQ(panel.files->paths().size(), before);
    }
}

// The calls: a look at the file, the write that is refused, and then the one beside it or the move.
TEST(exportThatIsRefusedLeavesTheOldFile) {
    for (const int refused : {3, 4}) {
        World world;
        FakePanel panel(world);
        panel.files->addFile("/out/tree.yaml", "old");
        panel.files->setInfo("/out/tree.yaml", [](jl::FileInfo &info) { info.readOnly = true; });
        const size_t before = panel.files->paths().size();
        panel.files->failCall(refused, {jl::ErrorKind::Denied, 0, "beside it"});
        panel.commands.exportTree("/out/tree.yaml");
        CHECK_EQ(world.log, "> \"[Plorg] Failed to export tree: /out/tree.yaml\"\n");
        CHECK_EQ(panel.files->textAt("/out/tree.yaml").value_or(""), "old");
        CHECK_EQ(panel.files->paths().size(), before);
    }
}

TEST(foldersForImports) {
    const NodePtr folder = makeNode(PlaylistNode::Kind::Folder, "Jazz"), inside = makeNode(PlaylistNode::Kind::Playlist, "A");
    folder->add(inside);
    const NodePtr top = makeNode(PlaylistNode::Kind::Playlist, "B");
    CHECK(PlaylistImports::selectedFolder(folder) == folder);
    CHECK(!PlaylistImports::selectedFolder(inside));
    CHECK(!PlaylistImports::selectedFolder(top));
    CHECK(!PlaylistImports::selectedFolder(nullptr));
    CHECK(PlaylistImports::folderFor(folder) == folder.get());
    CHECK(PlaylistImports::folderFor(inside) == folder.get());
    CHECK(!PlaylistImports::folderFor(top));
    CHECK(!PlaylistImports::folderFor(nullptr));
}

TEST(linesOfTheImports) {
    World world;
    FakePanel panel(world);
    CHECK_EQ(panel.imports.oldPlaylists("/old/foobar2000/theme.fth"), "/old/foobar2000/playlists-v2.0");
    panel.imports.oldOrganizerCancelled();
    previewOf(panel).cancelled();
    CHECK_EQ(world.log, "> \"[Plorg] Selected theme file: /old/foobar2000/theme.fth\"\n"
                        "> \"[Plorg] Playlists directory: /old/foobar2000/playlists-v2.0\"\n"
                        "> \"[Plorg] Path mapping cancelled\"\n> \"[Plorg] Strawberry import cancelled\"\n");
    FakePanel windows(world, jl::path::Style::Windows, "C:\\profile");
    CHECK_EQ(windows.imports.oldPlaylists("C:\\Programs\\foobar2000\\theme.fth"), "C:\\Programs\\foobar2000\\playlists-v2.0");
}

TEST(panelsForFiles) {
    CHECK_EQ(file_panels::oldOrganizerMessage(nullptr), "Select a Columns UI theme file (theme.fth) containing foo_plorg data");
    CHECK_EQ(file_panels::oldOrganizerMessage(makeNode(PlaylistNode::Kind::Folder, "Jazz").get()),
             "Select a theme.fth file. Contents will be imported into \"Jazz\".");
}
