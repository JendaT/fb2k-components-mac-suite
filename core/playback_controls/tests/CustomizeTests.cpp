#include "common/tests/Check.h"
#include "playback_controls/BuiltIns.h"
#include "playback_controls/Customize.h"
#include <set>

using namespace jl;
using namespace jl::playback_controls;

namespace {
using enum ItemType;
const Uuid kOutput{{1}};
const Uuid kOrders = *Uuid::parse("350740EC-578D-419C-A14E-479D43239BB7");

struct Setup {
    ArrangementStore store{makeMemorySettings(), [n = 0]() mutable { return "id-" + std::to_string(++n); }};
    std::unique_ptr<ArrangementEditor> editor;

    explicit Setup(std::vector<Item> items, std::vector<Item> lead = {}) {
        Arrangement a;
        a.id = "mine";
        a.name = "Mine";
        a.lead = std::move(lead);
        a.rows.push_back({.zones = {{std::move(items)}}});
        CHECK(static_cast<bool>(store.save(a)));
        editor = std::make_unique<ArrangementEditor>(store, "mine", std::nullopt);
        editor->select(1);
    }
    const Item& item() const {
        const auto& a = editor->now();
        return a.lead.empty() ? a.rows[0].zones[0].at(0) : a.lead[0];
    }
    // "Label=value", with the choice's name
    std::string shown() const {
        std::string s;
        for (const Field& f : inspector(*editor)) {
            s += f.label + "=";
            switch (f.kind) {
                case Field::Kind::Choice: s += f.choices.at(static_cast<std::size_t>(f.value.number)); break;
                case Field::Kind::Number:
                case Field::Kind::Toggle: s += std::to_string(static_cast<int>(f.value.number)); break;
                default: s += f.value.text;
            }
            s += ";";
        }
        return s;
    }
    void set(const std::string& label, const FieldValue& value) {
        for (const Field& f : inspector(*editor)) {
            if (f.label != label) continue;
            CHECK(static_cast<bool>(f.set(*editor, value)));
            return;
        }
        CHECK(false);
    }
};
Item selector() {
    Item i(Selector);
    i.source = kOutput;
    i.name = "Output";
    return i;
}
}

TEST(thePalette) {
    const auto sections = palette({{kOrders, "Playback Order"}, {kOutput, "Output"}});
    std::string all;
    for (const PaletteSection& section : sections) {
        all += section.title + ":";
        for (const PaletteEntry& e : section.entries) all += e.title + ";";
    }
    CHECK_EQ(all, "Playback:Previous;Stop;Play/Pause;Next;Random Track;Back 10 Seconds;Forward 10 Seconds;Stop After Current;"
                  "Position:Seek Slider;Time;Volume:Volume;Mute;Track:Text;Cover;Modes:Playback Order;Output;"
                  "Layout:Space;Flexible Space;Divider;New Row;Menus:Menu Command...;");
    for (const PaletteSection& section : sections) {
        for (const PaletteEntry& e : section.entries) CHECK_EQ(e.item.has_value(), e.does == PaletteEntry::Does::AddItem);
    }
    CHECK(sections.at(5).entries.back().does == PaletteEntry::Does::AddRow);
    CHECK(!sections.at(3).entries.at(0).item->top.empty());        // else it would show nothing
    CHECK(sections.at(4).entries.at(1).item->source == kOutput);
}

TEST(draggedAsText) {
    for (const PaletteSection& section : palette({{kOutput, "Output"}})) {
        for (const PaletteEntry& e : section.entries) {
            if (!e.item) continue;
            const auto back = itemOf(textOf(*e.item));
            CHECK(back && textOf(*back) == textOf(*e.item) && back->type == e.item->type);
        }
    }
    CHECK(!itemOf("") && !itemOf("{}") && !itemOf(writeArrangement(*builtIn(kPlayerBarId)).substr(1)));
}

