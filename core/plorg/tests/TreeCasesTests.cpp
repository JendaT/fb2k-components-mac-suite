//
//  TreeCasesTests.cpp
//  foo_plorg
//
//  The tree, its file and its names against tests/fixtures/tree.txt: a hash of the result of each case in TreeCases.h.
//

#include "common/tests/Check.h"
#include "plorg/PathCodec.h"
#include "plorg/TreeOps.h"
#include "plorg/TreeText.h"
#include "plorg/tests/TreeCases.h"

#include <cstdio>
#include <fstream>
#include <set>
#include <string>

using namespace jl::plorg;
using namespace tree_cases;

namespace {

class Subject final : public TreeSubject {
public:
    std::string escaped(const std::string &component) override { return escapeComponent(component); }
    std::string unescaped(const std::string &component) override { return unescapeComponent(component); }
    std::string encoded(const Strings &components) override { return encodedName(components); }
    Strings split(const std::string &name) override { return splitEncodedName(name); }

    std::string yaml(const Forest &tree, const std::optional<std::string> &format) override { return treeText(nodes(tree), format); }
    bool parseConfig(const std::string &text, Forest &tree, std::optional<std::string> &format) override {
        const TreeFileContent read = parseTreeFile(text);
        tree = forestOf(read.roots);
        format = read.nodeFormat;
        return !read.roots.empty();
    }
    Forest parseList(const std::string &text) override { return forestOf(parseNodeList(text)); }
    std::optional<Forest> fromJson(const std::string &text) override {
        const auto json = jl::parseJson(text);
        if (!json || !json.value().asArray()) return std::nullopt;
        Nodes out;
        for (const jl::Json &item : *json.value().asArray()) {
            if (const NodePtr node = nodeFromJson(item)) out.push_back(node);
        }
        return forestOf(out);
    }

    Strings names(const Forest &tree, const std::string &format, int count) override {
        Strings out;
        const Nodes roots = nodes(tree);
        const std::function<void(const Nodes &)> walk = [&](const Nodes &level) {
            for (const NodePtr &n : level) {
                out.push_back(n->displayName());
                out.push_back(n->path());
                out.push_back(n->formatted(format, count));
                walk(n->children());
            }
        };
        walk(roots);
        return out;
    }

    std::string find(Forest &tree, const std::string &name) override {
        return on(tree, [&](Nodes &roots) { return findPlaylist(name, roots); });
    }
    std::string findAt(Forest &tree, const Strings &components) override {
        return on(tree, [&](Nodes &roots) { return findPlaylistAt(components, roots); });
    }
    std::string findFolder(Forest &tree, const Strings &components) override {
        return on(tree, [&](Nodes &roots) { return findFolderAt(components, roots); });
    }
    std::string findFoobar(Forest &tree, const std::string &name) override {
        return on(tree, [&](Nodes &roots) { return findPlaylistForFoobarName(name, roots); });
    }
    std::string follow(Forest &tree, const std::string &from, const std::string &to, bool decode) override {
        return on(tree, [&](Nodes &roots) { return followRename(from, to, decode, roots, maker()); });
    }
    int merge(Forest &tree, const Forest &added) override {
        Nodes roots = nodes(tree);
        const Nodes more = nodes(added);
        const int64_t count = mergeNodes(more, nullptr, roots);
        tree = forestOf(roots);
        return static_cast<int>(count);
    }
    int count(const Forest &tree) override { return static_cast<int>(countNodes(nodes(tree))); }

private:
    // Every node the tree is given has to come from the maker.
    std::set<const PlaylistNode *> made_;
    Nodes kept_;

    MakeNode maker() {
        return [this](PlaylistNode::Kind kind, std::string name) {
            kept_.push_back(makeNode(kind, std::move(name)));
            made_.insert(kept_.back().get());
            return kept_.back();
        };
    }
    NodePtr node(const Spec &s) {
        const NodePtr out = maker()(s.folder ? PlaylistNode::Kind::Folder : PlaylistNode::Kind::Playlist, s.name);
        out->expanded = s.expanded;
        for (const Spec &child : s.children) out->add(node(child));
        return out;
    }
    Nodes nodes(const Forest &tree) {
        Nodes out;
        for (const Spec &s : tree) out.push_back(node(s));
        return out;
    }
    static Forest forestOf(const Nodes &nodes, const PlaylistNode *parent = nullptr) {
        Forest out;
        for (const NodePtr &n : nodes) {
            CHECK(n->parent() == parent);
            out.push_back({n->isFolder(), n->expanded, n->name, forestOf(n->children(), n.get())});
        }
        return out;
    }
    static std::string placeOf(const NodePtr &node, const Nodes &level) {
        for (size_t i = 0; i < level.size(); i++) {
            if (level[i] == node) return std::to_string(i);
            const std::string below = placeOf(node, level[i]->children());
            if (!below.empty()) return std::to_string(i) + '.' + below;
        }
        return "";
    }
    template <class F> std::string on(Forest &tree, F work) {
        made_.clear();
        kept_.clear();
        Nodes roots = nodes(tree);
        const NodePtr found = work(roots);
        const std::function<void(const Nodes &)> walk = [&](const Nodes &level) {
            for (const NodePtr &n : level) {
                CHECK(made_.contains(n.get()));
                walk(n->children());
            }
        };
        walk(roots);
        tree = forestOf(roots);
        if (!found) return "none";
        const std::string place = placeOf(found, roots);
        return place.empty() ? "out" : place;
    }
};

} // namespace

TEST(recordedCases) {
    std::ifstream file(JL_FIXTURES "/tree.txt", std::ios::binary);
    std::string line;
    int shownCases = 0;
    for (const Case &c : cases()) {
        std::getline(file, line);
        Subject subject;
        const std::string result = c.run(subject);
        CHECK_EQ(hashed(result) + ' ' + c.name, line);
        if (hashed(result) + ' ' + c.name != line && ++shownCases <= 3) std::printf("%s gave\n%s\n", c.name.c_str(), result.c_str());
    }
    CHECK(!std::getline(file, line));
}
