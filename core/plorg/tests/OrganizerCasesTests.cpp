//
//  OrganizerCasesTests.cpp
//  foo_plorg
//
//  The panel's commands, imports, checks, rows, menus and drags against tests/fixtures/organizer.txt: a hash of all
//  that a sequence of OrganizerCases.h did.
//

#include "common/tests/Check.h"
#include "plorg/OrganizerMenu.h"
#include "plorg/PlaylistCheck.h"
#include "plorg/PlaylistImports.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TreeCommands.h"
#include "plorg/TreeDrag.h"
#include "plorg/TreeLines.h"
#include "plorg/tests/OrganizerCases.h"
#include "plorg/tests/OrganizerFakes.h"

#include <cstdio>
#include <cstdlib>
#include <fstream>

using namespace jl::plorg;
using namespace organizer_cases;

namespace {

NodePtr node(const Spec &s) {
    const NodePtr out = makeNode(s.folder ? PlaylistNode::Kind::Folder : PlaylistNode::Kind::Playlist, s.name);
    out->expanded = s.expanded;
    for (const Spec &child : s.children) out->add(node(child));
    return out;
}

Forest forestOf(const Nodes &nodes) {
    Forest out;
    for (const NodePtr &n : nodes) out.push_back({n->isFolder(), n->expanded, n->name, forestOf(n->children())});
    return out;
}

std::string number(double d) {
    char out[32];
    std::snprintf(out, sizeof out, "%g", d);
    return out;
}

// What a view does, on a tree that is always all visible.
class Subject final : public OrganizerSubject {
public:
    explicit Subject(World &w) : w_(w) {}

    void setTree(const Forest &tree) override {
        panel_ = std::make_unique<FakePanel>(w_);
        for (const Spec &s : tree) panel_->tree.appendRoot(node(s));
        panel_->sync();
        panel_->tree.save();
        drag_.emplace(panel_->organizer, panel_->executor, TreeDrag::View{[](const NodePtr &n) { return n->expanded; }, [this](const NodePtr &n) { expand(n.get()); }});
        if (w_.playing) playing_ = w_.playlists[*w_.playing].name;
    }
    Forest tree() override { return forestOf(panel_->tree.roots()); }
    std::string savedTree() override { return panel_->saved->text; }
    void later() override { panel_->executor->runMain(); }

    void newFolder(const std::string &clicked) override { expand(commands().newFolder(at(clicked)).folder); }
    void newPlaylist(const std::string &clicked) override {
        if (const auto made = commands().newPlaylist(at(clicked))) expand(made->folder);
    }
    void remove(const Strings &selected) override {
        Nodes nodes;
        for (const std::string &p : selected) nodes.push_back(at(p));
        if (nodes.empty()) return;
        const DeleteQuestion q = TreeCommands::deleteQuestion(nodes);
        Strings boxes;
        if (q.canKeep) boxes.emplace_back(kKeepPlaylists);
        if (q.canDeleteContents) boxes.emplace_back(kDeleteContents);
        w_.asked(q.prompt.title, q.prompt.message, q.prompt.buttons, q.prompt.warning, boxes);
        if (w_.answer == 0) commands().remove(nodes, q.canKeep && w_.checkKeep, q.canDeleteContents && w_.checkContents);
    }
    void sort(const std::string &clicked, bool ascending) override {
        commands().sort(at(clicked), ascending, [](std::string_view a, std::string_view b) {
            const auto rank = [](std::string_view s) { return static_cast<int>(std::ranges::find(names(), s) - names().begin()); };
            return rank(a) - rank(b);
        });
    }
    void drop(const Strings &dragged, const std::string &folder, int index) override { commands().move(dragged, at(folder), std::max(index, 0)); }
    std::string rename(const std::string &place, const std::string &typed) override { return commands().rename(at(place), typed).value_or(typed); }

    void addMissing() override { imports().addMissing(); }
    void importYaml(const std::string &text, const std::string &selected) override {
        panel_->files->addFile("/home/import.yaml", text);
        imports().importTree("/home/import.yaml", at(selected));
    }
    void importStrawberry(const std::vector<Found> &found, const std::string &folder) override {
        std::vector<FoundPlaylist> playlists;
        for (const Found &f : found) playlists.push_back({f.name, f.folder, f.tracks});
        imports().importStrawberry(playlists, at(folder).get());
    }
    void importDeadbeef(const std::string &selected) override {
        panel_->sync();
        imports().importDeadbeef("/home/Library/Preferences/deadbeef", "~/Library/Preferences/deadbeef", PlaylistImports::folderFor(at(selected)));
        later();
    }
    void importTheme(const std::string &data, const std::map<std::string, std::string> &mappings, const std::string &fallback,
                     const std::string &folder) override {
        panel_->sync();
        panel_->files->addFile("/home/old/theme.fth", data);
        imports().importOldOrganizer("/home/old/theme.fth", "/home/old/playlists-v2.0", {mappings, fallback}, at(folder).get());
    }

