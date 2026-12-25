//
//  PlaylistNodeTests.cpp
//  foo_plorg
//
//  Names as the tree shows them (%vars% and $if()), and a node's children.
//

#include "common/Json.h"
#include "plorg/PlaylistNode.h"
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

static NodePtr fromJson(const std::string &text) {
    const jl::Result<jl::Json> json = jl::parseJson(text);
    return json ? nodeFromJson(json.value()) : nullptr;
}

int main() {
    // --- Variable substitution ---
    {
        g_context = "variables";
        NodePtr pl = playlistWith("Bebop");
        CHECK_EQ(pl->formatted("%node_name%", 12), "Bebop",
                 "node_name for playlist");
        CHECK_EQ(pl->formatted("%count%", 12), "12",
                 "count is item count for playlists");
        CHECK_EQ(pl->formatted("[%is_folder%]", 0), "[]",
                 "is_folder empty for playlists");

        NodePtr folder = folderWith("Jazz");
        folder->add(playlistWith("A"));
        folder->add(playlistWith("B"));
        CHECK_EQ(folder->formatted("%count%", 99), "2",
                 "count is child count for folders (item count ignored)");
        CHECK_EQ(folder->formatted("[%is_folder%]", 0), "[1]",
                 "is_folder is 1 for folders");

        // Empty/absent format falls back to the raw name
        CHECK_EQ(pl->formatted("", 0), "Bebop", "empty format -> name");
        CHECK_EQ(pl->formatted({}, 0), "Bebop", "no format -> name");
    }

    // --- $if() conditionals ---
    {
        g_context = "if-conditional";
        NodePtr folder = folderWith("Jazz");
        folder->add(playlistWith("A"));
        NodePtr pl = playlistWith("Solo");

        // The shipped default format (see PlaylistTree).
        // NOTE: unquoted args are whitespace-trimmed, so the space the author
        // wrote before "[" is stripped and folders render as "Jazz[1]", not
        // "Jazz [1]". Quoting the arg (' [%count%]') would preserve it.
        // Pinning current behavior; changing it alters every user's display.
        const std::string fmt = "%node_name%$if(%is_folder%, [%count%],)";
        CHECK_EQ(folder->formatted(fmt, 0), "Jazz[1]",
                 "folder takes true branch (leading space trimmed)");
        CHECK_EQ(pl->formatted(fmt, 7), "Solo",
                 "playlist takes (empty) false branch");
        // The quoted form preserves the space
        CHECK_EQ(folder->formatted("%node_name%$if(%is_folder%,' [%count%]',)", 0), "Jazz [1]",
                 "quoted arg preserves the leading space");

        // Non-empty condition -> true branch; empty -> false branch
        CHECK_EQ(pl->formatted("$if(x,yes,no)", 0), "yes",
                 "non-empty condition is true");
        CHECK_EQ(pl->formatted("$if(,yes,no)", 0), "no",
                 "empty condition is false");

        // Missing third arg is padded to empty
        CHECK_EQ(pl->formatted("$if(,yes)", 0), "",
                 "two-arg $if falls back to empty");
        CHECK_EQ(pl->formatted("$if(x,yes)", 0), "yes",
                 "two-arg $if true branch");
    }

    // --- Quoting: commas and parens inside single quotes are literal ---
    {
        g_context = "if-quoting";
        NodePtr pl = playlistWith("P");
        CHECK_EQ(pl->formatted("$if(x,'a,b',no)", 0), "a,b",
                 "quoted comma not treated as arg separator");
        CHECK_EQ(pl->formatted("$if(x,'a)b',no)", 0), "a)b",
                 "quoted paren does not close the call");
        CHECK_EQ(pl->formatted("$if(x,' spaced ',no)", 0), " spaced ",
                 "quotes preserve surrounding spaces");
        // Unquoted args are whitespace-trimmed
        CHECK_EQ(pl->formatted("$if(x,  yes  ,no)", 0), "yes",
                 "unquoted arg trimmed");
    }

    // --- Malformed input degrades gracefully (no crash, no hang) ---
    {
        g_context = "if-malformed";
        NodePtr pl = playlistWith("P");
        CHECK_EQ(pl->formatted("$if(x,yes", 0), "$if(x,yes",
                 "unclosed $if left as-is");
        CHECK_EQ(pl->formatted("$if(onlyone)", 0), "$if(onlyone)",
                 "single-arg $if left as-is");
        CHECK_EQ(pl->formatted("plain text", 0), "plain text",
                 "no $if is a passthrough");
        // Nested/sequential $if: the engine iterates (capped at 10 rewrites)
        CHECK_EQ(pl->formatted("$if(x,a,b)$if(,c,d)", 0), "ad",
                 "two sequential $if calls both resolve");
        std::string twelve;
        for (int i = 0; i < 12; i++) twelve += "$if(x,a,b)";
        CHECK_EQ(pl->formatted(twelve, 0), "aaaaaaaaaa$if(x,a,b)$if(x,a,b)",
                 "the eleventh stays as text");
        CHECK_EQ(pl->formatted("$if(oops)$if(x,yes,no)", 0), "$if(oops)yes",
                 "malformed $if does not block a later well-formed $if");
        CHECK_EQ(pl->formatted("$if(x,yes $if(broken", 0), "$if(x,yes $if(broken",
                 "two unclosed $ifs left as-is");
    }

    // --- Nested $if in the condition argument ---
    {
        g_context = "if-nested-condition";
        NodePtr pl = playlistWith("P");
        CHECK_EQ(pl->formatted("$if($if(x,y,),a,b)", 0), "a",
                 "truthy nested condition takes true branch");
        CHECK_EQ(pl->formatted("$if($if(,y,),a,b)", 0), "b",
                 "falsy nested condition takes false branch");
    }

    // --- The tree as versions before foo_plorg.yaml stored it ---
    {
        g_context = "json";
        const NodePtr back = fromJson("{\"folder\":\"Top\",\"expanded\":true,\"items\":["
                                      "{\"folder\":\"Sub\",\"items\":[{\"playlist\":\"Leaf\"}]},{\"playlist\":\"Direct\"}]}");
        CHECK(back != nullptr && back->isFolder(), "folder is read");
        CHECK(back->expanded, "expanded flag is read");
        CHECK(back->children().size() == 2, "children are read");
        const NodePtr backSub = back->childAt(0);
        CHECK(backSub->isFolder() && backSub->children().size() == 1, "nested folder is read");
        CHECK_EQ(backSub->childAt(0)->name, "Leaf", "nested leaf name is read");
        CHECK(back->childAt(0)->parent() == back.get(), "parent wired");

        const NodePtr plBack = fromJson("{\"playlist\":\"Solo\"}");
        CHECK(plBack != nullptr && !plBack->isFolder(), "playlist is read");

        CHECK(nodeFromJson(jl::Json()) == nullptr, "null -> nothing");
        CHECK(fromJson("{}") == nullptr, "unrecognized object -> nothing");
    }

    // --- Path building ---
    {
        g_context = "path";
        NodePtr a = folderWith("A");
        NodePtr b = folderWith("B");
        NodePtr leaf = playlistWith("L");
        a->add(b);
        b->add(leaf);
        CHECK_EQ(a->path(), "A", "root path is its name");
        CHECK_EQ(leaf->path(), "A/B/L", "nested path joins ancestors");
    }

    // --- Empty name ---
    {
        g_context = "empty-name";
        const NodePtr f = folderWith("");
        CHECK_EQ(f->name, "", "empty folder name");
        CHECK_EQ(f->formatted("%node_name%", 0), "", "empty name formats to empty");
    }

    // --- Children ---
    {
        g_context = "children";
        const NodePtr folder = folderWith("F"), a = playlistWith("A"), b = playlistWith("B"), c = playlistWith("C");
        folder->insert(a, 5);
        folder->insert(b, -3);
        folder->insert(c, 1);
        CHECK(folder->children() == (Nodes{b, c, a}), "an index out of range is corrected");
        CHECK(!folder->childAt(-1) && !folder->childAt(3), "no child there");
        folder->removeAt(3);
        folder->removeAt(-1);
        CHECK(folder->children().size() == 3, "nothing to remove there");
        folder->remove(folder->children()[1]);
        CHECK(folder->children() == (Nodes{b, a}) && !c->parent(), "removed by its place in the list");
        folder->removeAt(0);
        CHECK(folder->children() == Nodes{a} && !b->parent(), "removed by index");
        a->add(b);
        CHECK(a->children().empty() && !b->parent(), "a playlist takes no children");
        folder->add(nullptr);
        CHECK(folder->children().size() == 1, "no node, nothing added");
    }

    // --- A folder that goes leaves nodes behind that others hold ---
    {
        g_context = "lifetime";
        const NodePtr leaf = playlistWith("A \u00BB B");
        {
            const NodePtr folder = folderWith("F");
            folder->add(leaf);
            CHECK(leaf->parent() == folder.get(), "in the folder");
            CHECK_EQ(leaf->displayName(), "B", "only the last part is shown in a folder");
        }
        CHECK(leaf->parent() == nullptr, "no parent once the folder is gone");
        CHECK_EQ(leaf->displayName(), "A \u00BB B", "the whole name is shown at the top");

        const NodePtr second = folderWith("G");
        {
            const NodePtr first = folderWith("F");
            first->add(leaf);
            second->add(leaf);
        }
        CHECK(leaf->parent() == second.get(), "a folder that goes leaves the parent of a node that is elsewhere now");
    }

    printf("PlaylistNodeTests: %d checks, %d failures\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
