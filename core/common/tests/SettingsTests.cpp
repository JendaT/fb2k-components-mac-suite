#include "common/Numbers.h"
#include "common/tests/SettingsChecks.h"
#include <cmath>
using namespace jl;
using Kind = SettingRow::Kind;

TEST(memoryStore) { checkSettingsStore(*makeMemorySettings()); }

TEST(sliderRoundsToTheNearestStepOrDown) {
    const auto s = makeMemorySettings();
    SettingRow nearest{.kind = Kind::Slider, .unit = " ms", .key = "a.hold", .fallback = 1500, .low = 0, .high = 5000, .step = 100};
    CHECK_EQ(settingValue(nearest, *s), 1500);
    CHECK(changeSetting(nearest, *s, 1250.4));
    CHECK_EQ(s->getInt("a.hold", 0), 1300);
    CHECK_EQ(settingText(nearest, *s), "1300 ms");
    SettingRow down = nearest;
    down.wholeSteps = true;
    CHECK(changeSetting(down, *s, 1299.9));
    CHECK_EQ(s->getInt("a.hold", 0), 1200);
    CHECK(changeSetting(down, *s, 9000));
    CHECK_EQ(s->getInt("a.hold", 0), 5000);
    CHECK(!changeSetting(down, *s, std::nan("")));
    SettingRow plain{.kind = Kind::Slider, .key = "a.db", .low = -40, .high = 0};
    CHECK(changeSetting(plain, *s, -12.6));
    CHECK_EQ(s->getInt("a.db", 0), -13);
    plain.wholeSteps = true;
    CHECK(changeSetting(plain, *s, -12.6));
    CHECK_EQ(s->getInt("a.db", 0), -12);
}

TEST(rowsWithDecimalsStoreFractions) {
    const auto s = makeMemorySettings();
    const SettingRow row{.kind = Kind::Slider, .unit = " dB", .key = "a.gain", .fallback = 0.5, .low = -3, .high = 3, .step = 0.5, .decimals = 1};
    CHECK_EQ(settingText(row, *s), "0.5 dB");
    CHECK(changeSetting(row, *s, 2.4));
    CHECK_EQ(s->getFloat("a.gain", 0), 2.5);
    CHECK_EQ(settingValue(row, *s), 2.5);
    CHECK_EQ(settingText(row, *s), "2.5 dB");
}

TEST(storedValuesStayWithinWhatTheControlOffers) {
    const auto s = makeMemorySettings();
    s->setInt("a.v", 900);
    CHECK_EQ(settingValue({.kind = Kind::Slider, .key = "a.v", .low = 0, .high = 100}, *s), 100);
    CHECK_EQ(settingValue({.kind = Kind::Integer, .key = "a.v", .low = 1000, .high = 2000}, *s), 1000);
    CHECK_EQ(settingValue({.kind = Kind::Toggle, .key = "a.v"}, *s), 1);
    const SettingRow choice{.kind = Kind::Choice, .key = "a.v", .choices = {{-24, "a"}, {-60, "b"}}};
    CHECK_EQ(settingValue(choice, *s), -24);
    CHECK(!changeSetting(choice, *s, 5));
    CHECK_EQ(s->getInt("a.v", 0), 900);
    CHECK(changeSetting(choice, *s, -60));
    CHECK_EQ(settingValue(choice, *s), -60);
}

TEST(integersAreRefusedNotBent) {
    const auto s = makeMemorySettings();
    SettingRow row{.kind = Kind::Integer, .key = "a.hz", .fallback = 160, .low = 40, .high = 1000};
    for (const double bad : {39.0, 1001.0, 100.5}) CHECK(!changeSetting(row, *s, bad));
    CHECK_EQ(s->presence("a.hz"), SettingsStore::Presence::Absent);
    CHECK(changeSetting(row, *s, 1000));
    row.accepts = [](SettingsStore& store, double v) { return v < static_cast<double>(store.getInt("a.other", 500)); };
    CHECK(!changeSetting(row, *s, 500));
    CHECK(changeSetting(row, *s, 499));
}

