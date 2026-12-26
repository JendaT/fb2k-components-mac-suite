#include "playback_controls/PanelModel.h"
#include "common/Text.h"
#include "playback_controls/VolumeModel.h"
#include <algorithm>

JL_COMPONENT_BEGIN(playback_controls)

SliderFill sliderFill(SettingsStore& settings) {
    SliderFill fill;
    const auto colour = settings.getInt(kSliderColour, 0);
    if (colour == 1 || colour == 2) fill.colour = static_cast<SliderColour>(colour);
    fill.own = static_cast<std::uint32_t>(settings.getInt(kSliderOwnColour, kFirstOwnColour)) | 0xFF000000u;
    return fill;
}

PanelModel::PanelModel(const HostParameters& parameters, const PanelShared& shared, std::unique_ptr<Player> player, PanelDisplay& display)
    : PanelModel(PanelKey::of(parameters), {}, shared, std::move(player), display) {}

PanelModel::PanelModel(std::function<std::string()> shows, const PanelShared& shared, std::unique_ptr<Player> player, PanelDisplay& display)
    : PanelModel(PanelKey{}, std::move(shows), shared, std::move(player), display) {}

PanelModel::PanelModel(PanelKey key, std::function<std::string()> shows, const PanelShared& shared, std::unique_ptr<Player> player,
                       PanelDisplay& display)
    : key_(std::move(key)), previews_(std::move(shows)), store_(shared.store), log_(shared.log), player_(std::move(player)), updates_(shared.updates),
      memory_(shared.memory), selectors_(shared.selectors), commands_(shared.commands), settings_(shared.settings),
      display_(display), arrangement_(currentArrangement()) {
    takeArrangement();
    // Any change may be of this panel's choice, whatever its id.
    changes_ = store_.changed().add([this](const std::string&) { arrangementChanged(); });
}

PanelModel::~PanelModel() {
    updates_.leave(*this);
    commands_.leave(*this);
}

Arrangement PanelModel::currentArrangement() {
    return previews_ ? store_.find(previews_()).value_or(defaultFor(key_.slot())) : store_.forPanel(key_);
}

void PanelModel::arrangementChanged() {
    Arrangement now = currentArrangement();
    if (now.id == arrangement_.id && sameContent(now, arrangement_)) {
        arrangement_.name = std::move(now.name);               // no item shows it
        return;
    }
    arrangement_ = std::move(now);
    takeArrangement();
    readTrack();
    readCover(false);
    if (shown_) {
        followMenus();
        readSelectors();
        readCommands();
    }
    display("show the arrangement", [this] { display_.showArrangement(); });
}

std::optional<Size> PanelModel::wishedSize() const {
    const HostSlot slot = key_.slot();
    if (slot == HostSlot::Bar || slot == HostSlot::Top) return Size{238, 52};
    return std::nullopt;
}

template <class F> bool PanelModel::display(const char* what, F show) {
    try {
        show();
        return true;
    } catch (...) {
        player_->failed(what);
        return false;
    }
}

void PanelModel::takeArrangement() {
    formats_.clear();
    state_.headlineItem = 0;
    hasArt_ = false;
    selectorIds_.clear();
    commandRefs_.clear();
    const auto add = [this](const std::string& format) {
        if (std::ranges::find(formats_, format) == formats_.end()) formats_.push_back(format);
    };
    eachItem(arrangement_, [&](const Item& i) {
        if (i.type == ItemType::Time) add(timeFormat(i));
        if (i.type == ItemType::Art) hasArt_ = true;
        if (i.type == ItemType::Selector && i.source) selectorIds_.push_back(*i.source);
        if (const auto ref = refOf(i); ref && std::ranges::find(commandRefs_, *ref) == commandRefs_.end()) commandRefs_.push_back(*ref);
        if (i.type != ItemType::Text) return;
        if (state_.headlineItem == 0) state_.headlineItem = i.id;
        add(i.top);
        if (i.bottom) add(*i.bottom);
    });
    std::erase_if(state_.texts, [this](const auto& text) { return std::ranges::find(formats_, text.first) == formats_.end(); });
}

void PanelModel::refresh() {
    readSelectors();
    playbackChanged();
    showTrack(true);                                           // nobody told a hidden panel of another cover
}

void PanelModel::shown() {
    shown_ = true;
    updates_.follow(*this);
    selections_ = selectors_.changed().add([this] {
        if (selectorIds_.empty()) return;
        readSelectors();
        display("show the selectors", [this] { display_.showItems(); });
    });
    followMenus();
    refresh();
}

void PanelModel::hidden() {
    shown_ = false;
    updates_.leave(*this);
    selections_.reset();
    commands_.leave(*this);
}

void PanelModel::followMenus() { commands_.follow(*this, commandRefs_); }

void PanelModel::readSelectors() {
    state_.selectors.clear();
    for (const Uuid& id : selectorIds_) {
        if (auto now = selectors_.state(id)) state_.selectors[id] = std::move(*now);
    }
}

