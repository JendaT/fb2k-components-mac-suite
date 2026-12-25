//
//  FakeEngine.h
//
//  LinkEngine and TraktorRemote on an engine_cases::World.
//

#pragma once

#include "plorg/LinkEngine.h"
#include "plorg/TraktorRemote.h"
#include "plorg/tests/EngineCases.h"

#include <atomic>
#include <cstdlib>
#include <memory>
#include <string>
#include <vector>

namespace fake_engine {

using namespace engine_cases;
using namespace jl::plorg;

inline TrackPlace placeOf(const std::string &track) {
    const size_t mark = track.find("#subsong=");
    if (mark == std::string::npos) return {track, 0};
    return {track.substr(0, mark), static_cast<uint32_t>(std::atoi(track.c_str() + mark + 9))};
}
inline std::string trackOf(const TrackPlace &place) {
    return place.subsong ? place.location + "#subsong=" + std::to_string(place.subsong) : place.location;
}

struct Tracks final : HubTracks {
    Tracks(const World &world, Strings all) : w(world), all(std::move(all)) {}
    size_t count() const override { return all.size(); }
    TrackPlace place(size_t i) const override { return placeOf(all.at(i)); }
    bool hasInfo(size_t i) const override { return w.tags.count(place(i).location) > 0; }
    std::optional<TrackInfo> info(size_t i) const override {
        const auto tags = w.tags.find(place(i).location);
        if (tags == w.tags.end()) return std::nullopt;
        const auto values = [](const std::string &tag) {
            Strings out;
            for (const std::string_view part : jl::text::split(tag, "; ")) if (!tag.empty()) out.emplace_back(part);
            return out;
        };
        const Tags &t = tags->second;
        return TrackInfo{values(t.artist), values(t.title), values(t.album), values(t.isrc), values(t.tidalId), t.seconds};
    }
    const World &w;
    const Strings all;
};

struct Hub final : LinkHub {
    explicit Hub(World &world) : w(world) {}
    bool libraryReady() override { return w.libraryReady; }
    HubTracksPtr library() override { return std::make_shared<Tracks>(w, w.library); }
    HubTracksPtr tracks(size_t playlist) override { return std::make_shared<Tracks>(w, w.playlists.at(playlist).tracks); }
    std::optional<HubTracksPtr> tracksAt(const std::vector<TrackPlace> &places) override {
        Strings all;
        for (const TrackPlace &place : places) {
            if (place.location == refused) return std::nullopt;
            all.push_back(trackOf(place));
        }
        return std::make_shared<Tracks>(w, all);
    }
    void loadTags(const HubTracks &tracks, const std::vector<size_t> &rows) override {
        std::string line = "tags";
        for (const size_t row : rows) line += ' ' + trackOf(tracks.place(row));
        w.note(line);
    }
    bool locked(size_t playlist) override { return w.playlists.at(playlist).locked; }
    void backUp(size_t playlist) override {
        w.note("undo " + w.playlists.at(playlist).name);
        if (throws) throw std::runtime_error("no");
    }
    bool remove(size_t playlist, const std::vector<size_t> &rows) override { return w.remove(playlist, rows); }
    bool insert(size_t playlist, size_t position, const HubTracks &tracks) override {
        if (w.refusesEdits) return false;
        w.insert(playlist, position, static_cast<const Tracks &>(tracks).all);
        return true;
    }
    bool reorder(size_t playlist, const std::vector<size_t> &order) override { return !w.refusesEdits && w.reorder(playlist, order); }
    std::string nativePath(const std::string &location) override { return w.nativePath(location).value_or(""); }
    void quit() override { hasQuit = true; }

    World &w;
    std::string refused = "-";  // a location that foobar2000 can't have
    bool throws = false, hasQuit = false;
};

struct Lists final : OrganizerHost, PlaylistIds {
    explicit Lists(World &world) : w(world) {}
    size_t count() override { return w.playlists.size(); }
    std::string name(size_t index) override { return w.playlists.at(index).name; }
    std::optional<size_t> find(const std::string &name) override { return w.find(name); }
    bool rename(size_t index, const std::string &name) override {
        w.playlists.at(index).name = name;
        return true;
    }
    std::optional<size_t> create(const std::string &name) override { return w.create(name); }
    size_t trackCount(size_t index) override { return w.playlists.at(index).tracks.size(); }

    bool available() override { return w.withIds; }
    std::optional<jl::Uuid> at(size_t index) override {
        return w.withIds && index < w.playlists.size() ? jl::Uuid::parse(w.playlists[index].id) : std::nullopt;
    }
    std::optional<size_t> find(const jl::Uuid &id) override {
        for (size_t i = 0; w.withIds && i < w.playlists.size(); i++) if (jl::Uuid::parse(w.playlists[i].id) == id) return i;
        return std::nullopt;
    }

    // Not asked for.
    void remove(size_t) override {}
    std::optional<size_t> active() override { return std::nullopt; }
    std::optional<size_t> playing() override { return std::nullopt; }
    void activate(size_t) override {}
    std::vector<std::string> stored(const std::vector<std::string> &paths) override { return paths; }
    size_t addTracks(size_t, size_t, const std::vector<TrackPlace> &, bool) override { return 0; }
    void importTracks(size_t, const std::string &, const std::vector<std::string> &) override {}
    bool importDropped(const std::string &, const std::vector<std::string> &) override { return false; }
    size_t copyTracks(size_t, const std::vector<size_t> &, size_t) override { return 0; }

