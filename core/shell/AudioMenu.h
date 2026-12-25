//
//  AudioMenu.h
//  foo_jl_shell
//
//  What the shell's corner button offers under Compact (P13c, D402):
//  foobar2000's output devices and DSP presets, one row each, the one in
//  use checked. The lists are read whenever the menu is built. While it is
//  open, a change made elsewhere asks for a new one. Main thread.
//

#pragma once

#include "common/Codec.h"
#include "common/Executor.h"
#include "common/Input.h"
#include "common/Log.h"
#include "shell/QuitState.h"

#include <optional>

JL_COMPONENT_BEGIN(shell)

struct AudioDevice {
    std::optional<std::string> name;
    Uuid output, device;
    bool current = false;
};

struct DspPresets {
    std::vector<std::string> names;
    std::size_t selected = SIZE_MAX;  // SIZE_MAX for none
};

/// foobar2000's side. Any call may throw. Without the manager that would
/// answer, a list is empty and a choice does nothing.
class AudioChoices {
public:
    virtual ~AudioChoices() = default;
    virtual std::vector<AudioDevice> devices() = 0;
    virtual void setDevice(const Uuid& output, const Uuid& device) = 0;
    virtual DspPresets presets() = 0;
    /// False when there is no such preset (any more).
    virtual bool selectPreset(std::size_t index) = 0;
    /// Called on the main thread after a change, never once foobar2000 is
    /// quitting. The callback goes with what is returned.
    virtual std::shared_ptr<void> watchDevices(std::function<void()> changed) = 0;
    virtual ObserverList<>::Token watchPresets(std::function<void()> changed) = 0;
};

class AudioMenu {
public:
    static constexpr std::string_view kTip = "Output device and DSP preset";
    static constexpr std::string_view kDevices = "Output Device";
    static constexpr std::string_view kPresets = "DSP Preset";
    static constexpr std::string_view kNotAvailable = "Not available";

    struct Menu {
        std::vector<MenuItem> items;
        /// Takes an item's id. It means the lists of this menu, also after a
        /// newer one was built.
        std::function<void(int id)> choose;
    };

    /// `rebuild`: something changed while the menu is open.
    AudioMenu(AudioChoices& choices, QuitState& quit, Log& log, std::function<void()> rebuild);

    Menu build();
    void setOpen(bool open) { open_ = open; }
    bool open() const { return open_; }
    /// Stops watching. foobar2000 quitting does it too.
    void tearDown();

private:
    void changed();
    void chooseDevice(const AudioDevice& device, const std::string& title);
    void choosePreset(std::size_t index, const std::string& title);

    AudioChoices& choices_;
    QuitState& quit_;
    Log& log_;
    const std::function<void()> rebuild_;
    bool open_ = false, tornDown_ = false;
    std::shared_ptr<void> deviceWatch_;
    ObserverList<>::Token presetWatch_, quitToken_;
    LifeToken life_;
};

JL_COMPONENT_END
