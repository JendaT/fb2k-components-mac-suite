#include "common/tests/Check.h"
#include "playback_controls/ArrangementEditor.h"
#include "playback_controls/tests/FaultySettings.h"
#include <random>

using namespace jl;
using namespace jl::playback_controls;

namespace {
using enum ItemType;

const PanelKey kMain{"main"}, kPane{"shell.pane"};
const std::string kPrefix = "foo_jl_playback_controls.";

Item group(std::vector<Item> items) { Item i(Group); i.children = std::move(items); return i; }

// "P" Previous, "S" Stop, "Y" PlayPause, "N" Next, "M" Mute, "A" Art, "_" a space, "?" unknown, "(..)" a group
std::string text(const std::vector<Item>& items) {
    std::string s;
    for (const Item& i : items) {
        switch (i.type) {
            case Previous: s += "P"; break;
            case Stop: s += "S"; break;
            case PlayPause: s += "Y"; break;
            case Next: s += "N"; break;
            case Mute: s += "M"; break;
            case Art: s += "A"; break;
            case Space: s += "_"; break;
            case Group: s += "(" + text(i.children) + ")"; break;
            default: s += "?";
        }
    }
    return s;
}
// "lead[left,centre,right/left,centre,right]trail"
std::string text(const Arrangement& a) {
    std::string s = text(a.lead) + "[";
    for (std::size_t r = 0; r < a.rows.size(); r++) {
        s += (r ? "/" : "") + text(a.rows[r].zones[0]) + "," + text(a.rows[r].zones[1]) + "," + text(a.rows[r].zones[2]);
    }
    return s + "]" + text(a.trail);
}

struct Setup {
    std::shared_ptr<FaultySettings> settings = std::make_shared<FaultySettings>();
    ArrangementStore store{settings, [n = 0]() mutable { return "id-" + std::to_string(++n); }};
    std::unique_ptr<ArrangementEditor> editor;

    // A[PSY,,N/(SM),,]  with the ids 1 to 8
    Setup() {
        Arrangement a;
        a.id = "mine";
        a.name = "Mine";
        a.lead = {Item(Art)};
        a.rows = {{.zones = {{{Item(Previous), Item(Stop), Item(PlayPause)}, {}, {Item(Next)}}}}, {.zones = {{{group({Item(Stop), Item(Mute)})}, {}, {}}}}};
        CHECK(static_cast<bool>(store.save(a)));
        CHECK(static_cast<bool>(store.choose(kMain, "mine")));
        edit("mine");
    }
    void edit(const std::string& id, std::optional<PanelKey> panel = kMain) { editor = std::make_unique<ArrangementEditor>(store, id, std::move(panel)); }

    // The arrangement after a change that has to work, with the type of what is selected. It is what the panel shows, with the same ids.
    std::string after(const Status& done) {
        CHECK(static_cast<bool>(done));
        return shown();
    }
    std::string shown() {
        const Arrangement panel = store.forPanel(kMain);
        std::vector<ItemId> ids, expected;
        eachItem(panel, [&](const Item& i) { expected.push_back(i.id); });
        std::string selected;
        eachItem(editor->now(), [&](const Item& i) {
            ids.push_back(i.id);
            if (i.id == editor->selected()) selected = " " + text({i}) + std::to_string(i.id);
        });
        CHECK(ids == expected && sameContent(panel, editor->now()));
        return text(editor->now()) + selected;
    }
};
DropPlace at(std::size_t row, Zone zone, std::size_t index, std::optional<ItemId> group = {}) { return {.row = row, .zone = zone, .index = index, .group = group}; }
ErrorKind kind(const Status& s) { return s ? ErrorKind::None : s.error().kind; }
constexpr const char* kStart = "A[PSY,,N/(SM),,]";
}

TEST(insert) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    CHECK_EQ(s.shown(), kStart);
    CHECK_EQ(s.after(e.insert(Item(Mute), at(0, Zone::Left, 1))), "A[PMSY,,N/(SM),,] M3");
    CHECK_EQ(s.after(e.insert(Item(Next), at(1, Zone::Centre, 0))), "A[PMSY,,N/(SM),N,] N10");
    CHECK_EQ(s.after(e.insert(Item(Next), at(1, Zone::Left, 1, 7))), "A[PMSY,,N/(SNM),N,] N9");
    CHECK_EQ(s.after(e.insert(Item(Art), at(9, Zone::Trail, 9))), "A[PMSY,,N/(SNM),N,]A A12");
    CHECK_EQ(s.after(e.insert(Item(Mute), at(9, Zone::Lead, 0))), "MA[PMSY,,N/(SNM),N,]A M1");
    CHECK_EQ(s.after(e.insert(group({Item(Stop)}), at(0, Zone::Right, 1))), "MA[PMSY,,N(S)/(SNM),N,]A (S)8");

    CHECK_EQ(kind(e.insert(Item(Mute), at(2, Zone::Left, 0))), ErrorKind::NotFound);
    CHECK_EQ(kind(e.insert(Item(Mute), at(0, Zone::Left, 0, 3))), ErrorKind::NotFound);   // that is no group
    CHECK_EQ(kind(e.insert(group({Item(Stop)}), at(1, Zone::Left, 0, 10))), ErrorKind::Denied);
    CHECK_EQ(s.shown(), "MA[PMSY,,N(S)/(SNM),N,]A (S)8");
}

