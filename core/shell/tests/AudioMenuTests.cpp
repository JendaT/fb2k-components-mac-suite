//
//  AudioMenuTests.cpp
//  foo_jl_shell
//

#include "common/tests/Check.h"
#include "shell/AudioMenu.h"

using namespace jl;
using namespace jl::shell;

namespace {

Uuid uuid(std::uint8_t n) {
    Uuid u;
    u.bytes.fill(n);
    return u;
}

/// Rows as text: "[Heading]", "-", "*Checked", "(disabled)".
std::string text(const std::vector<MenuItem>& items) {
    std::string out;
    for (const MenuItem& i : items) {
        if (!out.empty()) out += "|";
        if (i.kind == MenuItem::Kind::Separator) out += "-";
        else if (i.kind == MenuItem::Kind::Heading) out += "[" + i.title + "]";
        else if (!i.enabled) out += "(" + i.title + ")";
        else out += (i.checked ? "*" : "") + i.title;
    }
    return out;
}

struct Fixture : AudioChoices, Log {
    std::vector<AudioDevice> deviceList{{"Speakers", uuid(1), uuid(2), false}, {"Headphones", uuid(1), uuid(3), true}};
    DspPresets presetList{{"Flat", "Night"}, 0};
    bool devicesThrow = false, presetsThrow = false, choiceThrows = false, watchThrows = false, presetGone = false;
    std::string calls;
    int rebuilt = 0;
    std::function<void()> deviceChanged;
    std::weak_ptr<void> watch;
    ObserverList<> presetWatchers;
    QuitState quit;
    std::unique_ptr<AudioMenu> menu;

    void make() { menu = std::make_unique<AudioMenu>(*this, quit, *this, [this] { ++rebuilt; }); }
    std::string take() { return std::exchange(calls, {}); }

    std::vector<AudioDevice> devices() override { if (devicesThrow) throw 5; return deviceList; }
    void setDevice(const Uuid& o, const Uuid& d) override {
        if (choiceThrows) throw 5;
        calls += "device " + std::to_string(o.bytes[0]) + "/" + std::to_string(d.bytes[0]) + ";";
    }
    DspPresets presets() override { if (presetsThrow) throw 5; return presetList; }
    bool selectPreset(std::size_t i) override {
        if (choiceThrows) throw 5;
        calls += "preset " + std::to_string(i) + ";";
        return !presetGone;
    }
    std::shared_ptr<void> watchDevices(std::function<void()> f) override {
        if (watchThrows) throw 5;
        deviceChanged = std::move(f);
        auto w = std::make_shared<int>(0);
        watch = w;
        return w;
    }
    ObserverList<>::Token watchPresets(std::function<void()> f) override { return presetWatchers.add(std::move(f)); }
    void line(std::string_view t) override { calls += "[" + std::string(t) + "]"; }
};

}  // namespace

TEST(theTexts) {
    CHECK_EQ(AudioMenu::kTip, std::string_view("Output device and DSP preset"));
    Fixture f;
    f.make();
    CHECK_EQ(text(f.menu->build().items), "[Output Device]|Speakers|*Headphones|-|[DSP Preset]|*Flat|Night");
}

TEST(emptyAndFailedListsSayNotAvailable) {
    const std::string none = "[Output Device]|(Not available)|-|[DSP Preset]|(Not available)";
    Fixture f;
    f.make();
    f.devicesThrow = f.presetsThrow = true;
    CHECK_EQ(text(f.menu->build().items), none);
    f.presetsThrow = false;
    CHECK_EQ(text(f.menu->build().items), "[Output Device]|(Not available)|-|[DSP Preset]|*Flat|Night");
    f.devicesThrow = false;
    f.deviceList.clear();
    f.presetList = {};
    CHECK_EQ(text(f.menu->build().items), none);
    f.deviceList = {{"A", uuid(1), uuid(1), true}};
    f.quit.begin();
    CHECK_EQ(text(f.menu->build().items), none);
}

