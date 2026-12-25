#pragma once
#include "common/tests/Fakes.h"
#include "playback_controls/PanelModel.h"

// A panel with a player, a view and a console that write down what they are told.
JL_COMPONENT_BEGIN(playback_controls)
namespace fakes {

struct FakePlayer final : Player {
    std::string& calls;
    std::optional<State> stateNow = State{};
    std::optional<Volume> volumeNow = Volume{.db = 0.0f};
    bool takesDb = true;
    std::map<std::string, std::string> texts;                  // by title format
    SharedBytes coverNow;
    int coverReads = 0;
    std::vector<std::string> orderNames{"Default", "Repeat (playlist)", "Shuffle (tracks)"};
    explicit FakePlayer(std::string& c) : calls(c) {}

    std::optional<State> state() override { return stateNow; }
    std::optional<Volume> volume() override { return volumeNow; }
    std::optional<std::string> text(const std::string& format) override {
        const auto found = texts.find(format);
        return found == texts.end() ? std::nullopt : std::optional(found->second);
    }
    SharedBytes cover() override { coverReads++; return coverNow; }
    bool checkFormat(const std::string& format) override { return format != "wrong"; }
    std::vector<std::string> orders() override { return orderNames; }
    void setOrder(std::size_t index) override {
        calls += "order " + std::to_string(index) + ";";
        stateNow->order = orderNames.at(index);
    }
    void run(const Item& item) override {
        calls += "run " + lookOf(item, {}).label + ";";
        if (item.type == ItemType::StopAfterCurrent) stateNow->stopAfterCurrent = !stateNow->stopAfterCurrent;
    }
    void seek(double seconds) override { calls += "seek " + std::to_string(static_cast<int>(seconds)) + ";"; }
    bool setVolume(float db) override { calls += "set " + std::to_string(static_cast<int>(db)) + ";"; return takesDb; }
    void stepVolume(int direction) override { calls += "step " + std::to_string(direction) + ";"; }
    void toggleDeviceMute() override { calls += "mute device;"; }
    void showPlayingTrack() override { calls += "show;"; }
    void failed(const char* what) override { calls += std::string("failed to ") + what + ";"; }
};
struct Lines final : Log {
    std::string& calls;
    explicit Lines(std::string& c) : calls(c) {}
    void line(std::string_view text) override { calls += "'" + std::string(text) + "';"; }
};
struct ItemsDisplay final : PanelDisplay {
    std::string& calls;
    std::function<void()> fail;                                // called instead of showing, to throw
    explicit ItemsDisplay(std::string& c) : calls(c) {}
    void showArrangement() override { say("arrangement;"); }
    void showItems() override { say("items;"); }
    void showVolume() override { say("volume;"); }
    void showCover() override { say("cover;"); }
private:
    void say(const char* what) { if (fail) fail(); else calls += what; }
};
// Panels that share the store.
struct ModelSetup {
    std::string calls;                                         // of the player, the display and the log, in their order
    std::shared_ptr<SettingsStore> settings = makeMemorySettings();
    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    bool opens = true;                                         // is_playing() while a track is on its way
    PlayerUpdates updates{executor, [this] { return opens; }, [] { return false; }};
    VolumeMemory memory{settings};
    ArrangementStore store{settings, [n = 0]() mutable { return "id-" + std::to_string(++n); }};
    ItemsDisplay display{calls};
    FakePlayer* player = nullptr;                              // of the newest panel

    std::unique_ptr<PanelModel> panel(const HostParameters& parameters = {}) { return panel(parameters, display); }
    std::unique_ptr<PanelModel> panel(const HostParameters& parameters, PanelDisplay& shownBy) {
        auto made = std::make_unique<FakePlayer>(calls);
        player = made.get();
        return std::make_unique<PanelModel>(parameters, store, std::make_shared<Lines>(calls), std::move(made), updates, memory, shownBy);
    }
    std::string take() { return std::exchange(calls, {}); }
};
inline const HostParameters kBar{{"jl_host", "shell"}, {"jl_slot", "bar"}};

}
JL_COMPONENT_END
