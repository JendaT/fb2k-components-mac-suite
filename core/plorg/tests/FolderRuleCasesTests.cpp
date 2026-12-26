//
//  FolderRuleCasesTests.cpp
//  foo_plorg
//
//  FolderRuleEditor against tests/fixtures/folder_rules.txt: a hash of all that a sequence of FolderRuleCases.h showed.
//

#include "common/tests/Check.h"
#include "plorg/FolderRuleEditor.h"
#include "plorg/tests/FakeLinks.h"
#include "plorg/tests/FolderRuleCases.h"
#include "plorg/tests/Fixture.h"

#include <functional>
#include <optional>
#include <string>
#include <utility>
#include <vector>

using namespace jl::plorg;
using namespace folder_rule_cases;

namespace {

struct WorldLinks final : FakeLinks {
    explicit WorldLinks(World &w) : world(w) {}
    std::optional<Rules> savedRules() override { return world.saved; }
    void saveRules(const Rules &rules) override { world.note("saved\n" + described(rules)); }
    void suggestRules(std::function<void(const Rules &, const std::optional<std::string> &)> done) override { suggested = std::move(done); }

    World &world;
    std::function<void(const Rules &, const std::optional<std::string> &)> suggested;
};

FolderRuleEditor::Services services(World &world, PlaylistLinks &links, jl::path::Style style = jl::path::Style::Posix) {
    return {.links = links,
            .disks =
                [&world] {
                    std::vector<MirrorVolume> out;
                    for (const auto &[name, uuid] : world.disks) out.push_back({.uuid = uuid, .name = name, .mountPath = "/Volumes/" + name, .device = {}});
                    return out;
                },
            .shorten = shortened,
            .expand = expanded,
            .style = style};
}

struct Subject final : FolderRuleSubject {
    explicit Subject(World &w) : world(w), links(w) {}
    void open() override { editor.load(); }
    void answer(const Rules &rules, const std::optional<std::string> &problem) override { std::exchange(links.suggested, nullptr)(rules, problem); }
    void suggest() override { editor.suggest(); }
    size_t rows() override { return editor.rows().size(); }
    void select(size_t row) override { selected = row; }
    void type(size_t row, size_t column, const std::string &text) override { editor.setText(row, static_cast<FolderRuleEditor::Column>(column), text); }
    void tick(size_t row, bool on) override { editor.setNewTracks(row, on); }
    void add() override { selected = editor.add(); }
    void remove() override {
        if (selected) selected = editor.remove(*selected);
    }
    void save() override {
        const auto wrong = editor.save();
        isClosed = !wrong;
        if (!wrong) return;
        world.note("beep");
        selected = wrong;
    }
    bool closed() override { return isClosed; }
    std::string screen() override {
        Screen out;
        for (size_t i = 0; i < editor.rows().size(); i++) {
            const FolderRule &rule = editor.rows()[i];
            out.row(i == selected, rule.volume, rule.prefix, rule.folder, rule.newTracks);
        }
        out.rest(editor.message().text, editor.message().problem, editor.busy(), selected.has_value());
        return out.text;
    }

    World &world;
    WorldLinks links;
    std::optional<size_t> selected;
    FolderRuleEditor editor{services(world, links), {.loaded = [this] { selected.reset(); }, .refresh = [] {}}};
    bool isClosed = false;
};

} // namespace

TEST(recordedSequences) {
    checkFixture("folder_rules.txt", kSeeds, [](uint32_t seed) {
        World world;
        Subject subject(world);
        return run(seed, world, subject);
    });
}

// A defect that stays: "~nobody" is no folder.
TEST(unknownUserPasses) {
    World world;
    world.saved = Rules{{.volume = "Disk", .prefix = "", .folder = "~nobody/Music", .volumeUUID = "", .newTracks = false}};
    WorldLinks links(world);
    FolderRuleEditor editor(services(world, links), {[] {}, [] {}});
    editor.load();
    CHECK(!editor.save());
    CHECK_EQ(world.log, "saved\n  \"Disk\" \"\" \"~nobody/Music\" \"\"\n\n");
}

TEST(windowsPaths) {
    World world;
    world.saved = Rules{{.volume = "C:", .prefix = "", .folder = "D:\\Music", .volumeUUID = "", .newTracks = false}};
    WorldLinks links(world);
    FolderRuleEditor editor(services(world, links, jl::path::Style::Windows), {[] {}, [] {}});
    editor.load();
    CHECK(!editor.save());
    editor.setText(0, FolderRuleEditor::Column::Folder, "/Volumes/Music");
    CHECK_EQ(editor.save(), 0u);
    CHECK_EQ(editor.message().text, "Enter the whole path of the foobar2000 folder.");
}

TEST(answerAfterClosing) {
    World world;
    WorldLinks links(world);
    {
        FolderRuleEditor editor(services(world, links), {[] {}, [] {}});
        editor.load();
        CHECK(editor.busy());
    }
    links.suggested({}, std::nullopt);
}
