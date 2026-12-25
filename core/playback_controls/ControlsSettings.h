#pragma once
#include "common/Settings.h"
#include "playback_controls/ControlsMenu.h"

JL_COMPONENT_BEGIN(playback_controls)

enum class VolumeOrientation : std::int64_t { Horizontal = 0, Vertical = 1 };

// What a panel keeps between runs. The layout can give a panel an instance_id; it then has settings of its own under
// foo_playback_controls.<instance_id>., the others share those under foo_playback_controls.
class ControlsSettings {
public:
    explicit ControlsSettings(std::shared_ptr<SettingsStore> store, std::optional<std::string> instance = {});

    std::string topRowFormat() const;                          // title formatting
    void setTopRowFormat(const std::string& format);
    std::string bottomRowFormat() const;
    void setBottomRowFormat(const std::string& format);
    std::string buttonOrder() const;                           // JSON, for ButtonOrder
    void setButtonOrder(const std::string& json);
    // The stored number cut to its lower 32 bits, whether a mode has it or not.
    DisplayMode displayMode() const;
    void setDisplayMode(DisplayMode mode);
    VolumeOrientation volumeOrientation() const;               // cut likewise
    void setVolumeOrientation(VolumeOrientation orientation);
    bool showsVolume() const;
    void setShowsVolume(bool shows);
    bool showsTrackInfo() const;
    void setShowsTrackInfo(bool shows);

private:
    std::shared_ptr<SettingsStore> store_;
    std::string prefix_;
};

JL_COMPONENT_END