TEST(coloursKeepAllBits) {
    const auto s = makeMemorySettings();
    const SettingRow row{.kind = Kind::Colour, .key = "a.colour", .fallback = 0xFF102030};
    CHECK_EQ(settingValue(row, *s), 4279246896.0);
    CHECK(changeSetting(row, *s, 0xFFFFFFFF));
    CHECK_EQ(s->getInt("a.colour", 0), 0xFFFFFFFFll);
    s->setInt("a.colour", -1);                                     // as a signed number, which older versions may have stored
    CHECK_EQ(settingValue(row, *s), 4294967295.0);
}

TEST(rowsWithRulesOfTheirOwn) {
    const auto s = makeMemorySettings();
    const SettingRow theme{.kind = Kind::Choice, .choices = {{0, "Custom"}, {1, "Nord"}},
        .read = [](SettingsStore& store) { return store.getInt("a.colour", 0) == 11 ? 1.0 : 0.0; },
        .write = [](SettingsStore& store, double v) { if (v == 1) store.setInt("a.colour", 11); }};
    CHECK_EQ(settingValue(theme, *s), 0);
    CHECK(changeSetting(theme, *s, 1));
    CHECK_EQ(settingValue(theme, *s), 1);

    const SettingRow hold{.kind = Kind::Slider, .key = "a.hold", .fallback = 1500, .low = 0, .high = 5000,
        .enabled = [](SettingsStore& store) { return !store.getBool("a.forever", false); },
        .note = [](SettingsStore&) { return std::string("Held until clicked"); },
        .format = [](double v) { return v == 0 ? std::string("Off") : num::fixed(v / 1000, 1) + " s"; }};
    CHECK_EQ(settingText(hold, *s), "1.5 s");
    s->setBool("a.forever", true);
    CHECK_EQ(settingText(hold, *s), "Held until clicked");
}

TEST(choicesThatCantBePicked) {
    const auto store = makeMemorySettings();
    SettingRow row{.kind = SettingRow::Kind::Choice, .key = "a.b", .choices = {{1, "One"}, {2, "Two"}, {3, "Three"}}};
    CHECK(offersChoice(row, *store, 2) && !offersChoice(row, *store, 4));
    row.offers = [](SettingsStore&, std::int64_t choice) { return choice != 2; };
    CHECK(!offersChoice(row, *store, 2) && offersChoice(row, *store, 3));
    CHECK(!changeSetting(row, *store, 2));
    CHECK(store->presence("a.b") == SettingsStore::Presence::Absent);
    CHECK(changeSetting(row, *store, 3));
    store->setInt("a.b", 2);                                       // stored before it became impossible
    CHECK_EQ(settingValue(row, *store), 2.0);
    CHECK(changeSetting(row, *store, 2));
}

TEST(valuesAsStored) {
    const auto store = makeMemorySettings();
    SettingRow row{.kind = SettingRow::Kind::Slider, .unit = " dB", .key = "a.b", .fallback = 5, .low = 0, .high = 10};
    store->setInt("a.b", 50);
    CHECK_EQ(settingText(row, *store), "10 dB");
    CHECK_EQ(storedSetting(row, *store), 50.0);
    CHECK_EQ(storedSettingText(row, *store), "50 dB");
    row.enabled = [](SettingsStore&) { return false; };
    row.note = [](SettingsStore&) { return std::string("off"); };
    CHECK_EQ(storedSettingText(row, *store), "off");
    row = {.kind = SettingRow::Kind::Choice, .key = "a.b", .choices = {{1, "One"}}};
    CHECK(settingValue(row, *store) == 1 && storedSetting(row, *store) == 50);
    row.kind = SettingRow::Kind::Toggle;
    CHECK_EQ(storedSetting(row, *store), 1.0);
}
