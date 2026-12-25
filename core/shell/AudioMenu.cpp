//
//  AudioMenu.cpp
//  foo_jl_shell
//

#include "shell/AudioMenu.h"

#include "common/Text.h"

JL_COMPONENT_BEGIN(shell)

namespace {

constexpr const char* kUnnamed = "?";

std::string deviceTitle(const AudioDevice& device) {
    return device.name && text::isValidUtf8(*device.name) ? *device.name : kUnnamed;
}

/// Unlike a device's, an empty name isn't shown as it is.
std::string presetTitle(const std::string& name) {
    return !name.empty() && text::isValidUtf8(name) ? name : kUnnamed;
}

/// The list `read` gives, empty if it throws.
template <class T, class F> T readOr(F read) {
    try {
        return read();
    } catch (...) {
        return T{};
    }
}

}  // namespace

AudioMenu::AudioMenu(AudioChoices& choices, QuitState& quit, Log& log, std::function<void()> rebuild)
    : choices_(choices), quit_(quit), log_(log), rebuild_(std::move(rebuild)) {
    if (quit_.quitting()) return;
    const auto changed = life_.guard([this] { this->changed(); });
    try {
        deviceWatch_ = choices_.watchDevices(changed);
    } catch (...) {
        log_.line("shell button: output device callback unavailable");
    }
    presetWatch_ = choices_.watchPresets(changed);
    quitToken_ = quit_.onQuit(QuitStage::Panels, life_.guard([this] { tearDown(); }));
}

void AudioMenu::tearDown() {
    if (tornDown_) return;
    tornDown_ = true;
    presetWatch_.reset();
    quitToken_.reset();
    deviceWatch_.reset();
}

void AudioMenu::changed() {
    if (!tornDown_ && open_) rebuild_();
}

AudioMenu::Menu AudioMenu::build() {
    std::vector<AudioDevice> devices;
    DspPresets presets;
    if (!quit_.quitting()) {
        devices = readOr<std::vector<AudioDevice>>([this] { return choices_.devices(); });
        presets = readOr<DspPresets>([this] { return choices_.presets(); });
    }

    Menu menu;
    // The devices' ids count from 0, the presets' go on from there.
    std::vector<std::string> titles;
    const auto add = [&](std::string title, bool checked) {
        menu.items.push_back({.id = static_cast<int>(titles.size()), .title = title, .checked = checked});
        titles.push_back(std::move(title));
    };
    const auto section = [&](std::string_view title, bool empty) {
        menu.items.push_back({.kind = MenuItem::Kind::Heading, .id = -1, .title = std::string(title)});
        if (empty) menu.items.push_back({.id = -1, .title = std::string(kNotAvailable), .enabled = false});
    };
    section(kDevices, devices.empty());
    for (const AudioDevice& device : devices) add(deviceTitle(device), device.current);
    menu.items.push_back({.kind = MenuItem::Kind::Separator, .id = -1});
    section(kPresets, presets.names.empty());
    for (std::size_t i = 0; i < presets.names.size(); ++i) add(presetTitle(presets.names[i]), i == presets.selected);

    menu.choose = life_.guard([this, devices, titles](int id) {
        if (quit_.quitting() || id < 0 || static_cast<std::size_t>(id) >= titles.size()) return;
        const auto row = static_cast<std::size_t>(id);
        if (row < devices.size()) {
            chooseDevice(devices[row], titles[row]);
        } else {
            choosePreset(row - devices.size(), titles[row]);
        }
    });
    return menu;
}

void AudioMenu::chooseDevice(const AudioDevice& device, const std::string& title) {
    try {
        choices_.setDevice(device.output, device.device);
        log_.line("shell button: output device " + title);
    } catch (...) {
        log_.line("shell button: could not set the output device");
    }
}

void AudioMenu::choosePreset(std::size_t index, const std::string& title) {
    try {
        if (choices_.selectPreset(index)) log_.line("shell button: DSP preset " + title);
    } catch (...) {
        log_.line("shell button: could not select the DSP preset");
    }
}

JL_COMPONENT_END
