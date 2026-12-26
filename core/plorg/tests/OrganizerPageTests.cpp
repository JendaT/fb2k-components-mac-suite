//
//  OrganizerPageTests.cpp
//  foo_plorg
//
//  OrganizerPage against tests/fixtures/preferences.txt, a hash of all that a sequence of PageCases.h showed and stored;
//  and where the rows go.
//

#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "plorg/OrganizerPage.h"
#include "plorg/TreeText.h"
#include "plorg/tests/Fixture.h"
#include "plorg/tests/PageCases.h"

#include <algorithm>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

using namespace jl::plorg;
using namespace page_cases;

namespace {

NodePtr node(const tree_cases::Spec &s) {
    const NodePtr out = makeNode(s.folder ? PlaylistNode::Kind::Folder : PlaylistNode::Kind::Playlist, s.name);
    for (const auto &child : s.children) out->add(node(child));
    return out;
}

struct Host final : PlaylistHost {
    explicit Host(World &w) : world(w) {}
    size_t count() override { return world.playlists.size(); }
    std::string name(size_t index) override { return world.playlists.at(index); }
    std::optional<size_t> find(const std::string &name) override {
        const auto found = std::ranges::find(world.playlists, name);
        return found == world.playlists.end() ? std::nullopt : std::optional(static_cast<size_t>(found - world.playlists.begin()));
    }
    bool rename(size_t index, const std::string &name) override {
        world.playlists.at(index) = name;
        return true;
    }
    World &world;
};
struct File final : TreeFile {
    std::string path() override { return ""; }
    std::optional<std::string> load() override { return text; }
    void save(const std::string &saved) override { text = saved; }
    std::string text;
};
struct Log final : jl::Log {
    explicit Log(World &w) : world(w) {}
    void line(std::string_view text) override {
        if (text.starts_with("Path-encoded")) world.note("log " + std::string(text));
    }
    World &world;
};
struct Prompts final : jl::Prompts {
    explicit Prompts(World &w) : world(w) {}
    void ask(jl::Prompt p, std::function<void(int)> onMain) override {
        world.asked(p.title, p.message, p.buttons);
        if (late) return late->push_back(std::move(onMain));
        onMain(world.answer);
    }
    std::optional<std::vector<std::function<void(int)>>> late;  // set: answered by the test
    World &world;
};

const std::vector<PageRow> &rows() {
    static const std::vector<PageRow> all = organizerPageRows(jl::path::Style::Posix);
    return all;
}
size_t indexOf(const std::string &id) {
    return static_cast<size_t>(std::ranges::find(rows(), id, [](const PageRow &row) { return row.row.id; }) - rows().begin());
}

struct Subject final : PageSubject {
    explicit Subject(World &w, jl::path::Style s = jl::path::Style::Posix) : world(w), style(s) {}

    void open() override {
        for (const auto &[key, value] : world.numbers) settings->setInt(key, value);
        for (const auto &[key, value] : world.texts) settings->setString(key, value);
        for (const std::string &folder : world.folders) files->addFolder(folder);
        Nodes roots;
        for (const auto &s : world.tree) roots.push_back(node(s));
        file->text = treeText(roots, "%node_name%");
        tree.load();
        organizer.load();
        if (organizer.ticked(page::kMirrorEnabled)) popup = organizer.disks();
        back();
    }
    void back() {
        for (const Switch &s : kSwitches) {
            const int value = static_cast<int>(settings->getInt(s.key, -1));
            if (value >= 0) world.numbers[s.key] = value;
        }
        for (const char *key : kTexts) {
            const std::string value = settings->getString(key, "?");
            if (value != "?") world.texts[key] = value;
        }
    }
    void tick(const std::string &id) override {
        organizer.setTicked(id, !organizer.ticked(id));
        if (id == page::kMirrorEnabled && organizer.ticked(id)) popup = organizer.disks();
        back();
    }
    void take(const std::string &id, const OrganizerPage::Entry &entry) {
        if (entry.refusal) world.note("beep");
        refusals.erase(id);
        if (entry.refusal) refusals[id] = *entry.refusal;
        back();
    }
    void enter(Field field, const std::string &text) override {
        switch (field) {
            case Field::NodeFormat:
                organizer.typeNodeFormat(text);
                organizer.save();
                back();
                break;
            case Field::Subfolder: take(page::kMirrorSubfolder, organizer.enterSubfolder(text)); break;
            case Field::ShareFolder: take(page::kMirrorShareFolder, organizer.enterShareFolder(text)); break;
            case Field::Collection: take(page::kTraktorCollection, organizer.enterCollection(text)); break;
        }
    }
    void reset() override {
        organizer.reset();
        back();
    }
    void disksChanged() override {
        if (organizer.ticked(page::kMirrorEnabled)) popup = organizer.disks();
    }
    void chooseDisk(size_t index) override {
        popup.selected = index;
        if (!organizer.chooseDisk(popup.choices.at(index).second)) return;
        popup = organizer.disks();
        refusals.erase(page::kMirrorSubfolder);
        back();
    }
    size_t disks() override { return organizer.ticked(page::kMirrorEnabled) ? popup.choices.size() : 0; }
    void askSubfolder() override {
        question = organizer.askSubfolder(popup.choices.at(popup.selected).second);
        world.note(question ? "choose " + shown(question->message) + ' ' + shown(question->start) : "beep");
    }
    void takeSubfolder(const std::string &path) override { take(page::kMirrorSubfolder, organizer.takeSubfolder(question->disk, path)); }

