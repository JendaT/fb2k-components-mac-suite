//
//  PickerCasesTests.cpp
//  foo_plorg
//
//  LinkPickerModel against tests/fixtures/link_picker.txt: a hash of all that a sequence of PickerCases.h showed.
//

#include "common/tests/Check.h"
#include "plorg/LinkPickerModel.h"
#include "plorg/tests/FakeLinks.h"
#include "plorg/tests/Fixture.h"
#include "plorg/tests/PickerCases.h"

#include <algorithm>
#include <functional>
#include <memory>
#include <set>
#include <string>
#include <utility>
#include <vector>

using namespace jl::plorg;
using namespace picker_cases;

namespace {

struct Ids final : PlaylistIds {
    explicit Ids(World &w) : world(w) {}
    bool available() override { return world.ids; }
    std::optional<jl::Uuid> at(size_t) override { return std::nullopt; }
    std::optional<size_t> find(const jl::Uuid &id) override {
        for (size_t i = 0; i < world.playlists.size(); i++) {
            if (jl::Uuid::parse(idText(world.playlists[i])) == id) return i;
        }
        return std::nullopt;
    }
    World &world;
};

struct WorldLinks final : FakeLinks {
    explicit WorldLinks(World &w) : world(w) {}
    std::vector<LinkInfo> links() override { return world.links; }
    void loadRemote(std::function<void(std::shared_ptr<const RemoteNode>, const std::optional<std::string> &)> done) override { loaded = std::move(done); }
    WhyNot whyNotName(const std::string &name) override { return World::whyNotName(name); }
    WhyNot link(const std::string &playlist, const RemoteNode &to, LinkStart start) override {
        return world.linked("link " + shown(playlist) + ' ' + to.remoteId + ' ' + std::to_string(static_cast<int>(start)));
    }
    WhyNot linkToNew(const std::string &playlist, const std::string &name, const Strings &folder) override {
        return world.linked("new " + shown(playlist) + ' ' + shown(name) + " in" + tree_cases::shown(folder));
    }
    WhyNot relink(const std::string &linkId, const RemoteNode &to, LinkStart start) override {
        return world.linked("relink " + linkId + ' ' + to.remoteId + ' ' + std::to_string(static_cast<int>(start)));
    }
    void unlink(const std::string &linkId) override { world.note("unlink " + linkId); }
    void import(const RemoteNode &from, const Strings &folder, bool linked, std::function<void(const std::optional<std::string> &, const std::string &)> done) override {
        world.note("import " + from.remoteId + " to" + shown(folder) + (linked ? " linked" : ""));
        imported = std::move(done);
    }

    World &world;
    std::function<void(std::shared_ptr<const RemoteNode>, const std::optional<std::string> &)> loaded;
    std::function<void(const std::optional<std::string> &, const std::string &)> imported;
};

// With a list as the controls keep it.
struct Subject final : PickerSubject {
    explicit Subject(World &w) : world(w), links(w) {}

    void open() override {
        model = std::make_unique<LinkPickerModel>(
            LinkPickerModel::Services{links, std::make_shared<Ids>(world), [](size_t n) { return std::to_string(n); }},
            LinkPickerModel::Purpose{world.playlistName, world.title, world.relinking, world.folder, [this](const std::string &name) { world.note("imported " + shown(name)); }},
            LinkPickerModel::View{[this] { restore(model->top()); }, [] {}, [this] { isClosed = true; }});
        heading = model->heading();
        model->load();
    }
    void answerLoad() override {
        std::exchange(links.loaded, nullptr)(world.root ? std::make_shared<const RemoteNode>(*world.root) : nullptr, world.loadProblem);
    }

    struct Line {
        PickerItem *item;
        size_t level;
    };
    void collect(const std::vector<PickerItem *> &items, size_t level, std::vector<Line> &out) const {
        for (PickerItem *item : items) {
            out.push_back({item, level});
            if (openOnes.contains(item)) collect(item->shown, level + 1, out);
        }
    }
    std::vector<Line> lines() const {
        std::vector<Line> out;
        collect(model->top(), 0, out);
        return out;
    }
    // What is open in a folder that closes is closed too, and opens with it again unless the list was filled anew.
    void open(PickerItem *item) {
        if (!openOnes.insert(item).second) return;
        model->expansionChanged(*item, true);
        for (PickerItem *child : item->shown) {
            if (remembered.erase(child) > 0) open(child);
        }
    }
    void close(PickerItem *item) {
        for (PickerItem *child : item->shown) {
            if (!openOnes.contains(child)) continue;
            close(child);
            remembered.insert(child);
        }
        openOnes.erase(item);
        model->expansionChanged(*item, false);
    }
    void restore(const std::vector<PickerItem *> &items) {
        for (PickerItem *item : items) {
            if (!item->expanded) continue;
            openOnes.insert(item);
            std::vector<PickerItem *> children;
            for (const auto &child : item->children) children.push_back(child.get());
            restore(children);
        }
    }
    void openAll(const std::vector<PickerItem *> &items) {
        for (PickerItem *item : items) {
            if (!item->isFolder) continue;
            openOnes.insert(item);
            openAll(item->shown);
        }
    }
    bool isThere(const PickerItem *item) const {
        const auto all = lines();
        return !item || std::ranges::any_of(all, [&](const Line &line) { return line.item == item; });
    }
    void choose(PickerItem *item) {
        selected = isThere(item) ? item : nullptr;
        model->select(selected);
    }