TEST(move) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    CHECK_EQ(s.after(e.move(2, at(0, Zone::Left, 2))), "A[SPY,,N/(SM),,] P3");   // before the third, as the zone was
    CHECK_EQ(s.after(e.move(3, at(0, Zone::Left, 3))), "A[SYP,,N/(SM),,] P4");
    CHECK_EQ(s.after(e.move(4, at(0, Zone::Left, 0))), "A[PSY,,N/(SM),,] P2");
    CHECK_EQ(s.after(e.move(2, at(1, Zone::Left, 0))), "A[SY,,N/P(SM),,] P5");
    CHECK_EQ(s.after(e.move(5, at(1, Zone::Left, 2, 6))), "A[SY,,N/(SMP),,] P8");
    CHECK_EQ(s.after(e.move(8, at(1, Zone::Left, 0, 5))), "A[SY,,N/(PSM),,] P6");
    CHECK_EQ(s.after(e.move(5, at(0, Zone::Trail, 0))), "A[SY,,N/,,](PSM) (PSM)5");
    CHECK_EQ(s.after(e.move(1, at(0, Zone::Centre, 0))), "[SY,A,N/,,](PSM) A3");
    CHECK_EQ(kind(e.move(99, at(0, Zone::Left, 0))), ErrorKind::NotFound);
    CHECK_EQ(kind(e.move(1, at(5, Zone::Left, 0))), ErrorKind::NotFound);
    CHECK(!e.move(5, at(0, Zone::Trail, 0, 5)));                   // into itself

    int told = 0;                                                  // to where it is
    const auto token = e.changed().add([&] { told++; });
    s.settings->written.clear();
    for (const std::size_t index : {0u, 1u}) CHECK_EQ(s.after(e.move(3, at(0, Zone::Centre, index))), "[SY,A,N/,,](PSM) A3");
    CHECK(s.settings->written.empty() && told == 0);
}

TEST(remove) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    CHECK_EQ(s.after(e.remove(2)), "A[SY,,N/(SM),,] S2");
    CHECK_EQ(s.after(e.remove(3)), "A[S,,N/(SM),,] S2");           // the one before the last
    CHECK_EQ(s.after(e.remove(5)), "A[S,,N/(M),,] M5");
    CHECK_EQ(s.after(e.remove(5)), "A[S,,N/,,]");                  // the empty group goes too
    CHECK_EQ(s.after(e.remove(1)), "[S,,N/,,]");
    CHECK_EQ(kind(e.remove(7)), ErrorKind::NotFound);
}

TEST(groups) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    CHECK_EQ(s.after(e.group(5, 3)), "A[P(SN)Y,,/(SM),,] (SN)3");
    CHECK_EQ(s.after(e.group(2, 3)), "A[(SNP)Y,,/(SM),,] (SNP)2");
    CHECK_EQ(s.after(e.group(6, 3)), "A[(SYNP),,/(SM),,] (SYNP)2");   // onto one in a group: right after it
    CHECK_EQ(s.after(e.group(9, 1)), "(AM)[(SYNP),,/(S),,] (AM)1");
    CHECK_EQ(s.after(e.group(10, 1)), "(AMS)[(SYNP),,/,,] (AMS)1");
    CHECK_EQ(kind(e.group(1, 5)), ErrorKind::Denied);
    CHECK_EQ(kind(e.group(6, 6)), ErrorKind::NotFound);
    CHECK_EQ(s.after(e.ungroup(5)), "(AMS)[SYNP,,/,,] S5");
    CHECK_EQ(s.after(e.ungroup(1)), "AMS[SYNP,,/,,] A1");
    CHECK_EQ(kind(e.ungroup(1)), ErrorKind::NotFound);
    CHECK_EQ(s.after(e.group(5, 4)), "AMS[(SY)NP,,/,,] (SY)4");    // the one after it
    CHECK_EQ(s.after(e.group(7, 3)), "AM(SN)[(SY)P,,/,,] (SN)3");
}

