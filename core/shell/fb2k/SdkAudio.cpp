//
//  SdkAudio.cpp
//  foo_jl_shell
//

#include "shell/fb2k/SdkAudio.h"

#include "fb2k/SdkServices.h"
#include "shell/fb2k/ShellContext.h"

JL_COMPONENT_BEGIN(shell)

namespace {

ObserverList<>& presetWatchers() {
    static ObserverList<> list;
    return list;
}

/// The core's DSP settings changed, by a preset chosen here or elsewhere.
class jl_shell_dsp_config_callback : public dsp_config_callback {
public:
    void on_core_settings_change(const dsp_chain_config&) override {
        postUnlessQuitting([] { presetWatchers().notify(); });
    }
};

FB2K_SERVICE_FACTORY(jl_shell_dsp_config_callback);

class SdkAudio final : public AudioChoices {
public:
    std::vector<AudioDevice> devices() override {
        std::vector<AudioDevice> list;
        output_manager_v2::ptr manager;
        if (!output_manager_v2::tryGet(manager)) return list;
        const outputCoreConfig_t config = manager->getCoreConfig();
        manager->listDevices([&](const char* fullName, const GUID& output, const GUID& device) {
            list.push_back({.name = fullName ? std::optional<std::string>(fullName) : std::nullopt,
                            .output = fb2kx::fromGuid(output),
                            .device = fb2kx::fromGuid(device),
                            .current = output == config.m_output && device == config.m_device});
        });
        return list;
    }

    void setDevice(const Uuid& output, const Uuid& device) override {
        output_manager_v2::ptr manager;
        if (output_manager_v2::tryGet(manager)) manager->setCoreConfigDevice(fb2kx::toGuid(output), fb2kx::toGuid(device));
    }

    DspPresets presets() override {
        DspPresets list;
        dsp_config_manager_v2::ptr manager;
        if (!dsp_config_manager_v2::tryGet(manager)) return list;
        const std::size_t count = manager->get_preset_count();
        list.selected = manager->get_selected_preset();
        for (std::size_t i = 0; i < count; ++i) {
            pfc::string8 name;
            manager->get_preset_name(i, name);
            list.names.emplace_back(name.c_str());
        }
        return list;
    }

    bool selectPreset(std::size_t index) override {
        dsp_config_manager_v2::ptr manager;
        if (!dsp_config_manager_v2::tryGet(manager) || index >= manager->get_preset_count()) return false;
        manager->select_preset(index);
        return true;
    }

    std::shared_ptr<void> watchDevices(std::function<void()> changed) override {
        output_manager_v2::ptr manager;
        if (!output_manager_v2::tryGet(manager)) return nullptr;
        // Releasing the token removes the callback.
        const service_ptr token = manager->addCallback([changed = std::move(changed)] { postUnlessQuitting(changed); });
        return std::shared_ptr<void>(new service_ptr(token), [](void* held) {
            try {
                static_cast<service_ptr*>(held)->release();
            } catch (...) {
            }
            delete static_cast<service_ptr*>(held);
        });
    }

    ObserverList<>::Token watchPresets(std::function<void()> changed) override {
        return presetWatchers().add(std::move(changed));
    }
};

}  // namespace

AudioChoices& audioChoices() {
    static SdkAudio instance;
    return instance;
}

JL_COMPONENT_END