void PanelModel::readCommands() {
    state_.commands.clear();
    for (const CommandRef& ref : commandRefs_) state_.commands[ref] = commands_.state(ref);
}

void PanelModel::commandsChanged() {
    readCommands();
    display("show the menu commands", [this] { display_.showItems(); });
}

bool PanelModel::readState() {
    const auto now = player_->state();
    if (!now) return false;
    state_.playing = now->playing;
    state_.paused = now->paused;
    state_.canSeek = now->canSeek;
    state_.position = now->position;
    state_.length = now->length;
    state_.stopAfterCurrent = now->stopAfterCurrent;
    state_.order = now->order;
    state_.inPlaylist = now->inPlaylist;
    state_.opening = updates_.opening();
    return true;
}

bool PanelModel::readTrack() {
    if (!readState()) return false;
    if (state_.opening) {
        state_.showOpening();
        showsOpening_ = true;
        return true;
    }
    if (std::exchange(showsOpening_, false) || (!state_.playing && !updates_.waiting())) state_.clearTrack();
    if (!state_.playing) return true;
    for (const std::string& format : formats_) {
        auto text = player_->text(format);
        if (!text) continue;                                   // the last one stays
        state_.texts[format] = std::move(*text);
        state_.headline.clear();
    }
    return true;
}

// The cover of the track before stays until the new one is loaded, or the new track takes its time.
bool PanelModel::readCover(bool again) {
    const SharedBytes before = cover_;
    if (!hasArt_ || state_.opening || !(state_.playing || updates_.waiting())) cover_.reset();
    else if (again || !cover_) cover_ = player_->cover();
    return cover_ != before;
}

SeekDisplay PanelModel::position() const {
    if (!state_.playing || state_.opening) return {.track = updates_.track()};
    return {.enabled = state_.canSeek, .position = state_.position, .length = state_.length, .track = updates_.track()};
}

void PanelModel::playbackChanged() {
    if (!readState()) return;
    readCommands();
    if (display("update playback state", [&] { display_.showItems(); })) volumeChanged();
}

void PanelModel::trackChanged() { showTrack(false); }

void PanelModel::showTrack(bool coverAgain) {
    if (!readTrack()) return;
    display("update track info", [&] { display_.showItems(); });
    if (readCover(coverAgain)) display("show the cover", [&] { display_.showCover(); });
}

void PanelModel::coverChanged() {
    if (readState() && readCover(true)) display("show the cover", [&] { display_.showCover(); });
}

void PanelModel::volumeChanged() {
    const auto now = player_->volume();
    if (!now) return;
    if (now->db) {
        state_.volume = *now->db;
        memory_.heard(*now->db);
    }
    state_.volumeShown = displayFor(now->custom, state_.volume, now->value, now->lowest, now->highest, now->muted);
    if (!display("read the volume", [&] { display_.showVolume(); })) return;
    if (const auto line = volumeModeLog_.line(state_.volumeShown, now->lowest, now->highest)) log_->line(*line);
}

void PanelModel::press(const Item& item) {
    switch (item.type) {
        case ItemType::Mute: toggleMute(); break;
        case ItemType::Text:
        case ItemType::Art: player_->showPlayingTrack(); break;
        case ItemType::Command:
            if (const auto ref = refOf(item)) commands_.run(*ref);
            break;
        default: player_->run(item);
    }
}

ItemsMenu PanelModel::menuOf(const Item& item) {
    ItemsMenu menu;
    if (item.type != ItemType::Order && item.type != ItemType::Selector) return menu;
    addTo(menu, item);
    std::vector<MenuItem> values = std::move(menu.items.front().children);   // out of its parent first, which goes
    menu.items = std::move(values);
    return menu;
}

ItemsMenu PanelModel::overflowMenu(const std::vector<ItemId>& overflow) {
    ItemsMenu menu;
    bool separate = false;                                     // before the next one
    const auto add = [&](const Item& i) {
        if (std::ranges::find(overflow, i.id) == overflow.end()) return;
        if (std::exchange(separate, false) && !menu.items.empty()) menu.items.push_back({.kind = MenuItem::Kind::Separator});
        addTo(menu, i);
    };
    const auto addAll = [&](const std::vector<Item>& items) {
        for (const Item& i : items) {
            if (i.type != ItemType::Group) {
                add(i);
                continue;
            }
            separate = true;
            for (const Item& child : i.children) add(child);
            separate = true;
        }
    };
    addAll(arrangement_.lead);
    for (const Row& row : arrangement_.rows) {
        for (const auto& zone : row.zones) addAll(zone);
    }
    addAll(arrangement_.trail);
    return menu;
}