TEST(change) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    CHECK_EQ(s.after(e.change(8, [](Item& i) { i.size = ItemSize::Extra; i.id = 1; })), std::string(kStart) + " M8");
    CHECK_EQ(s.store.find("mine")->rows[1].zones[0][0].children[1].size, ItemSize::Extra);
    CHECK_EQ(kind(e.change(9, [](Item&) {})), ErrorKind::NotFound);
    CHECK(static_cast<bool>(e.insert(Item(Volume), at(0, Zone::Right, 0))));
    CHECK(static_cast<bool>(e.change(*e.selected(), [](Item& i) { i.width = 5; })));
    CHECK_EQ(e.now().rows[0].zones[2][0].width, 60.0);             // what the panel shows

    CHECK(static_cast<bool>(e.change([](Arrangement& a) { a.spacing = 10; a.margins = true; a.id = a.name = "x"; })));
    CHECK_EQ(s.store.find("mine")->spacing, 10.0);
    CHECK_EQ(s.store.find("mine")->name, "Mine");
    CHECK_EQ(e.selected().value_or(0), 5u);

    int undone = 0;                                                // a change that changes nothing is none
    CHECK(static_cast<bool>(e.change([](Arrangement& a) { a.spacing = 10; })));
    while (e.undo()) undone++;
    CHECK_EQ(undone, 4);
}

TEST(rows) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    e.select(5);
    CHECK_EQ(s.after(e.addRow()), "A[PSY,,N/(SM),,/,,] N5");
    CHECK_EQ(kind(e.addRow()), ErrorKind::TooLarge);
    CHECK_EQ(s.after(e.removeRow(1)), "A[PSY,,N/,,] N5");
    CHECK_EQ(kind(e.removeRow(2)), ErrorKind::NotFound);
    CHECK_EQ(s.after(e.removeRow(0)), "A[,,]");
    CHECK_EQ(kind(e.removeRow(0)), ErrorKind::Malformed);
    CHECK(e.undo());
    CHECK_EQ(s.shown(), "A[PSY,,N/,,] N5");
}

TEST(steps) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    // One item on its way through all places, and back.
    const std::string way[] = {"A[PSY,,N/(SM),,]", "[APSY,,N/(SM),,]", "[PASY,,N/(SM),,]", "[PSAY,,N/(SM),,]", "[PSYA,,N/(SM),,]", "[PSY,A,N/(SM),,]",
                               "[PSY,,AN/(SM),,]", "[PSY,,NA/(SM),,]", "[PSY,,N/A(SM),,]", "[PSY,,N/(ASM),,]", "[PSY,,N/(SAM),,]", "[PSY,,N/(SMA),,]",
                               "[PSY,,N/(SM)A,,]", "[PSY,,N/(SM),A,]", "[PSY,,N/(SM),,A]", "[PSY,,N/(SM),,]A"};
    e.select(1);
    std::string where;
    const auto go = [&](int direction) {
        where = s.after(e.step(e.selected().value_or(0), direction));
        const std::size_t space = where.find(' ');
        CHECK(space != std::string::npos && where[space + 1] == 'A');   // it stays selected
        where.resize(std::min(space, where.size()));
    };
    for (std::size_t i = 1; i < std::size(way); i++) { go(1); CHECK_EQ(where, way[i]); }
    go(1);                                                         // the end
    CHECK_EQ(where, way[std::size(way) - 1]);
    for (std::size_t i = std::size(way) - 1; i > 0; i--) { go(-1); CHECK_EQ(where, way[i - 1]); }
    go(-1);
    CHECK_EQ(where, way[0]);

    // A group goes past another one, and what leaves a group last takes it away.
    CHECK_EQ(s.after(e.insert(group({Item(Next)}), at(1, Zone::Left, 0))), "A[PSY,,N/(N)(SM),,] (N)6");
    CHECK_EQ(s.after(e.step(6, 1)), "A[PSY,,N/(SM)(N),,] (N)9");
    CHECK_EQ(s.after(e.step(10, -1)), "A[PSY,,N/(SM)N,,] N9");
    CHECK_EQ(kind(e.step(99, 1)), ErrorKind::NotFound);
}