    int count(const std::string &playlist) override {
        if (!std::exchange(counted_, true)) panel_->sync();
        return static_cast<int>(panel_->check.trackCount(playlist));
    }
    void check() override {
        panel_->check.check(true, nullptr);
        later();
        panel_->readFiles();
    }
    std::string fileToRepair(const std::string &place) override {
        const auto scope = panel_->check.repairScope(at(place));
        later();
        if (!scope) return "nothing";
        const auto text = [](const std::string &s) { return s.empty() ? "-" : shown(FakePanel::shortened(s)); };
        return text(scope->folder) + ' ' + text(scope->file) + ' ' + (scope->name ? shown(*scope->name) : "-");
    }

    std::string row(const std::string &place) override {
        const NodePtr n = at(place);
        const TreeRow row = treeRow(*n, panel_->tree, playing_);
        static const std::map<RowIcon, std::string> kIcons = {{RowIcon::Folder, "folder"}, {RowIcon::Playing, "play.fill"}, {RowIcon::Playlist, "music.note.list"}};
        const auto name = panel_->tree.foobarName(*n);
        const int64_t count = name ? panel_->check.trackCount(*name) : static_cast<int64_t>(n->children().size());
        std::string out = shown(row.name) + ' ' + (w_.showIcons ? kIcons.at(row.icon) + '/' + row.iconLabel : "-") +
                          (row.icon == RowIcon::Playing ? " bold " : " ") + shown(countText(count));
        if (!name) return out;
        const auto role = w_.roles.find(*name);
        const auto badge = nameBadge(link(*name), role == w_.roles.end() ? PlaylistRole::None : static_cast<PlaylistRole>(role->second));
        if (!badge) return out;
        static const char *const kBadges[] = {"books.vertical", "speaker.wave.2", "link", "arrow.triangle.2.circlepath", "exclamationmark.triangle.fill"};
        static const char *const kTints[] = {"secondary", "accent", "warning"};
        return out + ' ' + kBadges[static_cast<size_t>(badge->icon)] + ' ' + kTints[static_cast<size_t>(badge->tint)] + ' ' + shown(badge->toolTip) + ' ' +
               shown(badge->label);
    }
    std::string menu(const std::string &clicked, bool selection) override {
        const NodePtr n = at(clicked);
        OrganizerMenuState state;
        using Clicked = OrganizerMenuState::Clicked;
        state.clicked = !n ? Clicked::Nothing : n->isFolder() ? Clicked::Folder : Clicked::Playlist;
        state.selection = selection && !panel_->tree.roots().empty();
        state.voxImport = state.volumeRepair = true;
        state.linking = w_.traktor;
        state.linksWork = w_.linksActive;
        if (!w_.linkProblem.empty()) state.problem = w_.linkProblem;
        if (!w_.whyNotLinkable.empty()) state.whyNotLinkable = w_.whyNotLinkable;
        if (n && !n->isFolder()) state.link = link(*panel_->tree.foobarName(*n));
        std::string out;
        text(organizerMenu(state), state, "", out);
        return out;
    }
    std::string lines(const std::string &place) override {
        const NodePtr n = at(place);
        std::string out;
        for (const TreeLine &l : treeLines(*n, panel_->tree.roots(), {100 + 13.0 * static_cast<double>(foldersAbove(*n).size()), 13, 15}))
            out += ' ' + number(l.from.x) + ',' + number(l.from.y) + '-' + number(l.to.x) + ',' + number(l.to.y);
        return out;
    }
    std::string follow(const Strings &selected) override {
        Nodes nodes;
        for (const std::string &p : selected) nodes.push_back(at(p));
        const auto active = jl::text::decodeLikeNSString(w_.active ? w_.playlists[*w_.active].name : "");
        const NodePtr found = nodeToFollow(panel_->tree, active.value_or(""), nodes);
        if (!found) return "-";
        for (PlaylistNode *folder : foldersAbove(*found)) folder->expanded = true;
        return placeOf(found, panel_->tree.roots());
    }
    std::string playingRows(const std::string &before, const std::string &after) override {
        const auto optional = [](const std::string &s) { return s.empty() ? std::nullopt : std::optional(s); };
        std::string out;
        for (const NodePtr &n : rowsOfPlaying(panel_->tree, optional(before), optional(after))) out += placeOf(n, panel_->tree.roots()) + ' ';
        return out;
    }

