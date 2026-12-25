//
//  ColumnsTests.cpp
//  foo_simplaylist_mac
//
//  The columns' model, what choosers and layouts do with them, and their JSON. fixtures/columns-json.tsv is the record that
//  the component's Tests/JsonFixtureTests.mm holds its own columns to.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "../Columns.h"
#include "../TagEditRules.h"
#include "FixtureFile.h"

#include <cmath>
#include <limits>
#include <set>

using namespace jl;
using namespace jl::simplaylist;
using namespace jl::simplaylist::columns;

namespace {

ColumnPtr column(const std::string &id, const std::string &name, const std::string &pattern) {
    const ColumnPtr made = std::make_shared<Column>(name, pattern, 100, Alignment::Left);
    made->setId(id);
    return made;
}

std::string number(double value) {
    char text[40];
    std::snprintf(text, sizeof(text), "%.17g", value);
    return text;
}

std::string describe(const Columns &columns) {
    std::string out;
    for (const ColumnPtr &each : columns) {
        out += "[" + (each->id().empty() ? "(nil)" : each->id()) + "|" + each->name + "|" + each->pattern() + "|" + number(each->width) + "|" +
               std::to_string((int)each->alignment) + "|" + (each->stretch ? "stretch" : "fixed") + "|" + std::to_string((int)each->kind()) + "]";
    }
    return out;
}

std::string shows(const char *id, const char *value, bool rows = false) {
    const ColumnPtr made = column(id, "n", "p");
    return (rows ? made->rowsDisplayValue(value) : made->displayValue(value)).value_or("as it is");
}

}  // namespace