TEST(theFieldsOfEachType) {
    const std::string size = "Size=Medium;", keep = "When space is tight=Normal;";
    CHECK_EQ(Setup({Item(Stop)}).shown(), size + keep);
    CHECK_EQ(Setup({Item(PlayPause)}).shown(), size + "When space is tight=Always show;Filled circle=0;");
    CHECK_EQ(Setup({Item(JumpBack)}).shown(), size + keep + "Seconds=10;");
    CHECK_EQ(Setup({Item(Volume)}).shown(), keep + "Width=100;");
    CHECK_EQ(Setup({Item(Seek)}).shown(), keep);
    CHECK_EQ(Setup({Item(Time)}).shown(), keep + "Show=Elapsed and total;");
    CHECK_EQ(Setup({Item(Text)}).shown(), keep + "First row=;Second row=;");
    CHECK_EQ(Setup({Item(Space)}).shown(), "Width=12;");
    CHECK_EQ(Setup({selector()}).shown(), size + "When space is tight=Hide first;Symbol=;Label=Output;Icon and text=Text;");
    CHECK_EQ(Setup({Item(Art)}).shown(), size + "When space is tight=Hide first;");
    CHECK_EQ(Setup({}, {Item(Art)}).shown(), "When space is tight=Hide first;");   // as high as the rows
    Item command(Command), group(Group), wide(Space);
    CHECK_EQ(Setup({command}).shown(), size + "When space is tight=Hide first;Symbol=;Label=;Icon and text=Icon;");
    command.context = true;
    CHECK(Setup({command}).shown().ends_with("Use on=Playing track;"));
    group.children = {Item(Art)};
    CHECK_EQ(Setup({group}).shown(), keep + "Background=0;");
    Setup inBlock({}, {group});
    inBlock.editor->select(2);
    CHECK_EQ(inBlock.shown(), "When space is tight=Hide first;");
    wide.flexible = true;
    CHECK_EQ(Setup({wide}).shown(), "");
}

TEST(changes) {
    Setup s({Item(JumpBack)});
    s.set("Size", {.number = 2});
    s.set("When space is tight", {.number = 3});
    s.set("Seconds", {.number = 9000});
    CHECK_EQ(s.shown(), "Size=Large;When space is tight=Always show;Seconds=600;");
    CHECK(s.item().size == ItemSize::Large && s.item().keep == Keep::Always && s.item().seconds == 600);
    CHECK_EQ(inspectorTitle(*s.editor), "Back 600 Seconds");
    CHECK(s.editor->undo());
    CHECK_EQ(s.item().seconds, 10);

    Setup time({Item(Time)});
    time.set("Show", {.number = 1});
    time.set("Show", {.number = 4});
    CHECK_EQ(time.shown(), "When space is tight=Normal;Show=Custom;Format=[%playback_time_remaining%];");
    time.set("Format", {.text = "%length%"});
    CHECK_EQ(time.item().format, "%length%");

    Setup text({Item(Text)});
    text.set("First row", {.text = "%title%"});
    text.set("Second row", {.text = "%album%"});
    CHECK(text.item().top == "%title%" && text.item().bottom == "%album%");
    text.set("Second row", {});
    CHECK(!text.item().bottom);                                    // a single row again

    Setup list({selector()});
    list.set("Label", {.text = " Device "});
    list.set("Symbol", {.text = "hifispeaker"});
    list.set("Icon and text", {.number = 2});
    CHECK(list.item().name == "Device" && list.item().symbol == "hifispeaker" && list.item().face == Face::Both);

    Setup volume({Item(Volume)});
    volume.set("Width", {.number = 10});
    CHECK_EQ(volume.item().width, 60.0);
}

TEST(theSymbolField) {
    const auto usual = [](Item item) {
        item.symbol = "star";
        const Setup s({std::move(item)});
        for (const Field& f : inspector(*s.editor)) if (f.kind == Field::Kind::Symbol) return f.value.text + "," + f.usual;
        return std::string();
    };
    CHECK_EQ(usual(Item(Command)), "star,command");
    CHECK_EQ(usual(selector()), "star,slider.horizontal.3");
    const auto all = symbols();
    CHECK_EQ(all.size(), 64u);
    CHECK_EQ(std::set<std::string>(all.begin(), all.end()).size(), all.size());
}

TEST(detailsOfCommands) {
    CHECK_EQ(detailOf({{}, "View/Console", "Console", ""}), "Main menu");
    CHECK_EQ(detailOf({{.context = true}, "Copy to...", "Copy to...", "Copies files."}), "Context menu: Copies files.");
}