    void search(const std::string &text) override {
        typed = text;
        if (!model->buttons().list) return;
        const auto found = model->search(text);
        if (!found) return;
        openOnes.clear();
        remembered.clear();
        if (found->all) restore(model->top());
        else openAll(model->top());
        choose(found->select);
    }
    size_t rows() override { return model->buttons().list ? lines().size() : 0; }
    void select(size_t row) override {
        PickerItem *item = lines().at(row).item;
        if (item->problem || item == selected) return;
        choose(item);
    }
    void toggle(size_t row) override {
        PickerItem *item = lines().at(row).item;
        if (!item->isFolder) return;
        if (openOnes.contains(item)) close(item);
        else open(item);
        if (!isThere(selected)) choose(nullptr);
    }
    void keepLinked(bool on) override {
        if (model->buttons().keepLinked) model->setKeepLinked(on);
    }
    void create(bool isFolder, const std::string &name) override {
        const auto question = isFolder ? model->newFolder() : model->newPlaylist();
        const auto whyNot = model->whyNotName(name);
        world.asked(question.title, question.place, question.suggestion, whyNot);
        if (whyNot) return;
        PickerItem *before = selected;
        const bool wasSearching = model->searching();
        const auto [item, isNew] = model->add(question, name);
        if (isNew) remembered.clear();
        if (isNew && wasSearching) {
            typed.clear();
            openOnes.clear();
            restore(model->top());
            choose(before);
        }
        std::vector<PickerItem *> folders;
        for (PickerItem *folder = item.parent; folder; folder = folder->parent) folders.insert(folders.begin(), folder);
        for (PickerItem *folder : folders) open(folder);
        choose(&item);
    }
    void pick(LinkStart start) override {
        if (!model->buttons().pick) return;
        if (!model->pick(start)) world.note("beep");
    }
    void answerImport(const std::optional<std::string> &newName, const std::string &message) override { std::exchange(links.imported, nullptr)(newName, message); }
    bool closed() override { return isClosed; }

    std::string screen() override {
        Screen out;
        out.part("heading", heading);
        if (const auto &status = model->status()) out.part(status->busy ? "busy" : "status", status->text);
        for (const Line &line : lines()) {
            const auto row = model->row(*line.item);
            out.row(line.item == selected, line.level, line.item->isFolder ? std::optional(openOnes.contains(line.item)) : std::nullopt, row.name, row.note, row.toolTip, row.usable);
        }
        out.part("search", typed);
        out.part("message", model->message());
        const auto b = model->buttons();
        if (!b.finished) out.part(b.pick ? "pick" : "no pick", model->pickTitle());
        out.text += std::string(b.finished ? "close" : "cancel") + (b.list ? " list" : "") + (b.busy ? " runs" : "");
        if (model->importing()) out.text += b.keepLinked ? " keep" : "";
        else out.text += std::string(b.start ? " start" : "") + (b.create ? " create" : "");
        out.text += '\n';
        return out.text;
    }

    World &world;
    WorldLinks links;
    std::unique_ptr<LinkPickerModel> model;
    std::set<PickerItem *> openOnes, remembered;
    PickerItem *selected = nullptr;
    std::string typed, heading;
    bool isClosed = false;
};

} // namespace

TEST(recordedSequences) {
    checkFixture("link_picker.txt", kSeeds, [](uint32_t seed) {
        World world;
        Subject subject(world);
        return run(seed, world, subject);
    });
}

// A folder that was added just before is no new one either: the search stays.
TEST(sameNewFolderAgain) {
    World world;
    world.playlistName = world.title = "Mine";
    world.root = RemoteNode{.name = "Root", .path = {}, .isFolder = true, .children = {}, .remoteId = "", .trackCount = 0, .problem = {}};
    Subject subject(world);
    subject.open();
    subject.answerLoad();
    subject.select(0);
    subject.create(true, "X");
    PickerItem *folder = subject.selected;
    CHECK_EQ(folder->name, "X");
    subject.search("X");
    subject.select(0);
    subject.create(true, "X");
    CHECK(subject.model->searching());
    CHECK_EQ(subject.typed, "X");
    CHECK(subject.selected == folder);
    CHECK_EQ(subject.rows(), 2u);
    subject.select(0);
    subject.create(true, "Y");
    CHECK(!subject.model->searching());
    CHECK_EQ(subject.typed, "");
    CHECK_EQ(subject.rows(), 3u);
}

TEST(firstPick) {
    PickerItem folder, refused, first, second;
    folder.isFolder = true;
    refused.problem = "Linked already";
    CHECK(LinkPickerModel::firstPick(std::vector{&folder, &refused, &first, &second}) == &first);
    CHECK(!LinkPickerModel::firstPick(std::vector{&folder, &refused}));
    CHECK(!LinkPickerModel::firstPick({}));
}