    World &w;
};

struct Computer final : TraktorHost {
    explicit Computer(World &world) : w(world) {}
    void startWatching(std::function<void()> traktor, std::function<void()> connected) override {
        traktorChanged = std::move(traktor);
        diskConnected = std::move(connected);
    }
    void stopWatching() override {
        traktorChanged = diskConnected = nullptr;
        stopped = true;
    }
    std::string number(size_t n) override { return '#' + std::to_string(n); }
    std::optional<int64_t> traktorOpenedAt() override { return w.traktorRuns ? std::optional(w.openedAt) : std::nullopt; }
    std::string bootVolume() override { return kBoot; }
    std::vector<MirrorVolume> volumes() override {
        std::vector<MirrorVolume> out;
        for (const Disk &d : w.disks) out.push_back({d.id, d.name, d.path, ""});
        return out;
    }
    std::string linkTarget(const std::string &folder) override {
        const auto target = w.files->linkTarget(folder);
        return target ? resolveLinkTarget(folder, target.value(), jl::path::Style::Posix) : "";
    }
    bool acceptsXml(std::string_view) override { return w.xmlIsFine; }
    void pause(jl::Millis time) override {
        w.clock->advance(time);
        if (w.paused) w.paused();
    }

    World &w;
    std::function<void()> traktorChanged, diskConnected;
    std::atomic<bool> stopped = false;
};

struct TreeText final : TreeFile {
    explicit TreeText(World &world) : w(world) {}
    std::string path() override { return "tree"; }
    std::optional<std::string> load() override { return w.treeText.empty() ? std::nullopt : std::optional(w.treeText); }
    void save(const std::string &saved) override { w.treeText = saved; }
    World &w;
};

struct Notes final : jl::Log {
    explicit Notes(World &world) : w(world) {}
    void line(std::string_view said) override { w.note("> " + std::string(said)); }
    World &w;
};

struct Subject final : EngineSubject {
    explicit Subject(World &world)
        : w(world), lists(std::make_shared<Lists>(world)), hub(std::make_shared<Hub>(world)), computer(std::make_shared<Computer>(world)),
          log(std::make_shared<Notes>(world)), tree({lists, std::make_shared<TreeText>(world), world.settings, log, world.executor}),
          engine({.tree = tree, .playlists = lists, .ids = lists, .hub = hub, .makeRemote = [this] { return remote(); }, .settings = w.settings,
                  .files = w.files, .disk = w.disk, .log = log, .executor = w.executor, .clock = w.clock}),
          changed(engine.changed.add([this] { w.note("changed"); })), suggested(engine.reviewSuggested.add([this] { w.note("suggested"); })) {
        if (!w.treeText.empty()) tree.load();
        w.edited = [this](size_t playlist) { engine.playlistEdited(playlist); };
    }
    ~Subject() override { w.edited = nullptr; }

    std::shared_ptr<LinkRemote> remote() {
        return made = makeTraktorRemote({.host = computer, .hub = hub, .settings = w.settings, .files = w.files, .disk = w.disk, .log = log,
                                  .executor = w.executor, .clock = w.clock, .calendar = std::make_shared<jl::FixedCalendar>(), .home = kHome,
                                  .documents = kDocuments, .backups = kHome + "/Library/Application Support/foo_jl_plorg/traktor",
                                  .style = jl::path::Style::Posix});
    }

    void start() override { engine.start(kStore, kProfile); }
    void stop() override { engine.stop(); }
    void settingsChanged() override { engine.settingsChanged(); }
    void refreshStatus() override { engine.refreshStatus(); }
    std::string status() override { return engine.statusText(); }
    PlaylistLinks &links() override { return engine; }
    std::optional<LinkInfo> linkOf(const std::string &name) override { return engine.linkOf(name); }
    std::optional<std::string> whyNotLinkable(const std::string &name) override { return engine.whyNotLinkable(name); }
    void playlistReplaced(size_t playlist, const std::vector<std::pair<std::string, std::string>> &tracks) override {
        const auto native = [](const std::string &track) { return hubNative(placeOf(track).location, placeOf(track).subsong); };
        Replacements replaced;
        for (const auto &[before, after] : tracks) replaced.emplace_back(native(before), native(after));
        engine.itemsReplaced(playlist, replaced);
    }
    void playlistRenamed(size_t playlist, const std::string &name) override { engine.playlistRenamed(playlist, name); }
    void playlistsRemoved() override { engine.playlistsRemoved(); }
    void libraryChanged() override { engine.libraryChanged(); }
    void libraryTagsChanged() override { engine.libraryTagsChanged(); }
    void libraryReady() override { engine.libraryLoaded(); }
    void applicationChanged(bool traktor) override { if (traktor && computer->traktorChanged) computer->traktorChanged(); }
    void diskMounted() override { if (computer->diskConnected) computer->diskConnected(); }
    void addFolder(const std::string &name) override { tree.addRoot(makeNode(PlaylistNode::Kind::Folder, name)); }

    World &w;
    std::shared_ptr<Lists> lists;
    std::shared_ptr<Hub> hub;
    std::shared_ptr<Computer> computer;
    std::shared_ptr<jl::Log> log;
    std::shared_ptr<LinkRemote> made;  // the last one
    PlaylistTree tree;
    LinkEngine engine;
    jl::ObserverList<>::Token changed, suggested;
};

} // namespace fake_engine