TEST(nothingSelected) {
    Setup s({Item(Stop)});
    s.editor->select(std::nullopt);
    CHECK_EQ(s.shown(), "Spacing=Normal;Margins=0;");
    s.set("Spacing", {.number = 2});
    s.set("Margins", {.number = 1});
    CHECK(s.editor->now().spacing == 10 && s.editor->now().margins);
    CHECK(static_cast<bool>(s.editor->change([](Arrangement& a) { a.spacing = 7; })));
    CHECK_EQ(s.shown(), "Spacing=Other;Margins=1;");
    s.set("Spacing", {.number = 3});
    CHECK_EQ(s.editor->now().spacing, 7.0);
    CHECK_EQ(inspectorTitle(*s.editor), "All Controls");
}

TEST(rowsWithoutItems) {
    Setup s({Item(Stop)});
    CHECK(!emptyRow(s.editor->now()));
    CHECK(static_cast<bool>(s.editor->addRow()));
    CHECK(emptyRow(s.editor->now()) == 1u);
    CHECK(static_cast<bool>(s.editor->remove(1)));
    CHECK(static_cast<bool>(s.editor->removeRow(1)));
    CHECK(!emptyRow(s.editor->now()));                             // the last row stays

    // Spaces alone don't show, in a group neither.
    Item group(Group);
    group.children = {Item(Space)};
    CHECK(static_cast<bool>(s.editor->addRow()));
    const auto fill = [&](Item item) { CHECK(static_cast<bool>(s.editor->insert(std::move(item), {.row = 1, .zone = Zone::Right}))); };
    fill(Item(Space));
    fill(group);
    CHECK(emptyRow(s.editor->now()) == 1u);
    fill(Item(Divider));
    CHECK(emptyRow(s.editor->now()) == 0u);
}

TEST(whomItConcerns) {
    CHECK_EQ(sharedNote(*builtIn(kClassicId)), "The first change makes a copy.");
    CHECK_EQ(sharedNote(Setup({}).editor->now()), "Changes every panel that uses \"Mine\".");
}

TEST(whatDoesNotShow) {
    const auto read = readArrangement(R"({"format":"jl.playback-controls.arrangement","version":1,"id":"a","name":"A","rows":[{"left":[
        {"type":"play-pause"},{"type":"stop"},{"type":"rating"},{"type":"art"},{"type":"space"}]}]})");
    const Arrangement& a = read.value();
    const NotShown narrow = notShown(a, solve(a, [](const Item& i) { return measureOf(i); }, {60, 40}, 1));
    CHECK_EQ(narrow.noRoom.size(), 2u);
    CHECK(narrow.noRoom.at(0).title == "Stop" && narrow.noRoom.at(0).id == 2 && narrow.noRoom.at(1).title == "Cover");
    CHECK_EQ(narrow.unknown.at(0).title, "rating");
    const NotShown wide = notShown(a, solve(a, [](const Item& i) { return measureOf(i); }, {600, 40}, 1));
    CHECK(wide.noRoom.empty() && wide.unknown.size() == 1);
    CHECK(narrow.spaces.empty() && wide.spaces.empty());           // the one at the end shows
}

TEST(spacesThatDoNotShow) {
    Item group(Group), flexible(Space);
    group.children = {Item(Space)};
    flexible.flexible = true;
    Setup s({Item(Stop), group, Item(Space)});
    CHECK(static_cast<bool>(s.editor->addRow()));
    CHECK(static_cast<bool>(s.editor->insert(flexible, {.row = 1})));
    const auto list = [&] {
        const Arrangement& a = s.editor->now();
        const NotShown all = notShown(a, solve(a, [](const Item& i) { return measureOf(i); }, {300, 60}, 1));
        CHECK(all.noRoom.empty() && all.unknown.empty());
        std::string text;
        for (const Unplaced& u : all.spaces) text += std::to_string(u.id) + " " + u.title + ";";
        return text;
    };
    CHECK_EQ(list(), "3 Space;5 Flexible Space;");
    CHECK(static_cast<bool>(s.editor->remove(1)));                 // with nothing beside it the other one goes too
    CHECK_EQ(list(), "2 Space;3 Space;4 Flexible Space;");
}
