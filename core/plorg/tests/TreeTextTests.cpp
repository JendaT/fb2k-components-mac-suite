//
//  TreeTextTests.cpp
//  foo_plorg
//
//  Unit tests for TreeText (the tree as YAML, written and read).
//

#include "plorg/TreeText.h"

#include <cstdio>
#include <optional>
#include <string>
#include <vector>

using namespace jl::plorg;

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

static void checkEqual(const std::string &got, const std::string &want, const char *what) {
    g_checks++;
    if (got == want) return;
    g_failures++;
    printf("FAIL [%s] %s: got %s, expected %s\n", g_context.c_str(), what, got.c_str(), want.c_str());
}

#define CHECK_EQ(got, want, what) checkEqual((got), (want), what)

static NodePtr folderWith(const std::string &name) { return makeNode(PlaylistNode::Kind::Folder, name); }
static NodePtr playlistWith(const std::string &name) { return makeNode(PlaylistNode::Kind::Playlist, name); }

// Name, type, expanded, children.
static bool treesEqual(const Nodes &a, const Nodes &b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (a[i]->isFolder() != b[i]->isFolder() || a[i]->name != b[i]->name || a[i]->expanded != b[i]->expanded) return false;
        if (!treesEqual(a[i]->children(), b[i]->children())) return false;
    }
    return true;
}

