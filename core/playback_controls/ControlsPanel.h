#pragma once
#include "common/Log.h"
#include "playback_controls/ButtonOrder.h"
#include "playback_controls/ControlsSettings.h"
#include "playback_controls/ControlsState.h"
#include "playback_controls/Player.h"
#include "playback_controls/PlayerUpdates.h"
#include "playback_controls/StackedLayout.h"
#include "playback_controls/VolumeMemory.h"

JL_COMPONENT_BEGIN(playback_controls)

// The view of a panel, classic or stacked. An exception from the first three, also one of Objective-C, becomes an error
// on the console.
struct ControlsDisplay {
    virtual ~ControlsDisplay() = default;
    virtual void showPlayback(const ControlsState& state) = 0;   // the Play button and the colour of the track's name
    virtual void showTrack(const ControlsState& state) = 0;      // the two rows of text
    virtual void showVolume(const VolumeDisplay& volume) = 0;
    virtual void showEditing(bool editing) = 0;                  // classic only
};

// One panel: what it shows and what its buttons and its menu do. Main thread.
class ControlsPanel final : public PlayerListener {
public:
    // The parameters are those of the layout or of JL Shell: instance_id, jl_host, jl_slot. The display, the updates,
    // the memory and what they use have to outlive the panel.
    ControlsPanel(const HostParameters& parameters, std::shared_ptr<SettingsStore> store, std::shared_ptr<Log> log,
                  std::unique_ptr<Player> player, PlayerUpdates& updates, VolumeMemory& memory,
                  ControlsDisplay& display);
    ~ControlsPanel() override;
    ControlsPanel(const ControlsPanel&) = delete;
    ControlsPanel& operator=(const ControlsPanel&) = delete;

    Layout layout() const { return layout_; }
    // Right before the view is made. Reads the display mode and the order that a classic view starts with; a stacked
    // one has neither.
    void open();
    const std::shared_ptr<ButtonOrder>& order() const { return order_; }
    void refresh();                                            // reads the player once
    void shown();                                              // the same, and follows the player from now on
    void hidden();

    void playbackChanged() override;
    void trackChanged() override;
    void volumeChanged() override;

    // From the view.
    Player& player() { return *player_; }                      // for the commands that change nothing here
    void setVolume(float db);
    void stepVolume(int direction);
    void toggleDeviceMute();
    void toggleEditing();                                      // its end saves the order
    void saveOrder();                                          // after a drop
    std::vector<MenuItem> menu() const;
    void choose(int command);                                  // a new display mode shows when the panel is made again

private:
    template <class F> bool display(const char* what, F show);   // false: it threw

    Layout layout_;
    ControlsSettings settings_;
    std::shared_ptr<Log> log_;
    std::unique_ptr<Player> player_;
    PlayerUpdates& updates_;
    VolumeMemory& memory_;
    ControlsDisplay& display_;
    std::shared_ptr<ButtonOrder> order_;                       // shared with the view, which moves its items
    ControlsState state_;
    bool showsOpening_ = false;                                // in place of the texts
    VolumeModeLog volumeModeLog_;
    bool editing_ = false;
};

JL_COMPONENT_END
