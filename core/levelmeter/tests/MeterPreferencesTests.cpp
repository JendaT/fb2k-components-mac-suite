//
//  MeterPreferencesTests.cpp
//  core/levelmeter
//
//  The rows against what was recorded from the page.
//

#include "levelmeter/LevelMeterConfig.h"
#include "levelmeter/MeterPreferences.h"
#include "levelmeter/tests/Fixture.h"
#include "levelmeter/tests/PreferencesTable.h"
#include "levelmeter/tests/RecordingStore.h"
#include <set>

using namespace jl;
using namespace jl::levelmeter;
using namespace jl::levelmeter::preferences_table;

namespace {

using Kind = SettingRow::Kind;

class RowsPage final : public Page {
public:
    void load(const Values &stored) override { _store.values = stored; }
    Values stored() override { return _store.values; }
    void change(std::size_t control, double value) override { CHECK(changeSetting(*visible().at(control), _store, value)); }

    std::vector<std::string> shown() override {
        std::vector<std::string> out;
        const std::vector<bool> shows = shownRows(_rows, _store);
        int column = -1;
        for (std::size_t i = 0; i < _rows.size(); ++i) {
            if (!shows[i]) continue;
            const SettingRow &r = _rows[i];
            const bool enabled = !r.enabled || r.enabled(_store);
            const double value = settingValue(r, _store);
            switch (r.kind) {
                case Kind::Heading: {
                    if (r.column != column) out.push_back("column " + std::to_string(column = r.column));
                    std::string title = r.label;
                    for (char &c : title) if (c >= 'a' && c <= 'z') c = (char)(c - 'a' + 'A');
                    out.push_back(title);
                    break;
                }
                case Kind::Choice: {
                    std::string selected;
                    for (const auto &[number, title] : r.choices) if ((double)number == value) selected = title;
                    const std::string text = choiceText(r.choices, selected, enabled);
                    if (_rows[i - 1].kind == Kind::Colour) out.push_back(r.label + " " + text);   // lined up with the wells
                    else { out.push_back(r.label); out.push_back(text); }
                    break;
                }
                case Kind::Slider:
                    out.push_back(r.label + " " + valueText(r, _store));
                    out.push_back(sliderText(r.low, r.high, value, enabled));
                    break;
                case Kind::Toggle: out.push_back(toggleText(r.label, value != 0, enabled)); break;
                case Kind::Colour: {
                    const std::string text = colourText((std::uint32_t)value, enabled) + " " + r.unit;
                    if (r.sameLine) out.back() += " " + text;
                    else out.push_back(r.label + " " + text);
                    break;
                }
                default: CHECK(false);
            }
            if (!r.help.empty()) out.push_back(r.help);
        }
        return out;
    }

    std::vector<Control> controls() override {
        std::vector<Control> out;
        for (const SettingRow *r : visible()) {
            Control c;
            c.kind = r->kind == Kind::Choice ? Control::Kind::Choice : r->kind == Kind::Slider ? Control::Kind::Slider
                   : r->kind == Kind::Colour ? Control::Kind::Colour : Control::Kind::Toggle;
            for (const auto &[number, title] : r->choices) c.choices.push_back(number);
            c.low = r->low;
            c.high = r->high;
            out.push_back(c);
        }
        return out;
    }

private:
    std::vector<const SettingRow *> visible() {
        std::vector<const SettingRow *> out;
        const std::vector<bool> shows = shownRows(_rows, _store);
        for (std::size_t i = 0; i < _rows.size(); ++i) if (shows[i] && _rows[i].kind != Kind::Heading) out.push_back(&_rows[i]);
        return out;
    }
    RecordingStore _store;
    const std::vector<SettingRow> _rows = preferenceRows();
};

} // namespace

TEST(the_rows_are_as_recorded_from_the_page) {
    RowsPage page;
    checkFixture(table(page), JL_FIXTURES "/preferences.txt");
}

TEST(each_row_has_its_own_key_and_default) {
    RecordingStore store;
    std::set<std::string> keys;
    for (const SettingRow &r : preferenceRows()) {
        if (r.kind == Kind::Heading) continue;
        CHECK(r.key.starts_with(kConfigPrefix));
        CHECK(keys.insert(r.key).second);
        CHECK_EQ(settingValue(r, store), r.fallback);
        // The default can be chosen, and choosing it changes nothing.
        CHECK(changeSetting(r, store, r.fallback));
        CHECK_EQ(settingValue(r, store), r.fallback);
        store.values.clear();
    }
    CHECK_EQ(keys.size(), 44u);                      // all but the older show_stereo
}

// Known and kept: the page takes any style but 0 as analog and cuts numbers
// to 32 bits, while the meter clamps them.
TEST(a_style_out_of_range_shows_another_page_than_the_meter_draws) {
    RecordingStore store;
    const std::vector<SettingRow> rows = preferenceRows();
    const auto analogPage = [&] {
        const std::vector<bool> shows = shownRows(rows, store);
        for (std::size_t i = 0; i < rows.size(); ++i) if (rows[i].label == "Analog") return (bool)shows[i];
        return false;
    };
    store.values["foo_jl_levelmeter.style"] = -1;
    CHECK(analogPage());
    CHECK_EQ(loadDisplaySettings(store, true).style, MeterStyle::Digital);
    store.values["foo_jl_levelmeter.style"] = 4294967296;
    CHECK(!analogPage());
    CHECK_EQ(loadDisplaySettings(store, true).style, MeterStyle::Analog);
}

TEST(a_section_goes_with_its_last_row) {
    RecordingStore store;
    std::vector<SettingRow> rows(4);
    rows[0].kind = rows[2].kind = Kind::Heading;
    rows[1].kind = rows[3].kind = Kind::Toggle;
    const auto no = [](SettingsStore &) { return false; };
    CHECK((shownRows(rows, store) == std::vector<bool>{ true, true, true, true }));
    rows[1].visible = no;
    CHECK((shownRows(rows, store) == std::vector<bool>{ false, false, true, true }));
    rows[2].visible = no;
    CHECK((shownRows(rows, store) == std::vector<bool>{ false, false, false, false }));
}
