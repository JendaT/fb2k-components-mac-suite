#pragma once
#include <SDK/foobar2000.h>
#include "playback_controls/Player.h"
#include <map>

JL_COMPONENT_BEGIN(playback_controls)

class SdkPlayer final : public Player {
public:
    std::optional<State> state() override;
    std::optional<Volume> volume() override;
    std::optional<std::string> text(const std::string& format) override;
    SharedBytes cover() override;
    bool checkFormat(const std::string& format) override;
    std::vector<std::string> orders() override;
    void setOrder(std::size_t index) override;
    void run(const Item& item) override;
    void seek(double seconds) override;
    bool setVolume(float db) override;
    void stepVolume(int direction) override;
    void toggleDeviceMute() override;
    void showPlayingTrack() override;
    void failed(const char* what) override { report(what); }

private:
    static void report(const char* what);
    template <class F> static bool attempt(const char* what, F f);
    std::map<std::string, titleformat_object::ptr> compiled_;
};

JL_COMPONENT_END