    std::string screen() override {
        Screen out;
        for (const Switch &s : kSwitches) out.tick(s.id, organizer.ticked(s.id));
        out.text += '\n';
        const auto field = [&](const char *id, const std::string &text) {
            const auto refused = refusals.find(id);
            out.field(id, text, refused == refusals.end() ? rows()[indexOf(id)].row.help : refused->second, refused != refusals.end());
        };
        field(page::kNodeFormat, organizer.nodeFormat());
        for (const char *id : {page::kMirrorSubfolder, page::kMirrorShareFolder, page::kTraktorCollection}) field(id, organizer.text(id));
        if (disks() > 0) {
            Strings titles;
            for (const auto &[title, disk] : popup.choices) titles.push_back(title);
            out.choices(titles, popup.selected, popup.connected);
        }
        return out.text;
    }

    World &world;
    jl::path::Style style;
    std::shared_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>();
    std::shared_ptr<File> file = std::make_shared<File>();
    std::shared_ptr<Log> log = std::make_shared<Log>(world);
    std::shared_ptr<Prompts> prompts = std::make_shared<Prompts>(world);
    PlaylistTree tree{{std::make_shared<Host>(world), file, settings, log, std::make_shared<jl::ManualExecutor>()}};
    OrganizerPage organizer{{.settings = settings,
                             .tree = tree,
                             .files = files,
                             .prompts = prompts,
                             .log = log,
                             .disks =
                                 [this] {
                                     std::vector<MirrorVolume> out;
                                     for (const Disk &disk : world.disks) out.push_back({.uuid = disk.uuid, .name = disk.name, .mountPath = disk.mount, .device = {}});
                                     return out;
                                 },
                             .home = kHome,
                             .style = style},
                            {.refresh = [] {},
                             .settingsChanged = [this] { world.note("settings"); },
                             .mirrorChanged = [this] { world.note("mirror"); },
                             .traktorChanged = [this] { world.note("traktor"); }}};
    OrganizerPage::DiskChoices popup;
    std::optional<OrganizerPage::FolderQuestion> question;
    std::map<std::string, std::string> refusals;
};

// Texts of 14 a line, buttons of 80 x 20.
PageMeasure measure() {
    return {.label = [](size_t, double) { return 14.0; },
            .help = [](size_t row, double width) { return rows()[row].row.help.size() * 6.0 > width ? 28.0 : 14.0; },
            .title = [](size_t) { return 13.0; },
            .field = [](size_t) { return 21.0; },
            .button = [](size_t) { return jl::Size{80, 20}; },
            .reset = {120, 20},
            .resetOverhang = 3};
}
bool isRect(const jl::Rect &r, double x, double y, double w, double h) {
    return r.x == x && r.y == y && r.w == w && r.h == h;
}

} // namespace

