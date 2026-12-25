#pragma once
#include "common/tests/Fakes.h"
#include "playback_controls/ControlsPanel.h"

// A panel with a player, a view and a console that write down what they are told.
JL_COMPONENT_BEGIN(playback_controls)
namespace fakes {

struct FakePlayer final : Player {
    std::string& calls;
    std::optional<State> stateNow = State{};
    std::optional<Track> trackNow = Track{};
    std::optional<Volume> volumeNow = Volume{.db = 0.0f};
    bool takesDb = true;
    explicit FakePlayer(std::string& c) : calls(c) {}

    void setFormats(const std::string& top, const std::string& bottom) override { calls += "formats " + top + "|" + bottom + ";"; }
    std::optional<State> state() override { return stateNow; }
    std::optional<Track> track() override { return trackNow; }
    std::optional<Volume> volume() override { return volumeNow; }
    void playOrPause() override { calls += "play;"; }
    void stop() override { calls += "stop;"; }
    void previous() override { calls += "previous;"; }
    void next() override { calls += "next;"; }
    bool setVolume(float db) override { calls += "set " + std::to_string(static_cast<int>(db)) + ";"; return takesDb; }
    void stepVolume(int direction) override { calls += "step " + std::to_string(direction) + ";"; }
    void toggleDeviceMute() override { calls += "mute device;"; }
    void showPlayingTrack() override { calls += "show;"; }
    void failed(const char* what) override { calls += std::string("failed to ") + what + ";"; }
};
struct Display final : ControlsDisplay {
    std::string& calls;
    std::function<void()> fail;                                // called instead of showing, to throw
    explicit Display(std::string& c) : calls(c) {}
    void showPlayback(const ControlsState& s) override {
        if (fail) return fail();
        calls += std::string("pause ") + (s.showsPause() ? "1" : "0") + (s.dimsTrack() ? " dim;" : ";");
    }
    void showTrack(const ControlsState& s) override {
        if (fail) return fail();
        calls += "track " + s.topRow + "|" + s.bottomRow + ";";
    }
    void showVolume(const VolumeDisplay& v) override {
        if (fail) return fail();
        calls += v.stepped ? "steps " + std::to_string(v.value) + (v.canStepDown ? "-" : "") + (v.canStepUp ? "+" : "") + (v.deviceMuted.value_or(false) ? " muted;" : ";")
                           : "db " + std::to_string(static_cast<int>(v.db)) + ";";
    }
    void showEditing(bool on) override { calls += on ? "edit;" : "done;"; }
};
struct Lines final : Log {
    std::string& calls;
    explicit Lines(std::string& c) : calls(c) {}
    void line(std::string_view text) override { calls += "'" + std::string(text) + "';"; }
};
struct Setup {
    std::string calls;                                         // of the player, the display and the log, in their order
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    PlayerUpdates updates{executor, [] { return false; }};
    VolumeMemory memory{store};
    Display display{calls};
    FakePlayer* player = nullptr;

    std::unique_ptr<ControlsPanel> panel(const HostParameters& parameters = {}) {
        auto made = std::make_unique<FakePlayer>(calls);
        player = made.get();
        return std::make_unique<ControlsPanel>(parameters, store, std::make_shared<Lines>(calls), std::move(made), updates, memory, display);
    }
    std::string take() { return std::exchange(calls, {}); }
};
inline const HostParameters kBar{{"jl_host", "shell"}, {"jl_slot", "bar"}};

}
JL_COMPONENT_END
