//
//  TreeOpsTests.cpp
//  foo_plorg
//
//  Unit tests for TreeOps (tree queries, import merge, outside renames).
//

#include "plorg/PathCodec.h"
#include "plorg/TreeOps.h"

#include <cstdio>
#include <string>
#include <vector>

using namespace jl::plorg;
using Names = std::vector<std::string>;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                             \
        if (!(cond)) {                                                          \
            g_failures++;                                                       \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                  \
        }                                                                       \
    } while (0)

static NodePtr folderWith(const std::string &name) { return makeNode(PlaylistNode::Kind::Folder, name); }
static NodePtr playlistWith(const std::string &name) { return makeNode(PlaylistNode::Kind::Playlist, name); }

// Build:  Root
//           Jazz/       (folder)
//             Bebop
//             Modal/    (folder)
//               Kind of Blue
//           Inbox       (playlist)
static Nodes makeFixture() {
    NodePtr jazz = folderWith("Jazz");
    jazz->add(playlistWith("Bebop"));
    NodePtr modal = folderWith("Modal");
    modal->add(playlistWith("Kind of Blue"));
    jazz->add(modal);
    return {jazz, playlistWith("Inbox")};
}

// foobar2000 name for a path, as Plorg encodes it ("A \u00BB B")
static std::string enc(const Names &components) {
    return encodedName(components);
}

