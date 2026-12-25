#include "playback_controls/ControlsSettings.h"

JL_COMPONENT_BEGIN(playback_controls)

ControlsSettings::ControlsSettings(std::shared_ptr<SettingsStore> store, std::optional<std::string> instance)
    : store_(std::move(store)), prefix_("foo_playback_controls.") {
    if (instance) prefix_ += *instance + ".";
}

std::string ControlsSettings::topRowFormat() const { return store_->getString(prefix_ + "top_row_format", "%artist% - %title%"); }
void ControlsSettings::setTopRowFormat(const std::string& format) { store_->setString(prefix_ + "top_row_format", format); }
std::string ControlsSettings::bottomRowFormat() const { return store_->getString(prefix_ + "bottom_row_format", "%playback_time% / %length%"); }
void ControlsSettings::setBottomRowFormat(const std::string& format) { store_->setString(prefix_ + "bottom_row_format", format); }
std::string ControlsSettings::buttonOrder() const { return store_->getString(prefix_ + "button_order", "[0,1,2,3,4,5]"); }
void ControlsSettings::setButtonOrder(const std::string& json) { store_->setString(prefix_ + "button_order", json); }

DisplayMode ControlsSettings::displayMode() const {
    return static_cast<DisplayMode>(static_cast<std::uint32_t>(store_->getInt(prefix_ + "display_mode", 0)));
}
void ControlsSettings::setDisplayMode(DisplayMode mode) { store_->setInt(prefix_ + "display_mode", static_cast<std::int64_t>(mode)); }
VolumeOrientation ControlsSettings::volumeOrientation() const {
    return static_cast<VolumeOrientation>(static_cast<std::uint32_t>(store_->getInt(prefix_ + "volume_orientation", 0)));
}
void ControlsSettings::setVolumeOrientation(VolumeOrientation orientation) {
    store_->setInt(prefix_ + "volume_orientation", static_cast<std::int64_t>(orientation));
}

bool ControlsSettings::showsVolume() const { return store_->getBool(prefix_ + "show_volume", true); }
void ControlsSettings::setShowsVolume(bool shows) { store_->setBool(prefix_ + "show_volume", shows); }
bool ControlsSettings::showsTrackInfo() const { return store_->getBool(prefix_ + "show_track_info", true); }
void ControlsSettings::setShowsTrackInfo(bool shows) { store_->setBool(prefix_ + "show_track_info", shows); }

JL_COMPONENT_END