int main() {
    g_context = "column documents";
    fixture::checkTable("columns-json.tsv", 1, [](const fixture::Fields &in) {
        const Parsed parsed = parse(in[0]);
        return fixture::Fields{parsed.columns ? describe(*parsed.columns) : "none", std::to_string(parsed.skipped),
                               write(parsed.columns.value_or(Columns()), in[0])};
    });

    g_context = "writing";
    {
        const ColumnPtr odd = column("", "Odd", "p");
        for (const double width : {std::numeric_limits<double>::quiet_NaN(), std::numeric_limits<double>::infinity(), 0.0, -3.0}) {
            odd->width = width;
            CHECK_DOUBLE_EQ(parse(write({odd})).columns->at(0)->width, 100, "a width that can't be stored is the default one");
        }
        const std::string later = "{\"schema\":7,\"later\":{\"b\":2,\"a\":[1.5]},\"columns\":[{\"name\":\"A\",\"pattern\":\"p\",\"id\":\"builtin.title\","
                                  "\"auto_resize\":true,\"mine\":\"kept\"}]}";
        const Columns read = *parse(later).columns;
        read[0]->setId("");
        read[0]->stretch = false;
        const std::string written = write(read, later);
        CHECK(written.find("\"mine\" : \"kept\"") != std::string::npos, "an entry's field from later stays");
        CHECK(written.find("\"schema\" : 7") != std::string::npos && written.find("\"later\" : {") != std::string::npos, "so do the root's");
        CHECK(written.find("\"id\"") == std::string::npos && written.find("auto_resize") == std::string::npos, "but no id or stretch it has lost");
        CHECK(write(*parse(written).columns, written) == written, "a second save changes nothing");
        CHECK(write(read, "{\"schema\":99999999999999999999}").find("\"schema\" : 9223372036854775807") != std::string::npos,
              "a schema past the largest integer is the largest");
        CHECK(!parse("{\"columns\":[{\"name\":\"A\xA9\",\"pattern\":\"p\"}]}").columns, "bytes that aren't UTF-8 are a damaged document");
    }

    g_context = "the built-in columns";
    {
        const Columns all = templates();
        std::set<std::string> ids;
        for (const ColumnPtr &each : all) {
            CHECK(each->hasOwnId() && each->id().rfind(kBuiltinPrefix, 0) == 0 && ids.insert(each->id()).second, each->name.c_str());
        }
        CHECK_EQ(all.size(), 21, "as many as there have been");
        CHECK(all[0] != templates()[0], "new ones each time");
        const Columns defaults = defaultListColumns();
        CHECK(describe(defaults) == "[builtin.playing|Playing||24|1|fixed|0][builtin.tracknumber|#|%tracknumber%|32|2|fixed|0]"
                                    "[builtin.title|Title|%title%|250|0|stretch|0][builtin.artist|Artist|%artist%|150|0|stretch|0]"
                                    "[builtin.duration|Duration|%length%|50|2|fixed|0]",
              "List's defaults");
        CHECK(describe(defaultRowsColumns()) == "[builtin.duration|Duration|[%length%]|50|2|fixed|0]", "Rows' defaults");
        CHECK(rowsSizesToText(defaultRowsColumns()) && !rowsSizesToText(defaults) && !rowsSizesToText({}), "Duration alone has its text's width");
        const Columns three = rowsAlwaysShownColumns();
        CHECK(three.size() == 3 && three[0]->name == "Playing" && three[1]->name == "Title" && three[2]->name == "Artist", "Rows' own");
        CHECK(rowsAlwaysShows(*three[1]) && !rowsAlwaysShows(*column("", "Title", "%title%")), "by id");
        CHECK(!showsQueuePosition(defaults) && showsQueuePosition(all), "the queue's position");
        CHECK(column("custom.1", "Mine", "__queue_position__")->kind() == Kind::QueuePosition, "in a custom column too");
    }

    g_context = "values";
    CHECK(shows("builtin.bitrate", "?") == "\xE2\x80\x93" && shows("builtin.duration", "?") == "\xE2\x80\x93" &&
              shows("builtin.key", "?") == "\xE2\x80\x93", "a missing one is a dash");
    CHECK(shows("builtin.title", "?") == "as it is" && shows("custom.1", "?") == "as it is" && shows("builtin.bitrate", "320") == "as it is",
          "only of some built-ins");
    CHECK(shows("builtin.title", "?", true).empty() && shows("builtin.bitrate", "?", true).empty(), "Rows leaves it out");
    CHECK(shows("custom.1", "?", true) == "as it is", "but not a custom column's");
    CHECK(shows("builtin.samplerate", "44100 Hz, 16-bit") == "44.1 kHz, 16-bit" && shows("builtin.samplerate", "48000 Hz") == "48 kHz" &&
              shows("builtin.samplerate", "22050 Hz") == "22.05 kHz", "sample rates");
    for (const char *odd : {"800 Hz", "44100", "44.1 Hz", "123456789 Hz", "4410x Hz", "\xC4\x8D" "4100 Hz", ""}) {
        CHECK(shows("builtin.samplerate", odd) == "as it is", odd);
    }
    CHECK(std::string(column("builtin.duration", "", "")->shortHeading()) == "Time" && !column("builtin.title", "", "")->shortHeading(), "short headings");

    g_context = "moving and showing";
    {
        const ColumnPtr a = column("", "A", "a"), b = column("", "B", "b"), c = column("", "C", "c"), d = column("", "D", "d");
        b->hidden = true;
        const Columns layout = {a, b, c};
        CHECK(shown(layout) == Columns({a, c}), "the same objects");
        CHECK(moving(layout, a, c) == Columns({b, a, c}), "past a hidden one");
        CHECK(moving(layout, a, nullptr) == Columns({b, c, a}), "to the end");
        CHECK(moving(layout, c, a) == Columns({c, a, b}), "to the front");
        CHECK(!moving(layout, a, a) && !moving(layout, d, a) && !moving(layout, d, nullptr), "nothing to move");
        CHECK(moving(layout, a, d) == Columns({b, c, a}), "before one that has gone is the end");
    }

    g_context = "the chooser";
    {
        const ColumnPtr mine = column("custom.1", "Mine", "m"), other = column("custom.2", "Mine", "o"), plays = column("sdk.X", "Plays", "p");
        mine->stored = parseJson("{\"later\":1}").value();
        const Columns items = chooserItems(Set::List, {plays}, {mine, other});
        CHECK(items.size() == 24 && items[21] == plays && items[23] == other, "built-in, components', custom");
        const Columns rows = chooserItems(Set::Rows, {plays}, {mine});
        CHECK_EQ(rows.size(), 20, "Rows' are without the three it draws");
        for (const ColumnPtr &each : rows) {
            CHECK(!rowsAlwaysShows(*each) && (each->id() != "builtin.duration" || each->pattern() == "[%length%]"), each->name.c_str());
        }

        const ColumnPtr legacy = column("legacy.Mine", "Mine", "x"), title = column("builtin.title", "Title", "%title%");
        CHECK(indexForChooserItem(other, {title, copied(other)}, items) == 1u, "by id");
        CHECK(indexForChooserItem(mine, {title, legacy}, items) == 1u, "one with no id of its own is the first item's of its name");
        CHECK(!indexForChooserItem(other, {title, legacy}, items), "not the second's");
        const ColumnPtr away = copied(mine);
        away->hidden = true;
        CHECK(!indexForChooserItem(mine, {away}, items), "a hidden one is nobody's");

        const Columns with = toggling({title}, mine, items, Set::List).value();
        CHECK(with.size() == 2 && with[1] != mine && with[1]->id() == "custom.1" && with[1]->stored.isNull(), "a copy with nothing of the catalogue entry's");
        CHECK(toggling(with, mine, items, Set::List) == Columns({title}), "and off again");
        CHECK(!toggling({title, away}, title, items, Set::List), "List keeps its last shown one");
        CHECK(!canToggle(items[5], {title, away}, items) && canToggle(mine, {title}, items), "so the menu says");
        CHECK(toggling({title}, title, items, Set::Rows) == Columns(), "Rows does without");

        CHECK(indexOf(*mine, {title, copied(mine)}) == 1u && !indexOf(*mine, {title}), "read since, by id");
        const ColumnPtr bare = column("", "Mine", "m");
        CHECK(indexOf(*bare, {mine, copied(bare)}) == 1u, "with none, first among those with none");
        CHECK(indexOf(*bare, {title, mine}) == 1u, "then one that was given an id");
        CHECK(!indexOf(*bare, {other}), "by name and pattern");
    }

    g_context = "old patterns";
    {
        const ColumnPtr playing = column("", "Playing", "$if(%isplaying%,>,)"), key = column("", "Key", "%INITIALKEY%");
        const Columns fixed = withoutLegacyPlayingPattern({playing, key}).value();
        CHECK(fixed[0] != playing && fixed[0]->pattern().empty() && !playing->pattern().empty() && fixed[1] == key, "in a copy");
        CHECK(!withoutLegacyPlayingPattern(fixed), "once");
        CHECK(withTodaysKeyPattern({key}).value()[0]->pattern() == TagEdit::kKeyPattern, "Key's");
        CHECK(!withTodaysKeyPattern({column("custom.1", "Key", "%INITIALKEY%"), column("builtin.key", "Key", "%key%")}), "not the user's own");
        CHECK(withTodaysKeyPattern({column("builtin.key", "Renamed", "%INITIALKEY%")}).has_value(), "by id");
    }
    TEST_MAIN_END();
}