TEST(recordedSequences) {
    checkFixture("preferences.txt", kSeeds, [](uint32_t seed) {
        World world;
        Subject subject(world);
        return run(seed, world, subject);
    });
}

TEST(rowsOfEachPlatform) {
    const auto ids = [](const std::vector<PageRow> &all) {
        std::set<std::string> out;
        for (const PageRow &row : all) CHECK(out.insert(row.row.id).second);
        return out;
    };
    const auto mac = ids(rows()), windows = ids(organizerPageRows(jl::path::Style::Windows));
    CHECK_EQ(rows().size(), 39u);
    CHECK(!windows.contains("volumeSync"));
    CHECK(!windows.contains(page::kLinkPathsEnabled));
    CHECK(windows.contains(page::kMirrorEnabled));
    CHECK(std::ranges::includes(mac, windows));
}

TEST(cardsInTwoColumns) {
    const PageLayout layout = layoutPage(rows(), [](const std::string &) { return false; }, measure());
    CHECK(layout.title == (jl::Point{20, 20}));
    // The first card: three switches, and one with a text below.
    CHECK(isRect(layout.rows[0].control, 20, 52, 302, 14 + 13 + 10 + 3 * 33 + 21 + 28 + 14));
    CHECK(isRect(layout.rows[0].label, 34, 66, 0, 13));
    CHECK(isRect(layout.rows[1].control, 34, 89, 274, 18));
    CHECK(isRect(layout.rows[2].control, 34, 122, 274, 18));
    CHECK(isRect(layout.rows[4].help, 54, 209, 254, 28));
    const RowBoxes &volumes = layout.rows[indexOf("Network volumes")];
    CHECK_EQ(volumes.control.x, 338);
    CHECK_EQ(volumes.control.y, 52);
    // What is below the switches of Traktor and the SSD isn't there.
    for (const char *id : {page::kTraktorCollection, page::kTraktorChoose, page::kTraktorFolders, page::kMirrorDisk, page::kMirrorRescan, "mirrorField"}) CHECK(!layout.rows[indexOf(id)].shown);
    CHECK(layout.rows[indexOf(page::kLinkPathsFolder)].shown);
    const jl::Rect &traktor = layout.rows[indexOf("Traktor")].control, &mirror = layout.rows[indexOf("Mirror SSD")].control;
    CHECK(isRect(layout.reset, 20, std::max(traktor.bottom(), mirror.bottom()) + 16, 120, 20));
    CHECK_EQ(layout.size.w, 660);
    CHECK_EQ(layout.size.h, layout.reset.bottom() + 3 + 20);
}

TEST(buttonBesideAField) {
    const PageLayout layout = layoutPage(rows(), [](const std::string &id) { return id == page::kMirrorEnabled; }, measure());
    const RowBoxes &disk = layout.rows[indexOf(page::kMirrorDisk)], &folder = layout.rows[indexOf(page::kMirrorSubfolder)];
    const jl::Rect &button = layout.rows[indexOf(page::kMirrorChoose)].control;
    CHECK(disk.shown);
    CHECK(isRect(disk.control, 350, disk.label.y + 21, 278, 26));
    CHECK_EQ(folder.label.y, disk.control.y + 30 + 12);
    CHECK(isRect(folder.control, 352, folder.label.y + 21, 274 - 80 - 8, 22));
    CHECK(isRect(button, 352 + 274 - 80, folder.control.y + 1, 80, 20));
    CHECK_EQ(folder.help.y, folder.control.y + 22 + 4);
}

// A disk without a stored switch counts as switched on. Without the disk the switch stays as it is until the page opens again.
TEST(switchStaysWithoutADisk) {
    World world;
    world.numbers.clear();
    world.texts[keys::kMirrorVolumeUUID] = "AAAA";
    Subject subject(world);
    subject.open();
    CHECK(subject.organizer.ticked(page::kMirrorEnabled));
    CHECK(subject.organizer.chooseDisk({}));
    CHECK(subject.organizer.ticked(page::kMirrorEnabled));
    const PageLayout layout = layoutPage(rows(), [&](const std::string &id) { return subject.organizer.ticked(id); }, measure());
    CHECK(layout.rows[indexOf(page::kMirrorDisk)].shown);
}

