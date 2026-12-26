#pragma once
#include "common/Input.h"
#include "common/Log.h"
#include "playback_controls/ArrangementMenu.h"
#include "playback_controls/ArrangementStore.h"
#include "playback_controls/ItemLook.h"
#include "playback_controls/Player.h"
#include "playback_controls/PlayerUpdates.h"
#include "playback_controls/SeekModel.h"
#include "playback_controls/VolumeMemory.h"

JL_COMPONENT_BEGIN(playback_controls)

// The view of a panel, which reads from the model what it shows. An exception, also one of Objective-C, becomes an error
// on the console.
struct PanelDisplay {
    virtual ~PanelDisplay() = default;
    virtual void showArrangement() = 0;                        // another one, or it was changed
    virtual void showItems() = 0;                              // their looks may have changed
    virtual void showVolume() = 0;                             // the same for the volume, and the looks that depend on it
    virtual void showCover() = 0;                              // another one, or none
};

// What all panels share. It has to outlive them, and so does what it uses.
struct PanelShared {
    ArrangementStore& store;
    std::shared_ptr<Log> log;
    PlayerUpdates& updates;
    VolumeMemory& memory;
    Selectors& selectors;
    CommandBoard& commands;
    std::shared_ptr<SettingsStore> settings;
};

constexpr const char* kHoldToCustomize = "foo_jl_playback_controls.hold_to_customize";   // bools, on by default
constexpr const char* kVolumeScroll = "foo_jl_playback_controls.volume_scroll";
constexpr const char* kSliderColour = "foo_jl_playback_controls.slider_colour";          // a SliderColour
constexpr const char* kSliderOwnColour = "foo_jl_playback_controls.slider_own_colour";   // ARGB in Display P3

// Of the part left of the knob, of the volume and the position in all panels.
enum class SliderColour { Accent, Grey, Own };
constexpr std::uint32_t kFirstOwnColour = 0xFFFFB000;          // the visualisers' amber
struct SliderFill { SliderColour colour = SliderColour::Accent; std::uint32_t own = kFirstOwnColour; };
SliderFill sliderFill(SettingsStore& settings);

// An entry of a menu that the model makes. It has the item itself, as the arrangement may change while the menu is open.
struct MenuChoice {
    Item item;
    int value = 0;                                             // Order, Selector: the index. Volume: a step up (1) or down (-1), or mute (0)
    std::string title;                                         // Selector: at that index, which may have another value by now
};
struct ItemsMenu {
    std::vector<MenuItem> items;                               // the id of a command is its index in choices, plus 1
    std::vector<MenuChoice> choices;
};

// One panel: which arrangement it has, what the items show and what they do. Main thread.
class PanelModel final : public PlayerListener, public CommandListener {
public:
    // The parameters are those of the layout or of JL Shell: instance_id, jl_host, jl_slot. The display has to outlive the
    // panel. A panel seen for the first time gets its arrangement here, from the settings of the old versions.
    PanelModel(const HostParameters& parameters, const PanelShared& shared, std::unique_ptr<Player> player, PanelDisplay& display);
    // A preview, which is no panel: `shows` has the id of its arrangement, and is asked at each change of one. It has no menu.
    PanelModel(std::function<std::string()> shows, const PanelShared& shared, std::unique_ptr<Player> player, PanelDisplay& display);
    ~PanelModel() override;
    PanelModel(const PanelModel&) = delete;
    PanelModel& operator=(const PanelModel&) = delete;

    const PanelKey& key() const { return key_; }
    const Arrangement& arrangement() const { return arrangement_; }
    ItemLook look(const Item& item) const { return lookOf(item, state_); }
    const VolumeDisplay& volume() const { return state_.volumeShown; }
    SeekDisplay position() const;
    const SharedBytes& cover() const { return cover_; }         // the file of the front cover. Only if an item shows it
    // For a host that asks: what today's items need in JL Shell's bar and top band. Nothing elsewhere.
    std::optional<Size> wishedSize() const;

    void arrangementChanged();                                 // or another one is to be shown
    void refresh();                                            // reads the player once
    void shown();                                              // the same, and follows the player from now on
    void hidden();

    void playbackChanged() override;
    void trackChanged() override;
    void volumeChanged() override;
    void coverChanged() override;
    void commandsChanged() override;

    // From the view.
    void press(const Item& item);                              // a click on it, for those without a menu
    ItemsMenu menuOf(const Item& item);                        // what a click opens; empty for most
    ItemsMenu overflowMenu(const std::vector<ItemId>& overflow);   // of the "..." button
    void choose(const MenuChoice& choice);
    ArrangementMenu contextMenu() const;
    bool customizesByHolding() const;                          // the mouse on an empty spot
    bool turnsByWheel() const { return settings_->getBool(kVolumeScroll, true); }   // the volume, over its control
    SliderFill sliderFill() const { return playback_controls::sliderFill(*settings_); }
    void useArrangement(const std::string& id);
    std::string nameForNew() const;                            // to suggest for saveAsNew
    Status saveAsNew(const std::string& name);                 // a copy of what it shows, which the panel uses from then on
    std::string separateLine() const;                          // see ArrangementMenu.h
    void seek(const SeekTo& to);                               // not if another track is on its way or plays by now
    void setVolume(float db);
    void stepVolume(int direction);
    void turnVolume(int direction);                            // a step of the wheel
    void toggleDeviceMute();

    // For who edits the arrangement.
    ArrangementStore& store() { return store_; }
    std::vector<std::pair<Uuid, std::string>> selectors() { return selectors_.list(); }
    std::vector<CommandEntry> menuCommands() { return commands_.list(); }
    bool checkFormat(const std::string& format) { return player_->checkFormat(format); }
    std::string result(const std::string& format);             // of a title format, for the playing track

private:
    PanelModel(PanelKey key, std::function<std::string()> shows, const PanelShared& shared, std::unique_ptr<Player> player, PanelDisplay& display);
    Arrangement currentArrangement();
    template <class F> bool display(const char* what, F show);   // false: it threw
    void takeArrangement();                                    // after a change of arrangement_
    bool readState();                                          // both false if the player failed
    bool readTrack();
    void showTrack(bool coverAgain);
    bool readCover(bool again);                                // true if it is another one
    void readSelectors();
    void readCommands();
    void followMenus();
    void toggleMute();
    void addTo(ItemsMenu& menu, const Item& item);

    PanelKey key_;
    std::function<std::string()> previews_;                    // empty for a panel
    ArrangementStore& store_;
    std::shared_ptr<Log> log_;
    std::unique_ptr<Player> player_;
    PlayerUpdates& updates_;
    VolumeMemory& memory_;
    Selectors& selectors_;
    CommandBoard& commands_;
    std::shared_ptr<SettingsStore> settings_;
    PanelDisplay& display_;
    Arrangement arrangement_;
    std::vector<std::string> formats_;                         // of its texts and times
    std::vector<Uuid> selectorIds_;                            // of its items, as the next
    std::vector<CommandRef> commandRefs_;
    ControlsState state_;
    bool shown_ = false;
    bool hasArt_ = false;                                      // among its items
    SharedBytes cover_;
    bool showsOpening_ = false;                                // in place of the texts
    VolumeModeLog volumeModeLog_;
    ObserverList<const std::string&>::Token changes_;
    ObserverList<>::Token selections_;                         // while it is shown
};

JL_COMPONENT_END