TEST(namesThatCantBeShown) {
    Fixture f;
    f.make();
    f.deviceList = {{std::nullopt, uuid(1), uuid(1), false}, {"", uuid(1), uuid(2), false}, {"\xff", uuid(1), uuid(3), false}};
    f.presetList = {{"", "a\xc3", "\xc3\xa9"}, SIZE_MAX};
    // A device's empty name is shown empty, a preset's as "?".
    CHECK_EQ(text(f.menu->build().items), "[Output Device]|?||?|-|[DSP Preset]|?|?|\xc3\xa9");
}

TEST(choosing) {
    Fixture f;
    f.make();
    const AudioMenu::Menu menu = f.menu->build();
    menu.choose(menu.items[1].id);
    CHECK_EQ(f.take(), "device 1/2;[shell button: output device Speakers]");
    menu.choose(menu.items[2].id);  // the one in use, too
    CHECK_EQ(f.take(), "device 1/3;[shell button: output device Headphones]");
    menu.choose(menu.items[6].id);
    CHECK_EQ(f.take(), "preset 1;[shell button: DSP preset Night]");
    f.presetGone = true;
    menu.choose(menu.items[5].id);
    CHECK_EQ(f.take(), "preset 0;");
    f.choiceThrows = true;
    menu.choose(menu.items[1].id);
    menu.choose(menu.items[5].id);
    CHECK_EQ(f.take(), "[shell button: could not set the output device][shell button: could not select the DSP preset]");
    f.choiceThrows = false;
    menu.choose(-1);
    menu.choose(4);
    CHECK_EQ(f.take(), "");
    f.quit.begin();
    menu.choose(menu.items[1].id);
    CHECK_EQ(f.take(), "");
}

TEST(aMenuKeepsItsOwnLists) {
    Fixture f;
    f.make();
    const AudioMenu::Menu before = f.menu->build();
    f.deviceList = {{"New", uuid(9), uuid(9), true}};
    const AudioMenu::Menu after = f.menu->build();
    before.choose(before.items[1].id);
    CHECK_EQ(f.take(), "device 1/2;[shell button: output device Speakers]");
    after.choose(after.items[1].id);
    CHECK_EQ(f.take(), "device 9/9;[shell button: output device New]");
    f.menu.reset();
    before.choose(before.items[1].id);
    CHECK_EQ(f.take(), "");
}

TEST(changesRebuildAnOpenMenuOnly) {
    Fixture f;
    f.make();
    f.deviceChanged();
    f.presetWatchers.notify();
    CHECK_EQ(f.rebuilt, 0);
    f.menu->setOpen(true);
    CHECK(f.menu->open());
    f.deviceChanged();
    f.presetWatchers.notify();
    CHECK_EQ(f.rebuilt, 2);
    f.menu->tearDown();
    CHECK(f.watch.expired());
    f.deviceChanged();  // was on its way already
    f.presetWatchers.notify();
    f.menu->tearDown();
    CHECK_EQ(f.rebuilt, 2);
    f.menu.reset();
    f.deviceChanged();
    CHECK_EQ(f.rebuilt, 2);
}

TEST(quittingStopsTheWatches) {
    Fixture f;
    f.make();
    f.menu->setOpen(true);
    CHECK(!f.watch.expired());
    f.quit.begin();
    CHECK(f.watch.expired());
    f.presetWatchers.notify();
    CHECK_EQ(f.rebuilt, 0);

    Fixture late;
    late.quit.begin();
    late.make();
    CHECK(!late.deviceChanged);
    CHECK_EQ(late.take(), "");
}

TEST(withoutTheDeviceCallbackPresetsStillCount) {
    Fixture f;
    f.watchThrows = true;
    f.make();
    CHECK_EQ(f.take(), "[shell button: output device callback unavailable]");
    f.menu->setOpen(true);
    f.presetWatchers.notify();
    CHECK_EQ(f.rebuilt, 1);
}