TEST(undoRedoRevert) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    CHECK(!e.undo() && !e.redo());
    e.select(3);
    const std::string a = s.after(e.move(3, at(0, Zone::Right, 1))), b = s.after(e.remove(2)), c = s.after(e.group(4, 3));
    CHECK_EQ(c, "A[Y,,(NS)/(SM),,] (NS)3");
    CHECK(e.undo());
    CHECK_EQ(s.shown(), b);
    CHECK(e.undo());
    CHECK_EQ(s.shown(), a);
    CHECK(e.redo());
    CHECK_EQ(s.shown(), b);
    CHECK(e.undo() && e.undo());
    CHECK_EQ(s.shown(), std::string(kStart) + " S3");
    CHECK(!e.undo());
    CHECK(e.redo() && e.redo() && e.redo());
    CHECK(!e.redo());
    CHECK_EQ(s.shown(), c);

    CHECK(e.undo());                                               // a change ends what could be redone
    CHECK(static_cast<bool>(e.insert(Item(Mute), at(1, Zone::Right, 0))));
    CHECK(!e.redo());
    const std::string last = s.shown();
    e.revert();
    CHECK_EQ(s.shown(), kStart);
    CHECK(e.undo());
    CHECK_EQ(s.shown(), last);
    CHECK(e.redo());
    e.revert();                                                    // nothing left to revert
    CHECK(e.undo());
    CHECK_EQ(s.shown(), last);
}

TEST(aBuiltInIsCopied) {
    Setup s;
    CHECK(static_cast<bool>(s.store.choose(kMain, kCompactId)));
    CHECK(static_cast<bool>(s.store.choose(kPane, kCompactId)));
    s.edit(kCompactId);
    ArrangementEditor& e = *s.editor;
    CHECK_EQ(e.id(), kCompactId);
    CHECK_EQ(kind(e.move(99, at(0, Zone::Left, 0))), ErrorKind::NotFound);
    CHECK_EQ(s.after(e.move(1, at(0, Zone::Left, 0))), "[PYN?,,] P1");   // no change yet
    CHECK_EQ(s.store.list().size(), builtIns().size() + 1);

    std::string during;
    const auto token = s.store.changed().add([&](const std::string&) { if (s.store.choice(kMain) == s.editor->id()) during = text(s.editor->now()); });
    CHECK_EQ(s.after(e.remove(1)), "[YN?,,] Y1");
    CHECK_EQ(during, "[YN?,,]");                                   // when the panels are told, the editor has it
    CHECK_EQ(e.id(), "id-1");
    CHECK_EQ(s.store.find("id-1")->name, "Compact 2");
    CHECK_EQ(s.store.choice(kMain), "id-1");
    CHECK_EQ(s.store.choice(kPane), kCompactId);                   // the others keep theirs
    CHECK_EQ(text(*builtIn(kCompactId)), "[PYN?,,]");
    CHECK_EQ(s.after(e.remove(1)), "[N?,,] N1");
    CHECK_EQ(s.store.list().size(), builtIns().size() + 2);        // one copy
    CHECK(e.undo() && e.undo());
    CHECK_EQ(e.id(), "id-1");
    CHECK_EQ(s.shown(), "[PYN?,,] P1");

    s.edit(kCompactId, std::nullopt);                              // for no panel
    CHECK(static_cast<bool>(s.editor->remove(1)));
    CHECK_EQ(s.editor->id(), "id-2");
    CHECK_EQ(s.store.choice(kMain), "id-1");
    s.edit("none", PanelKey{"shell.bar"});
    CHECK_EQ(s.editor->id(), kPlayerBarId);
}

TEST(whatFailsChangesNothing) {
    Setup s;
    s.editor->select(2);
    CHECK(static_cast<bool>(s.editor->remove(3)));
    const std::string before = s.shown();
    int told = 0;
    const auto token = s.editor->changed().add([&] { told++; });
    s.settings->readOnly = {kPrefix};
    CHECK_EQ(kind(s.editor->remove(2)), ErrorKind::Failed);
    CHECK(!s.editor->undo());
    s.editor->revert();
    CHECK_EQ(s.shown(), before);
    CHECK_EQ(told, 0);
    s.settings->readOnly.clear();
    CHECK(s.editor->undo());                                       // it wasn't lost

    std::vector<Item> many(60, Item(Stop));
    CHECK_EQ(kind(s.editor->insert(group(many), at(0, Zone::Left, 0))), ErrorKind::TooLarge);
    CHECK_EQ(s.shown(), std::string(kStart) + " P2");

    for (const char* key : {"arrangement.", "panel."}) {           // the copy of a built-in
        Setup t;
        CHECK(static_cast<bool>(t.store.choose(kMain, kCompactId)));
        t.edit(kCompactId);
        t.settings->readOnly = {kPrefix + key};
        CHECK_EQ(kind(t.editor->remove(1)), ErrorKind::Failed);
        CHECK_EQ(t.editor->id(), kCompactId);
        CHECK_EQ(t.shown(), "[PYN?,,]");
        CHECK_EQ(t.store.list().size(), builtIns().size() + 1);
    }
}