    void dragEnters() override { drag_->entered(); }
    std::string dragOver(char payload, const std::string &target, bool copyKey, const std::vector<size_t> &rows) override {
        using Payload = TreeDrag::Payload;
        const Payload p = payload == 'r' ? Payload::Rows : payload == 't' ? Payload::Tracks : payload == 'n' ? Payload::Nodes : Payload::Other;
        static const char *const kEffects[] = {"none", "copy", "move"};
        return kEffects[static_cast<size_t>(drag_->over(p, at(target), copyKey, [&] { return rows; }))];
    }
    void dragWaits() override { panel_->executor->advance(std::chrono::seconds(1)); }
    void dragLeaves() override { drag_->left(); }
    bool dropRows(const std::string &target) override {
        drag_->dropped();
        return drag_->dropRows(at(target));
    }
    void dragEnds() override { drag_->ended(); }
    bool dropTracks(const std::string &target, const std::vector<std::pair<std::string, uint32_t>> &tracks, bool allLocal) override {
        std::vector<TrackPlace> places;
        for (const auto &[location, subsong] : tracks) places.push_back({location, subsong});
        return jl::plorg::dropTracks(panel_->organizer, at(target), places, allLocal);
    }
    bool dropFiles(const std::string &target, const Strings &paths) override { return jl::plorg::dropFiles(panel_->organizer, at(target), paths); }
    std::string dragState() override { return std::string(drag_->holdsSelection() ? "no-select " : "") + (drag_->inProgress() ? "no-follow" : ""); }

private:
    TreeCommands &commands() { return panel_->commands; }
    PlaylistImports &imports() { return panel_->imports; }
    void expand(PlaylistNode *folder) {
        if (!folder || folder->expanded) return;
        folder->expanded = true;
        panel_->tree.save();
    }
    std::optional<LinkedPlaylist> link(const std::string &name) const {
        const auto found = w_.links.find(name);
        if (found == w_.links.end()) return std::nullopt;
        const Link &l = found->second;
        return LinkedPlaylist{static_cast<LinkState>(l.state), l.remote, l.path, l.sentence};
    }
    static void text(const std::vector<jl::MenuItem> &items, const OrganizerMenuState &state, const std::string &indent, std::string &out) {
        for (const jl::MenuItem &i : items) {
            if (i.kind == jl::MenuItem::Kind::Separator) {
                out += indent + "-\n";
            } else if (i.kind == jl::MenuItem::Kind::Submenu) {
                out += indent + shown(i.title) + ":\n";
                text(i.children, state, indent + "  ", out);
            } else {
                const auto why = whyNot(static_cast<OrganizerCommand>(i.id), state);
                out += indent + shown(i.title) + (i.enabled ? "" : " off") + (why ? ' ' + shown(*why) : "") + '\n';
            }
        }
    }
    NodePtr at(const std::string &place) {
        NodePtr out;
        if (place.empty()) return out;
        const Nodes *level = &panel_->tree.roots();
        for (size_t i = 0; i <= place.size();) {
            const size_t end = std::min(place.find('.', i), place.size());
            out = level->at(static_cast<size_t>(std::atoi(place.substr(i, end - i).c_str())));
            level = &out->children();
            i = end + 1;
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

    World &w_;
    std::unique_ptr<FakePanel> panel_;
    std::optional<TreeDrag> drag_;
    std::optional<std::string> playing_;
    bool counted_ = false;
};

} // namespace

TEST(recordedSequences) {
    std::ifstream file(JL_FIXTURES "/organizer.txt", std::ios::binary);
    std::string line;
    int shownCases = 0;
    for (const Family &family : kFamilies) {
        for (uint32_t seed = 0; seed < family.seeds; seed++) {
            std::getline(file, line);
            World world;
            Subject subject(world);
            Random r(seed);
            const std::string result = family.run(r, world, subject), name = std::string(family.name) + ' ' + std::to_string(seed);
            const std::string got = tree_cases::hashed(result) + ' ' + name;
            CHECK_EQ(got, line);
            if (got != line && ++shownCases <= 2) std::printf("%s gave\n%s\n", name.c_str(), result.c_str());
        }
    }
    CHECK(!std::getline(file, line));
}