int main() {
    // --- findPlaylist ---
    {
        g_context = "find-named";
        Nodes roots = makeFixture();
        CHECK(findPlaylist("Inbox", roots) != nullptr, "finds root playlist");
        CHECK(findPlaylist("Kind of Blue", roots) != nullptr, "finds nested playlist");
        CHECK(findPlaylist("Jazz", roots) == nullptr, "folder name does not match");
        CHECK(findPlaylist("Missing", roots) == nullptr, "missing -> nothing");
    }

    // --- findPlaylistAt ---
    {
        g_context = "find-components";
        Nodes roots = makeFixture();
        CHECK(findPlaylistAt(Names{"Jazz", "Bebop"}, roots) != nullptr,
              "one folder + leaf");
        CHECK(findPlaylistAt(Names{"Jazz", "Modal", "Kind of Blue"}, roots) != nullptr,
              "two folders + leaf");
        CHECK(findPlaylistAt(Names{"Jazz", "Missing", "X"}, roots) == nullptr,
              "missing folder -> nothing");
        CHECK(findPlaylistAt(Names{"Jazz", "Kind of Blue"}, roots) == nullptr,
              "leaf not directly in that folder -> nothing");
        CHECK(findPlaylistAt(Names{"Inbox"}, roots) != nullptr,
              "single component searches root level leaves");
        CHECK(findPlaylistAt(Names{}, roots) == nullptr, "empty components -> nothing");
        // Folder with the leaf's name must not match
        CHECK(findPlaylistAt(Names{"Jazz", "Modal"}, roots) == nullptr,
              "folder at leaf position does not match");
    }

    // --- findFolderAt ---
    {
        g_context = "find-folder";
        Nodes roots = makeFixture();
        NodePtr jazz = roots[0];
        CHECK(findFolderAt(Names{"Jazz"}, roots) == jazz,
              "resolves top-level folder");
        NodePtr modal = jazz->children()[1];
        CHECK(findFolderAt(Names{"Jazz", "Modal"}, roots) == modal,
              "resolves nested folder");
        CHECK(findFolderAt(Names{"Jazz", "Missing"}, roots) == nullptr,
              "missing component -> nothing");
        CHECK(findFolderAt(Names{"Inbox"}, roots) == nullptr,
              "playlist is not a folder -> nothing");
        CHECK(findFolderAt(Names{"Jazz", "Bebop"}, roots) == nullptr,
              "nested playlist is not a folder -> nothing");
        CHECK(findFolderAt(Names{}, roots) == nullptr, "empty components -> nothing");
    }

    // --- duplicate sibling folders fold during resolution ---
    {
        g_context = "duplicate-siblings";
        NodePtr a1 = folderWith("A");
        a1->add(playlistWith("First"));
        NodePtr a2 = folderWith("A");
        a2->add(playlistWith("Second"));
        Nodes roots = {a1, a2};

        CHECK(findPlaylistAt(Names{"A", "First"}, roots) != nullptr,
              "playlist under first duplicate found");
        CHECK(findPlaylistAt(Names{"A", "Second"}, roots) != nullptr,
              "playlist under second duplicate found");
        CHECK(a1->children().size() == 2, "children folded into first folder");
        CHECK(a2->children().size() == 0, "duplicate folder emptied");
    }

    // --- nested duplicate folders fold recursively ---
    {
        g_context = "duplicate-nested";
        NodePtr a1 = folderWith("A");
        NodePtr sub1 = folderWith("Sub");
        sub1->add(playlistWith("P1"));
        a1->add(sub1);
        NodePtr a2 = folderWith("A");
        NodePtr sub2 = folderWith("Sub");
        sub2->add(playlistWith("P2"));
        a2->add(sub2);
        Nodes roots = {a1, a2};

        CHECK(findFolderAt(Names{"A", "Sub"}, roots) == sub1,
              "nested duplicate resolves to first Sub");
        CHECK(findPlaylistAt(Names{"A", "Sub", "P1"}, roots) != nullptr,
              "first nested playlist found");
        CHECK(findPlaylistAt(Names{"A", "Sub", "P2"}, roots) != nullptr,
              "second nested playlist found");
    }

    // --- same-named folder and playlist are not merged ---
    {
        g_context = "duplicate-mixed-type";
        NodePtr bFolder = folderWith("B");
        bFolder->add(playlistWith("Inner"));
        NodePtr bPlaylist = playlistWith("B");
        Nodes roots = {bFolder, bPlaylist};

        CHECK(findPlaylistAt(Names{"B", "Inner"}, roots) != nullptr,
              "folder path still resolves");
        CHECK(findPlaylistAt(Names{"B"}, roots) == bPlaylist,
              "root playlist with folder's name still found");
        CHECK(bFolder->children().size() == 1 && !bPlaylist->isFolder(), "folder and playlist not merged");
    }

    // --- mergeNodes: new folder subtree counts fully ---
    {
        g_context = "merge-new-folder";
        Nodes roots = makeFixture();
        NodePtr incoming = folderWith("Rock");
        incoming->add(playlistWith("70s"));
        incoming->add(playlistWith("80s"));

        const int64_t added = mergeNodes({incoming}, nullptr, roots);
        CHECK(added == 3, "new folder + 2 children = 3");
        CHECK(roots.size() == 3, "folder appended at root");
        CHECK(findPlaylist("70s", roots) != nullptr, "children present");
    }

    // --- mergeNodes: existing folder merges children, dupes skipped ---
    {
        g_context = "merge-existing-folder";
        Nodes roots = makeFixture();
        NodePtr incoming = folderWith("Jazz");
        incoming->add(playlistWith("Bebop"));    // duplicate anywhere in tree
        incoming->add(playlistWith("Fusion"));   // new

        const int64_t added = mergeNodes({incoming}, nullptr, roots);
        CHECK(added == 1, "only the new playlist counted");
        CHECK(roots.size() == 2, "no duplicate Jazz folder created");
        NodePtr jazz = roots[0];
        CHECK(jazz->children().size() == 3, "Fusion merged into existing Jazz");
    }

    // --- mergeNodes: playlist duplicate check is tree-wide ---
    {
        g_context = "merge-tree-wide-dupe";
        Nodes roots = makeFixture();
        // "Kind of Blue" exists deep under Jazz/Modal; importing it at root must be skipped
        const int64_t added = mergeNodes({playlistWith("Kind of Blue")}, nullptr, roots);
        CHECK(added == 0, "deep duplicate skipped");
        CHECK(roots.size() == 2, "root unchanged");
    }

    // --- mergeNodes: nested merge into existing subfolder ---
    {
        g_context = "merge-nested";
        Nodes roots = makeFixture();
        NodePtr jazz = folderWith("Jazz");
        NodePtr modal = folderWith("Modal");
        modal->add(playlistWith("So What"));
        jazz->add(modal);

        const int64_t added = mergeNodes({jazz}, nullptr, roots);
        CHECK(added == 1, "one new nested playlist");
        NodePtr existingModal = roots[0]->children()[1];
        CHECK(existingModal->children().size() == 2, "merged into existing Modal folder");
    }

    // --- findPlaylistForFoobarName ---
    {
        g_context = "find-foobar-name";
        NodePtr jazz = folderWith("Jazz");
        NodePtr nestedX = playlistWith("X");
        jazz->add(nestedX);
        NodePtr rootX = playlistWith("X");
        NodePtr literal = playlistWith(enc({"Rock", "Y"}));
        Nodes roots = {jazz, rootX, literal};

        CHECK(findPlaylistForFoobarName(enc({"Jazz", "X"}), roots) == nestedX,
              "encoded name resolves by path");
        CHECK(findPlaylistForFoobarName("X", roots) == rootX,
              "one-part name prefers the root-level leaf");
        std::erase(roots, rootX);
        CHECK(findPlaylistForFoobarName("X", roots) == nestedX,
              "one-part name falls back to a nested leaf");
        CHECK(findPlaylistForFoobarName(enc({"Rock", "Y"}), roots) == literal,
              "leaf named with the whole string is the last resort");
        CHECK(findPlaylistForFoobarName("Missing", roots) == nullptr, "missing -> nothing");
        CHECK(findPlaylistForFoobarName("", roots) == nullptr, "empty -> nothing");
    }

    // --- followRename: move into a new folder ---
    {
        g_context = "rename-into-new-folder";
        NodePtr tidal = folderWith("TIDAL");
        NodePtr x = playlistWith("X");
        NodePtr y = playlistWith("Y");
        tidal->add(x);
        tidal->add(y);
        Nodes roots = {tidal};

        NodePtr result = followRename(enc({"TIDAL", "X"}), enc({"TIDAL", "Mood", "X"}), true, roots);
        NodePtr mood = findFolderAt(Names{"TIDAL", "Mood"}, roots);
        CHECK(result == x, "the renamed node is returned");
        CHECK(mood != nullptr && mood->parent() == tidal.get(), "Mood folder created under TIDAL");
        CHECK(x->parent() == mood.get() && mood->children().size() == 1, "node moved into Mood");
        CHECK(x->name == "X", "leaf name kept");
        CHECK(tidal->children().size() == 2 && tidal->children()[0] == y, "TIDAL keeps Y and gains Mood");
        CHECK(findPlaylistAt(Names{"TIDAL", "X"}, roots) == nullptr,
              "old path is empty");
        CHECK(roots.size() == 1, "no new root nodes");
    }

    // --- followRename: move between folders ---
    {
        g_context = "rename-between-folders";
        NodePtr tidal = folderWith("TIDAL");
        NodePtr a = folderWith("A");
        NodePtr b = folderWith("B");
        NodePtr x = playlistWith("X");
        NodePtr z = playlistWith("Z");
        a->add(x);
        b->add(z);
        tidal->add(a);
        tidal->add(b);
        Nodes roots = {tidal};

        NodePtr result = followRename(enc({"TIDAL", "A", "X"}), enc({"TIDAL", "B", "X"}), true, roots);
        CHECK(result == x, "the renamed node is returned");
        CHECK(x->parent() == b.get(), "node now in B");
        CHECK(a->children().size() == 0, "A left empty");
        CHECK(b->children().size() == 2 && b->children()[1] == x, "appended after B's playlist");
        CHECK(tidal->children().size() == 2, "existing B reused, no folder created");
    }

    // --- followRename: plain rename, encoding off ---
    {
        g_context = "rename-plain";
        NodePtr jazz = folderWith("Jazz");
        NodePtr bebop = playlistWith("Bebop");
        jazz->add(bebop);
        jazz->add(playlistWith("Cool"));
        Nodes roots = {jazz};

        NodePtr result = followRename("Bebop", "Hard Bop", false, roots);
        CHECK(result == bebop, "the renamed node is returned");
        CHECK(bebop->name == "Hard Bop", "name updated");
        CHECK(bebop->parent() == jazz.get() && jazz->children()[0] == bebop, "stays in place");
        CHECK(jazz->children().size() == 2 && roots.size() == 1, "nothing added or removed");
    }

    // --- followRename: plain rename inside a folder, encoding on ---
    {
        g_context = "rename-plain-encoded";
        NodePtr jazz = folderWith("Jazz");
        NodePtr bebop = playlistWith("Bebop");
        jazz->add(bebop);
        jazz->add(playlistWith("Cool"));
        Nodes roots = {jazz};

        NodePtr result = followRename(enc({"Jazz", "Bebop"}), enc({"Jazz", "Hard Bop"}), true, roots);
        CHECK(result == bebop, "the renamed node is returned");
        CHECK(bebop->name == "Hard Bop", "leaf name updated");
        CHECK(bebop->parent() == jazz.get() && jazz->children()[0] == bebop, "keeps its position in the folder");
        CHECK(jazz->children().size() == 2, "nothing added or removed");
    }

    // --- followRename: escaped separator in the new leaf ---
    {
        g_context = "rename-escaped-leaf";
        NodePtr tidal = folderWith("TIDAL");
        NodePtr x = playlistWith("X");
        tidal->add(x);
        Nodes roots = {tidal};
        const std::string leaf = "A \u00BB B";

        followRename(enc({"TIDAL", "X"}), enc({"TIDAL", leaf}), true, roots);
        CHECK(x->name == leaf, "leaf unescaped, not split");
        CHECK(x->parent() == tidal.get() && tidal->children().size() == 1, "stays in TIDAL");
    }

    // --- followRename: one-part name moves to the root ---
    {
        g_context = "rename-to-root";
        NodePtr tidal = folderWith("TIDAL");
        NodePtr x = playlistWith("X");
        tidal->add(x);
        Nodes roots = {tidal};

        NodePtr result = followRename(enc({"TIDAL", "X"}), "X", true, roots);
        CHECK(result == x, "the renamed node is returned");
        CHECK(x->parent() == nullptr && roots.size() == 2 && roots[1] == x, "moved to the root");
        CHECK(tidal->children().size() == 0, "TIDAL left empty");
    }

    // --- followRename: one-part old name prefers the root-level leaf ---
    {
        g_context = "rename-root-preferred";
        NodePtr jazz = folderWith("Jazz");
        NodePtr nestedX = playlistWith("X");
        jazz->add(nestedX);
        NodePtr rootX = playlistWith("X");
        Nodes roots = {jazz, rootX};

        NodePtr result = followRename("X", "Y", true, roots);
        CHECK(result == rootX, "root-level node renamed");
        CHECK(rootX->name == "Y" && rootX->parent() == nullptr, "renamed in place at root");
        CHECK(nestedX->name == "X", "nested namesake untouched");
    }

    // --- followRename: stale node already at the target ---
    {
        g_context = "rename-stale-target";
        NodePtr tidal = folderWith("TIDAL");
        NodePtr mood = folderWith("Mood");
        NodePtr oldX = playlistWith("X");
        NodePtr staleX = playlistWith("X");
        mood->add(staleX);
        tidal->add(oldX);
        tidal->add(mood);
        Nodes roots = {tidal};

        NodePtr result = followRename(enc({"TIDAL", "X"}), enc({"TIDAL", "Mood", "X"}), true, roots);
        CHECK(result == staleX, "the node at the target is kept");
        CHECK(tidal->children().size() == 1 && tidal->children()[0] == mood, "old node removed from TIDAL");
        CHECK(oldX->parent() == nullptr, "old node detached");
        CHECK(mood->children().size() == 1 && mood->children()[0] == staleX, "no duplicate at the target");
    }

    // --- followRename: stale node with the new flat name ---
    {
        g_context = "rename-stale-flat";
        NodePtr oldNode = playlistWith("Old");
        NodePtr newNode = playlistWith("New");
        Nodes roots = {oldNode, newNode};

        NodePtr result = followRename("Old", "New", false, roots);
        CHECK(result == newNode, "the existing node is kept");
        CHECK(roots.size() == 1 && roots[0] == newNode, "old node removed");
    }

    // --- followRename: no node for the old name ---
    {
        g_context = "rename-no-old-node";
        Nodes roots = makeFixture();

        NodePtr result = followRename("Missing", enc({"TIDAL", "Missing"}), true, roots);
        CHECK(result == nullptr, "nothing when nothing matches");
        CHECK(countNodes(roots) == 5, "tree unchanged");
        CHECK(findFolderAt(Names{"TIDAL"}, roots) == nullptr, "no folder created");
        CHECK(followRename("Inbox", "Inbox", true, roots) == nullptr,
              "same name is a no-op");
    }

    // --- countNodes ---
    {
        g_context = "count";
        Nodes roots = makeFixture();
        CHECK(countNodes(roots) == 5, "5 nodes total");
        CHECK(countNodes({}) == 0, "empty -> 0");
    }

    printf("TreeOpsTests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