void PanelModel::addTo(ItemsMenu& menu, const Item& item) {
    const auto command = [&](std::string title, int value, bool enabled = true, bool checked = false) {
        menu.choices.push_back({item, value, title});
        return MenuItem{.id = static_cast<int>(menu.choices.size()), .title = std::move(title), .enabled = enabled, .checked = checked};
    };
    const ItemLook look = this->look(item);
    const bool muted = VolumeModel(state_.volumeShown).muted();
    switch (item.type) {
        case ItemType::Order: {
            MenuItem orders{.kind = MenuItem::Kind::Submenu, .title = look.label};
            for (const std::string& name : player_->orders()) {
                orders.children.push_back(command(name, static_cast<int>(orders.children.size()), true, name == state_.order));
            }
            menu.items.push_back(std::move(orders));
            break;
        }
        case ItemType::Selector: {
            if (item.source) selectors_.opens(*item.source);
            const auto now = item.source ? selectors_.state(*item.source) : std::nullopt;
            if (!now || now->values.empty()) {
                menu.items.push_back(command(look.label, -1, false));
                break;
            }
            MenuItem list{.kind = MenuItem::Kind::Submenu, .title = look.label};
            for (std::size_t i = 0; i < now->values.size(); i++) {
                if (i > 0 && isCommand(*now, i)) list.children.push_back({.kind = MenuItem::Kind::Separator});
                list.children.push_back(command(now->values[i], static_cast<int>(i), true, i == now->selected));
            }
            menu.items.push_back(std::move(list));
            break;
        }
        case ItemType::Volume:
            menu.items.push_back(command(stepper::kUpLabel, 1, !state_.volumeShown.stepped || state_.volumeShown.canStepUp));
            menu.items.push_back(command(stepper::kDownLabel, -1, !state_.volumeShown.stepped || state_.volumeShown.canStepDown));
            menu.items.push_back(command("Mute", 0, true, muted));
            break;
        case ItemType::Mute: menu.items.push_back(command("Mute", 0, true, muted)); break;
        default: menu.items.push_back(command(look.label, 0, look.enabled, look.pressed.value_or(false)));
    }
}

void PanelModel::choose(const MenuChoice& choice) {
    switch (choice.item.type) {
        case ItemType::Order: player_->setOrder(static_cast<std::size_t>(choice.value)); break;
        case ItemType::Selector: {
            const auto now = choice.item.source ? selectors_.state(*choice.item.source) : std::nullopt;
            const auto index = static_cast<std::size_t>(choice.value);
            if (now && index < now->values.size() && now->values[index] == choice.title) selectors_.select(*choice.item.source, index);
            break;
        }
        case ItemType::Volume:
            if (choice.value == 0) toggleMute();
            else stepVolume(choice.value);
            break;
        default: press(choice.item);
    }
}

ArrangementMenu PanelModel::contextMenu() const { return previews_ ? ArrangementMenu{} : arrangementMenu(key_, store_.list(), arrangement_.id); }

bool PanelModel::customizesByHolding() const {
    const HostSlot slot = key_.slot();
    return !previews_ && slot != HostSlot::Bar && slot != HostSlot::Top && settings_->getBool(kHoldToCustomize, true);
}

std::string PanelModel::result(const std::string& format) {
    return player_->text(format).value_or(kNotPlaying);
}

void PanelModel::useArrangement(const std::string& id) {
    if (const Status done = store_.choose(key_, id); !done) log_->line("The arrangement wasn't changed: " + done.error().message);
}

std::string PanelModel::nameForNew() const { return store_.freeName(arrangement_.name.empty() ? "My Controls" : arrangement_.name); }

Status PanelModel::saveAsNew(const std::string& name) {
    const std::string trimmed(text::trim(name));
    const Result<std::string> copy = store_.duplicate(arrangement_.id, trimmed.empty() ? nameForNew() : trimmed);
    if (!copy) return copy.error();
    const Status done = store_.choose(key_, copy.value());
    if (!done) store_.remove(copy.value());                    // else a second try would make "Name 2"
    return done;
}

std::string PanelModel::separateLine() const { return playback_controls::separateLine(store_.panels()); }

void PanelModel::toggleMute() {
    if (state_.volumeShown.stepped) return toggleDeviceMute();
    setVolume(VolumeModel(state_.volumeShown).toggleMute(memory_));
}

// The slider may not know yet: while the next track opens, the panels go on showing the one before.
void PanelModel::seek(const SeekTo& to) {
    if (to.track == updates_.track() && !updates_.waiting()) player_->seek(to.second);
}

void PanelModel::setVolume(float db) {
    // A slider left over from before the output changed: never jump the device's volume, show its steps instead.
    if (!player_->setVolume(db)) volumeChanged();
}

void PanelModel::turnVolume(int direction) {
    const auto now = player_->volume();
    if (!now) return;
    if (!now->db) return stepVolume(direction);
    if (const float to = VolumeModel::stepped(*now->db, direction, now->step); to != *now->db) setVolume(to);
}

void PanelModel::stepVolume(int direction) {
    player_->stepVolume(direction);
    volumeChanged();                                           // foobar2000 reports it too; this shows it even if not
}

void PanelModel::toggleDeviceMute() {
    player_->toggleDeviceMute();
    volumeChanged();
}

JL_COMPONENT_END