TEST(renamedOrDeletedMeanwhile) {
    Setup s;
    CHECK(static_cast<bool>(s.store.rename("mine", "Ours")));
    CHECK(static_cast<bool>(s.editor->remove(2)));
    CHECK(s.editor->undo());
    CHECK_EQ(s.store.find("mine")->name, "Ours");
    CHECK(static_cast<bool>(s.store.remove("mine")));
    CHECK_EQ(kind(s.editor->remove(2)), ErrorKind::NotFound);
    CHECK(!s.store.find("mine"));
}

TEST(selection) {
    Setup s;
    int told = 0;
    const auto token = s.editor->changed().add([&] { told++; });
    s.editor->select(7);
    s.editor->select(7);
    CHECK_EQ(told, 1);
    s.editor->select(99);
    CHECK(!s.editor->selected());
    CHECK_EQ(told, 2);
    CHECK(!(ArrangementEditor(s.store, "mine", kMain).session() == s.editor->session()));
}

TEST(addedFromThePalette) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    CHECK(!e.canUndo() && !e.canRevert());
    CHECK_EQ(s.after(e.add(Item(Next))), "A[PSY,,N/(SM)N,,] N9");
    CHECK(e.canUndo() && e.canRevert());
    CHECK_EQ(s.after(e.add(Item(Mute))), "A[PSY,,N/(SM)NM,,] M10");
    e.select(2);
    CHECK_EQ(s.after(e.add(Item(Mute))), "A[PMSY,,N/(SM)NM,,] M3");
    e.select(8);
    CHECK_EQ(s.after(e.add(Item(Art))), "A[PMSY,,N/(SAM)NM,,] A9");
    e.select(1);
    CHECK_EQ(s.after(e.add(Item(Next))), "AN[PMSY,,N/(SAM)NM,,] N2");
    while (e.undo()) {}
    CHECK_EQ(s.shown(), kStart);
    CHECK(!e.canUndo() && !e.canRevert());
    CHECK(static_cast<bool>(e.addRow()));
    e.select(std::nullopt);
    CHECK_EQ(s.after(e.add(Item(Mute))), "A[PSY,,N/(SM),,/M,,] M9");
}

TEST(aNewOneInAGroup) {
    Setup s;
    ArrangementEditor& e = *s.editor;
    CHECK_EQ(s.after(e.group(Item(Next), 3)), "A[P(SN)Y,,N/(SM),,] (SN)3");
    CHECK(e.undo());
    CHECK_EQ(s.after(e.group(Item(Next), 6)), "A[PSY,,N/(SMN),,] (SMN)6");
    CHECK(e.undo());
    CHECK_EQ(s.after(e.group(Item(Next), 7)), "A[PSY,,N/(SNM),,] (SNM)6");
    CHECK(e.undo());
    CHECK(kind(e.group(Item(Next), 40)) == ErrorKind::NotFound);
    CHECK(kind(e.group(group({Item(Next)}), 3)) != ErrorKind::None);
    CHECK_EQ(s.shown(), kStart);
}

TEST(whateverIsDone) {
    std::mt19937 random(7);
    const auto below = [&](unsigned n) { return static_cast<unsigned>(random() % n); };
    const auto count = [](const Arrangement& a) { std::size_t n = 0; eachItem(a, [&](const Item& i) { n += i.type != Group; }); return n; };
    Setup s;
    ArrangementEditor& e = *s.editor;
    for (int run = 0; run < 3000; run++) {
        const std::size_t before = count(e.now());
        const ItemId item = 1 + below(12);
        const DropPlace place = at(below(4), static_cast<Zone>(below(5)), below(6), below(3) ? std::nullopt : std::optional<ItemId>(1 + below(12)));
        switch (below(6)) {
            case 0: if (before < 10 && e.insert(Item(Mute), place)) CHECK_EQ(count(e.now()), before + 1); break;
            case 1: if (before > 4) e.remove(item); break;
            case 2: e.group(item, 1 + below(12)); CHECK_EQ(count(e.now()), before); break;
            case 3: e.move(item, place); CHECK_EQ(count(e.now()), before); break;
            case 4: e.step(item, below(2) ? 1 : -1); CHECK_EQ(count(e.now()), before); break;
            default: if (below(2)) e.undo(); else e.redo();
        }
        s.shown();                                                 // the panel agrees
        eachItem(e.now(), [](const Item& i) {
            CHECK(i.type != Group || !i.children.empty());
            for (const Item& child : i.children) CHECK(child.type != Group);
        });
    }
}
