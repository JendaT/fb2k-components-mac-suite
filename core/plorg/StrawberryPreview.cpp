//
//  StrawberryPreview.cpp
//  foo_plorg
//

#include "plorg/StrawberryPreview.h"

#include "common/Text.h"
#include "plorg/PlainSearch.h"

#include <algorithm>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

// --- An item

StrawberryItem::Tick StrawberryItem::tick() const {
    if (!isFolder) return ticked ? Tick::On : Tick::Off;
    bool on = false, off = false;
    for (const auto &child : children) {
        const Tick t = child->tick();
        on |= t != Tick::Off;
        off |= t != Tick::On;
    }
    return !on ? Tick::Off : off ? Tick::Some : Tick::On;
}

int64_t StrawberryItem::tracks() const {
    if (!isFolder) return static_cast<int64_t>(playlist.tracks.size());
    int64_t out = 0;
    for (const auto &child : children) out += child->tracks();
    return out;
}

std::string StrawberryItem::count() const {
    const int64_t n = tracks();
    return n > 0 ? std::to_string(n) : "";
}

void StrawberryItem::setTicked(bool on) {
    ticked = on;
    for (const auto &child : children) child->setTicked(on);
}

// --- Loading

void StrawberryPreview::load(const std::string &file) {
    if (!services_.files->stat(file)) return failed("Strawberry database not found");
    const auto db = Database::open(file, Database::Mode::ReadOnly);
    if (!db) return failed("Failed to open database");
    read(*db.value());
}

void StrawberryPreview::read(Database &db) {
    Result<StrawberryPlaylists> found = strawberryPlaylists(db, existing(), services_.style, *services_.log);
    if (!found) {
        services_.log->line("Strawberry import: failed to query playlists: " + found.error().message);
        return failed("Failed to read Strawberry database");
    }
    std::map<std::string, StrawberryItem *> folders;
    int64_t tracks = 0;
    for (FoundPlaylist &playlist : found.value().playlists) {
        tracks += static_cast<int64_t>(playlist.tracks.size());
        add(std::move(playlist), folders);
    }
    status_ = std::to_string(playlists_.size()) + " playlists, " + std::to_string(tracks) + " tracks";
    if (found.value().known > 0) status_ += " (" + std::to_string(found.value().known) + " already exist)";
    canImport_ = !playlists_.empty();
    toggleTitle_ = allTicked() ? strawberry_sheet::kDeselectAll : strawberry_sheet::kSelectAll;
}

void StrawberryPreview::failed(const char *status) {
    status_ = status;
    canImport_ = false;
}

// foobar2000's playlists by name, only those before the first whose name can't be read.
std::set<std::string> StrawberryPreview::existing() const {
    std::set<std::string> out;
    try {
        const size_t count = services_.playlists->count();
        for (size_t i = 0; i < count; i++) {
            auto name = text::decodeLikeNSString(services_.playlists->name(i));
            if (!name) break;
            out.insert(*std::move(name));
        }
    } catch (...) {  // as above: the rest is offered
    }
    return out;
}

void StrawberryPreview::add(FoundPlaylist playlist, std::map<std::string, StrawberryItem *> &folders) {
    StrawberryItem *folder = nullptr;
    std::string path;
    const auto put = [&](std::string name, bool isFolder) {
        auto item = std::make_unique<StrawberryItem>();
        item->name = std::move(name);
        item->isFolder = isFolder;
        return (folder ? folder->children : top_).emplace_back(std::move(item)).get();
    };
    for (std::string &name : splitAt(playlist.folder, "/")) {
        if (name.empty()) continue;
        path += (path.empty() ? "" : "/") + name;
        StrawberryItem *&known = folders[path];
        if (!known) known = put(std::move(name), true);
        folder = known;
    }
    StrawberryItem *item = put(playlist.name, false);
    item->playlist = std::move(playlist);
    playlists_.push_back(item);
}

// --- Choosing

bool StrawberryPreview::allTicked() const {
    return std::ranges::all_of(playlists_, &StrawberryItem::ticked);
}

void StrawberryPreview::changed() {
    int64_t count = 0, tracks = 0;
    for (const StrawberryItem *item : playlists_) {
        if (!item->ticked) continue;
        count++;
        tracks += item->tracks();
    }
    status_ = std::to_string(count) + " of " + std::to_string(playlists_.size()) + " playlists selected (" + std::to_string(tracks) + " tracks)";
    canImport_ = count > 0;
    toggleTitle_ = allTicked() ? strawberry_sheet::kDeselectAll : strawberry_sheet::kSelectAll;
}

void StrawberryPreview::click(StrawberryItem &item) {
    item.setTicked(item.tick() != StrawberryItem::Tick::On);
    changed();
}

void StrawberryPreview::toggleAll() {
    const bool on = !allTicked();
    for (StrawberryItem *item : playlists_) item->ticked = on;
    changed();
}

std::vector<FoundPlaylist> StrawberryPreview::chosen() const {
    std::vector<FoundPlaylist> out;
    for (const StrawberryItem *item : playlists_) {
        if (item->ticked) out.push_back(item->playlist);
    }
    return out;
}

void StrawberryPreview::cancelled() const {
    services_.log->line("Strawberry import cancelled");
}

JL_COMPONENT_END