// Two of the same name in different folders: one gets another name, and the tree file has it at once.
TEST(namesChangedByLeavingAreSaved) {
    World world;
    world.numbers[keys::kPathEncodedNames] = 1;
    world.tree = {{true, false, "A", {{false, false, "Mix", {}}}}, {true, false, "B", {{false, false, "Mix", {}}}}};
    world.playlists = {"A \u00BB Mix", "B \u00BB Mix"};
    Subject subject(world);
    subject.open();
    subject.organizer.setTicked(page::kEncodedNames, false);
    CHECK((world.playlists == Strings{"Mix", "Mix (2)"}));
    CHECK(subject.file->text.find("Mix (2)") != std::string::npos);
}

// The question comes later than the click, so the switch can be clicked again before it.
TEST(clickedAgainBeforeTheQuestion) {
    World world;
    world.numbers[keys::kPathEncodedNames] = 1;
    world.tree = {{true, false, "A", {{false, false, "Mix", {}}}}, {true, false, "B", {{false, false, "Mix", {}}}}};
    world.playlists = {"A \u00BB Mix", "B \u00BB Mix"};
    Subject subject(world);
    subject.open();
    subject.prompts->late.emplace();
    for (const bool on : {false, true, false, true}) subject.organizer.setTicked(page::kEncodedNames, on);
    CHECK_EQ(subject.prompts->late->size(), 2u);
    subject.prompts->late->at(0)(0);
    CHECK(!subject.organizer.ticked(page::kEncodedNames));
    CHECK(!subject.settings->getBool(keys::kPathEncodedNames, true));
    const Strings names = world.playlists;
    CHECK((names == Strings{"Mix", "Mix (2)"}));
    world.log.clear();
    subject.prompts->late->at(1)(0);
    CHECK(world.playlists == names);
    CHECK(world.log.empty());
}

TEST(textsOnWindows) {
    using jl::path::Style;
    const auto help = [](Style style) {
        const auto all = organizerPageRows(style);
        return std::ranges::find(all, page::kMirrorShareFolder, [](const PageRow &row) { return row.row.id; })->row.help;
    };
    CHECK_EQ(help(Style::Posix), "The folder foobar2000's track paths start with, usually the share's link (the link folder under Adding files).");
    CHECK_EQ(help(Style::Windows), "The folder foobar2000's track paths start with, such as Z:\\Music or \\\\server\\share.");
    World world;
    Subject subject(world, Style::Windows);
    for (const char *typed : {"D:\\Music", "C:/x", "..\\x", "\\x"}) {
        CHECK_EQ(subject.organizer.enterSubfolder(typed).refusal.value_or(""), "Refused: enter a folder on the SSD, without the drive, \"..\" or a leading \"\\\".");
    }
    CHECK(!subject.organizer.enterSubfolder("Music\\House").refusal);
}

TEST(linkFolder) {
    World world;
    Subject subject(world);
    const auto entered = subject.organizer.enterLinkFolder(" ~/share/ ", "/old");
    CHECK_EQ(entered.text, "/Users/me/share");
    CHECK(entered.stored);
    CHECK(!entered.refusal);
    CHECK(!subject.organizer.enterLinkFolder("/old", "/old").stored);
    CHECK(subject.organizer.enterLinkFolder(" ", "/old").stored);
    const auto refused = subject.organizer.enterLinkFolder("share", "/old");
    CHECK_EQ(refused.text, "/old");
    CHECK_EQ(refused.refusal.value_or(""), "Refused: the link folder must be absolute or start with ~/.");
}

TEST(formatWhileItIsTyped) {
    World world;
    Subject subject(world);
    subject.open();
    subject.organizer.typeNodeFormat("%count%");
    CHECK(world.log.empty());
    subject.organizer.setTicked("icons", true);
    CHECK_EQ(world.log, "settings\n");
    CHECK_EQ(subject.settings->getString(keys::kNodeFormat, ""), "%count%");
    CHECK_EQ(subject.tree.nodeFormat, "%count%");
}

TEST(countText) {
    CHECK_EQ(mirrorCountText("1,234"), "1,234 playlist tracks under the share folder");
}
