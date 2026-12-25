#pragma once
#include <SDK/foobar2000.h>
#include "playback_controls/Player.h"

JL_COMPONENT_BEGIN(playback_controls)

class SdkPlayer final : public Player {
public:
    void setFormats(const std::string& topRow, const std::string& bottomRow) override;
    std::optional<State> state() override;
    std::optional<Track> track() override;
    std::optional<Volume> volume() override;
    void playOrPause() override;
    void stop() override;
    void previous() override;
    void next() override;
    bool setVolume(float db) override;
    void stepVolume(int direction) override;
    void showPlayingTrack() override;

private:
    titleformat_object::ptr topRow_, bottomRow_;
};

JL_COMPONENT_END