int main() {
    // --- Escaping ---
    {
        g_context = "escaping";
        CHECK_EQ(escapeQuoted("a\"b\\c"), "a\\\"b\\\\c", "quote and backslash escaped");
        CHECK_EQ(unescapeQuoted("a\\\"b\\\\c"), "a\"b\\c", "unescape round-trips");
    }

    // --- quotedValue ---
    {
        g_context = "extract-quoted";
        CHECK_EQ(quotedValue("- folder: \"My Folder\"", "- folder:").value_or("(none)"),
                 "My Folder", "simple quoted value");
        CHECK_EQ(quotedValue("- playlist: \"Q \\\"A\\\"\"", "- playlist:").value_or("(none)"),
                 "Q \"A\"", "escaped quotes unescaped");
        CHECK_EQ(quotedValue("- folder: bare", "- folder:").value_or("(none)"),
                 "bare", "unquoted value returned raw");
        CHECK(!quotedValue("- folder: \"x\"", "- playlist:"),
              "missing prefix -> nothing");
    }

    // --- Serialization shape ---
    {
        g_context = "serialize";
        NodePtr folder = folderWith("Jazz");
        folder->expanded = true;
        folder->add(playlistWith("Bebop"));
        NodePtr rootPl = playlistWith("Inbox");

        const std::string yaml = treeText({folder, rootPl}, "%node_name%");
        CHECK(yaml.find("node_format: \"%node_name%\"") != std::string::npos, "node_format emitted");
        CHECK(yaml.find("- folder: \"Jazz\"") != std::string::npos, "folder emitted");
        CHECK(yaml.find("expanded: true") != std::string::npos, "expanded emitted");
        CHECK(yaml.find("- playlist: \"Bebop\"") != std::string::npos, "child playlist emitted");
        CHECK(yaml.find("- playlist: \"Inbox\"") != std::string::npos, "root playlist emitted");

        const std::string empty = treeText({}, std::nullopt);
        CHECK(empty.find("tree: []") != std::string::npos, "empty tree emits []");
        CHECK(empty.find("node_format: \"%node_name%\"") != std::string::npos, "no format falls back to default");
    }

    // --- Round trip: serialize -> parseTreeFile ---
    {
        g_context = "round-trip";
        NodePtr a = folderWith("A");
        a->expanded = true;
        NodePtr b = folderWith("B \"quoted\"");
        a->add(b);
        b->add(playlistWith("deep\\pl"));
        a->add(playlistWith("shallow"));
        NodePtr c = folderWith("C");  // collapsed, empty
        const Nodes orig = {a, c, playlistWith("root pl")};

        const std::string yaml = treeText(orig, "fmt \"x\"");

        const TreeFileContent read = parseTreeFile(yaml);
        CHECK(!read.roots.empty(), "parse succeeds");
        CHECK_EQ(read.nodeFormat.value_or("(none)"), "fmt \"x\"", "node_format round-trips with escaping");
        CHECK(treesEqual(orig, read.roots), "tree structure round-trips");
    }

    // --- Round trip: serialize -> parseNodeList ---
    {
        g_context = "node-list";
        NodePtr a = folderWith("Rock");
        a->add(playlistWith("70s"));
        a->add(playlistWith("80s"));
        const Nodes orig = {a, playlistWith("Loose")};

        const std::string yaml = treeText(orig, std::nullopt);
        const Nodes parsed = parseNodeList(yaml);
        CHECK(treesEqual(orig, parsed), "parseNodeList round-trips");
        CHECK(parseNodeList({}).empty(), "no yaml -> empty");
        CHECK(parseNodeList("").empty(), "empty yaml -> empty");
        CHECK(parseNodeList("no tree section").empty(), "no tree section -> empty");
    }

    // --- Whitespace-only line between siblings ---
    {
        g_context = "whitespace-line";
        const std::string yaml = "tree:\n"
                                 "  - folder: \"F\"\n"
                                 "    items:\n"
                                 "      - playlist: \"A\"\n"
                                 " \n"
                                 "      - playlist: \"B\"\n";
        const Nodes parsed = parseNodeList(yaml);
        NodePtr f = folderWith("F");
        f->add(playlistWith("A"));
        f->add(playlistWith("B"));
        CHECK(treesEqual({f}, parsed), "whitespace-only line does not re-parent following nodes");
    }

    // --- Deep nesting round trip ---
    {
        g_context = "deep-nesting";
        NodePtr root = folderWith("L0");
        NodePtr cur = root;
        for (int i = 1; i < 6; i++) {
            NodePtr next = folderWith("L" + std::to_string(i));
            next->expanded = (i % 2 == 0);
            cur->add(next);
            cur = next;
        }
        cur->add(playlistWith("leaf"));
        // Sibling after the deep chain must return to root level
        const Nodes orig = {root, playlistWith("after")};

        const std::string yaml = treeText(orig, std::nullopt);
        CHECK(treesEqual(orig, parseTreeFile(yaml).roots), "deep nesting round-trips via parseTreeFile");
        CHECK(treesEqual(orig, parseNodeList(yaml)),
              "deep nesting round-trips via parseNodeList");
    }

    // --- Malformed / degenerate input ---
    {
        g_context = "malformed";
        CHECK(parseTreeFile("").roots.empty(), "empty -> no tree");
        CHECK(!parseTreeFile("").nodeFormat, "empty -> no node_format");
        CHECK(parseTreeFile("tree:\n").roots.empty(), "tree only -> no tree");
        const TreeFileContent noTree = parseTreeFile("node_format: \"X\"\ntree: []\n");
        CHECK(noTree.roots.empty(), "empty tree -> no tree");
        CHECK_EQ(noTree.nodeFormat.value_or("(none)"), "X", "node_format still extracted when tree empty");
        // Comments and blank lines ignored
        CHECK(parseTreeFile("# c\n\ntree:\n  - playlist: \"P\"\n").roots.size() == 1, "comments/blank lines skipped");
    }

    // --- Bare-quote and empty-quoted values ---
    {
        g_context = "bare-quote";
        CHECK_EQ(quotedValue("- playlist: \"", "- playlist:").value_or("(none)"),
                 "\"", "lone quote treated as unquoted value");
        CHECK_EQ(quotedValue("- playlist: \"\"", "- playlist:").value_or("(none)"),
                 "", "empty quoted value -> empty string");

        TreeFileContent read = parseTreeFile("tree:\n  - playlist: \"\n");
        CHECK(read.roots.size() == 1, "lone-quote playlist line does not crash");
        CHECK_EQ(read.roots.at(0)->name, "\"", "lone-quote playlist keeps raw name");

        read = parseTreeFile("node_format: \"\ntree:\n  - playlist: \"P\"\n");
        CHECK(read.roots.size() == 1, "lone-quote node_format does not crash");
        CHECK_EQ(read.nodeFormat.value_or("(none)"), "\"", "lone-quote node_format kept raw");

        read = parseTreeFile("node_format: \"\"\ntree:\n  - playlist: \"\"\n");
        CHECK(read.roots.size() == 1, "empty quoted values parse");
        CHECK_EQ(read.nodeFormat.value_or("(none)"), "", "empty quoted node_format -> empty string");
        CHECK_EQ(read.roots.at(0)->name, "", "empty quoted playlist name -> empty string");
    }

    // --- Names that the file can't hold ---
    {
        g_context = "lost-names";
        // A line break ends the line, so the name loses what comes after it.
        CHECK(treesEqual(parseTreeFile(treeText({playlistWith("A\nB")}, std::nullopt)).roots, {playlistWith("\"A")}), "line break in a name");
        // A quote joined by a combining mark is not escaped, but the file is read by the same rule.
        const Nodes marked = {playlistWith("A\"\u0301B")};
        const std::string text = treeText(marked, std::nullopt);
        CHECK(text.find("\"A\"\u0301B\"") != std::string::npos, "quote with a mark is written as it is");
        CHECK(treesEqual(parseTreeFile(text).roots, marked), "and comes back");
    }

    printf("TreeTextTests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
