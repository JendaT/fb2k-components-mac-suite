#include "playlist_tabs/TabsModel.h"
#include "common/Text.h"
#include <algorithm>
JL_COMPONENT_BEGIN(playlist_tabs)

std::string tabText(const Tab& tab, const TabList& list) { return tab.id == list.playing ? "▶ " + tab.name : tab.name; }

void TabsModel::refresh() {
    if (auto list = playlists_->list()) {
        shown_ = std::move(*list);
        display_.show(shown_);
    }
}

void TabsModel::playlistsChanged() {
    if (std::exchange(pending_, true)) return;
    executor_->postMain(life_.guard([this] {
        pending_ = false;
        refresh();
    }));
}

const Tab* TabsModel::find(const std::string& id) const {
    const auto found = std::find_if(shown_.tabs.begin(), shown_.tabs.end(), [&](const Tab& tab) { return tab.id == id; });
    return found == shown_.tabs.end() ? nullptr : &*found;
}

void TabsModel::click(const std::string& id, int clicks) {
    if (clicks == 1) playlists_->activate(id);
    else if (clicks == 2) rename(id);
}

void TabsModel::move(const std::string& id, std::size_t before) {
    // `before` counts the tabs on screen. If the playlists changed during the drag it is out of date, so do nothing.
    const auto now = playlists_->list();
    const auto same = [](const Tab& a, const Tab& b) { return a.id == b.id; };
    if (!now || !std::equal(now->tabs.begin(), now->tabs.end(), shown_.tabs.begin(), shown_.tabs.end(), same)) return;
    const Tab* tab = find(id);
    if (!tab) return;
    const auto from = static_cast<std::size_t>(tab - shown_.tabs.data());
    before = std::min(before, shown_.tabs.size());
    if (before == from || before == from + 1) return;
    std::vector<std::size_t> order;
    for (std::size_t i = 0; i <= shown_.tabs.size(); i++) {
        if (i == before) order.push_back(from);
        if (i < shown_.tabs.size() && i != from) order.push_back(i);
    }
    playlists_->reorder(order);
}

bool TabsModel::canDrop(const std::string& id) const {
    const Tab* tab = find(id);
    return tab && tab->canAdd;
}

bool TabsModel::drop(const std::string& id, const Drop& what) {
    if (!canDrop(id)) return false;
    if (!what.rows.rows.empty()) return playlists_->addRows(id, what.rows);
    if (!what.tracks.empty()) return playlists_->addTracks(id, what.tracks);
    return !what.places.empty() && playlists_->addPlaces(id, what.places);
}

std::vector<MenuItem> TabsModel::menu(const std::string& id) {
    std::vector<MenuItem> items{{.id = MenuNew, .title = "New Playlist"}, {.id = MenuNewAutoplaylist, .title = "New Autoplaylist…"},
                                {.id = MenuLoad, .title = "Load Playlist…"}};
    offered_ = playlists_->deleted();
    MenuItem restore{.kind = MenuItem::Kind::Submenu, .title = "Restore Playlist", .enabled = !offered_.empty()};
    for (std::size_t i = 0; i < offered_.size(); i++) {
        restore.children.push_back({.id = MenuRestore + static_cast<int>(i), .title = offered_[i].name});
    }
    items.push_back(std::move(restore));
    if (const Tab* tab = find(id)) {
        items.push_back({.kind = MenuItem::Kind::Separator});
        items.push_back({.id = MenuRename, .title = "Rename…", .enabled = tab->canRename});
        items.push_back({.id = MenuDuplicate, .title = "Duplicate"});
        items.push_back({.id = MenuSave, .title = "Save Playlist…"});
        if (tab->hasProperties) items.push_back({.id = MenuProperties, .title = "Autoplaylist Properties…"});
        items.push_back({.id = MenuDelete, .title = "Delete", .enabled = tab->canDelete});
    }
    return items;
}

void TabsModel::choose(int command, const std::string& id) {
    if (command >= MenuRestore) {
        const auto index = static_cast<std::size_t>(command - MenuRestore);
        if (index < offered_.size()) playlists_->restore(offered_[index].id);
        return;
    }
    switch (command) {
        case MenuNew: playlists_->createAndActivate(); break;
        case MenuNewAutoplaylist: newAutoplaylist({.name = "New Autoplaylist"}); break;
        case MenuProperties: playlists_->showProperties(id); break;
        case MenuLoad: playlists_->load(); break;
        case MenuSave: playlists_->save(id); break;
        case MenuRename: rename(id); break;
        case MenuDuplicate:
            if (const Tab* tab = find(id)) playlists_->duplicate(id, tab->name + " copy");
            break;
        case MenuDelete: remove(id); break;
        default: break;
    }
}

void TabsModel::rename(const std::string& id) {
    const Tab* tab = find(id);
    if (!tab || !tab->canRename) return;
    display_.askName(tab->name, life_.guard([this, id](const std::string& name) {
        if (const auto trimmed = text::trim(name); !trimmed.empty()) playlists_->rename(id, std::string(trimmed));
    }));
}

void TabsModel::newAutoplaylist(const AutoplaylistSpec& start) {
    display_.askAutoplaylist(start, life_.guard([this](AutoplaylistSpec spec) {
        spec.name = text::trim(spec.name);
        if (spec.name.empty()) spec.name = "New Autoplaylist";
        const Status made = playlists_->createAutoplaylist(spec);
        if (made) return;
        // "Edit" opens the dialog again with what was typed.
        prompts_->ask({.title = "The autoplaylist wasn’t created", .message = made.error().message,
                       .buttons = {"Edit", "Cancel"}, .cancel = 1, .warning = true},
                      life_.guard([this, spec](int button) {
                          if (button == 0) newAutoplaylist(spec);
                      }));
    }));
}

void TabsModel::remove(const std::string& id) {
    const Tab* tab = find(id);
    const auto tracks = playlists_->trackCount(id);
    if (!tab || !tab->canDelete || !tracks) return;
    if (*tracks == 0) return playlists_->remove(id);
    prompts_->ask({.title = "Delete the playlist “" + tab->name + "”?",
                   .message = "It has " + std::to_string(*tracks) + (*tracks == 1 ? " track" : " tracks") + ". The files are not deleted.",
                   .buttons = {"Delete", "Cancel"}, .cancel = 1, .warning = true},
                  life_.guard([this, id](int button) {
                      if (button == 0) playlists_->remove(id);
                  }));
}

JL_COMPONENT_END
