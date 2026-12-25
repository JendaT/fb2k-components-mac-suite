//
//  OrganizerFakes.h
//
//  The organizer's panel on stand-ins that keep to an organizer_cases::World and write down in it what was done.
//

#pragma once

#include "common/tests/Fakes.h"
#include "plorg/PlaylistCheck.h"
#include "plorg/PlaylistImports.h"
#include "plorg/PlorgSettings.h"
#include "plorg/TreeCommands.h"
#include "plorg/tests/OrganizerCases.h"

#include <functional>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace organizer_cases {

struct WorldLog final : jl::Log {
    explicit WorldLog(World &w) : world(w) {}
    void line(std::string_view text) override;
    World &world;
};

struct WorldPlaylists final : jl::plorg::OrganizerHost {
    WorldPlaylists(World &w, std::shared_ptr<jl::Log> l) : world(w), log(std::move(l)) {}
    size_t count() override { return world.playlists.size(); }
    std::string name(size_t index) override { return world.playlists.at(index).name; }
    std::optional<size_t> find(const std::string &name) override { return world.find(name); }
    bool rename(size_t index, const std::string &name) override { return world.rename(index, name); }
    std::optional<size_t> create(const std::string &name) override { return world.create(name); }
    void remove(size_t index) override { world.remove(index); }
    std::optional<size_t> active() override { return world.active; }
    std::optional<size_t> playing() override { return world.playing; }
    void activate(size_t index) override { world.activate(index); }
    size_t trackCount(size_t index) override {
        if (counting) counting();
        return world.count(index);
    }
    Strings stored(const Strings &paths) override {
        Strings out;
        for (const std::string &p : paths) out.push_back(throughLink(p.c_str()));  // foobar2000's texts end at a NUL
        return out;
    }
    size_t addTracks(size_t index, size_t position, const std::vector<jl::plorg::TrackPlace> &tracks, bool select) override {
        selected.push_back(select);
        Strings places;
        for (const auto &t : tracks) places.push_back(t.subsong > 0 ? t.location + '#' + std::to_string(t.subsong) : t.location);
        world.insert(index, position, places);
        return places.size();
    }
    void importTracks(size_t index, const std::string &name, const Strings &paths) override {
        world.insert(index, 0, stored(paths));
        log->line("Added " + std::to_string(paths.size()) + " tracks to playlist: " + name);
    }
    bool importDropped(const std::string &name, const Strings &paths) override {
        Strings places = stored(paths);
        std::erase(places, "");
        if (places.empty() || name.empty()) return false;
        const auto index = world.find(name);
        if (!index) return true;
        world.insert(*index, trackCount(*index), places);
        log->line("Added " + std::to_string(places.size()) + " dropped tracks to playlist: " + name);
        return true;
    }
    size_t copyTracks(size_t from, const std::vector<size_t> &rows, size_t to) override {
        Strings copied;
        for (const size_t row : rows) copied.push_back(world.playlists.at(from).tracks.at(row));
        world.insert(to, world.playlists.at(to).tracks.size(), copied);
        return copied.size();
    }

    World &world;
    std::shared_ptr<jl::Log> log;
    std::function<void()> counting;  // before each count
    std::vector<bool> selected;      // of each addTracks: whether they were to be selected
};

struct SavedTree final : jl::plorg::TreeFile {
    std::string path() override { return "/home/Library/foobar2000-v2/foo_plorg.yaml"; }
    std::optional<std::string> load() override { return text; }
    void save(const std::string &saved) override { text = saved; }
    std::string text;
};

struct WorldPrompts final : jl::Prompts {
    WorldPrompts(World &w, std::shared_ptr<jl::Executor> e) : world(w), executor(std::move(e)) {}
    void ask(jl::Prompt p, std::function<void(int)> onMain) override {
        executor->postMain([this, p = std::move(p), onMain = std::move(onMain)] {
            world.asked(p.title, p.message, p.buttons, p.warning);
            if (onMain) onMain(world.answer);
        });
    }
    World &world;
    std::shared_ptr<jl::Executor> executor;
};

// "~" in the World is "/home" here, on every platform.
struct FakePanel {
    explicit FakePanel(World &w, jl::path::Style s = jl::path::Style::Posix, std::string p = "/home/Library/foobar2000-v2")
        : world(w), style(s), profile(std::move(p)) {
        clock->setWall(jl::fromUtc({{2025, 1, 2}, 3, 4, 5}));
    }
    static std::string shortened(std::string s) { return jl::text::replaceAll(s, "/home", "~"); }

    void sync() {
        settings->setBool(jl::plorg::settings::kPathEncodedNames, world.encoding);
        for (const auto &[path, data] : world.files) files->addFile("/home" + path.substr(1), data);
        for (const std::string &track : world.tracks) files->addFile(track, "music");
    }
    void readFiles() {
        world.files.clear();
        const std::function<void(const std::string &)> read = [&](const std::string &folder) {
            const auto all = files->list(folder);
            if (!all) return;
            for (const jl::FolderEntry &e : all.value()) {
                const std::string path = folder + '/' + e.name;
                if (e.info.type == jl::FileInfo::Type::Folder) read(path);
                else if (const auto data = files->read(path)) world.files[shortened(path)] = std::string(data.value().begin(), data.value().end());
            }
        };
        read("/home");
    }

    World &world;
    const jl::path::Style style;
    const std::string profile;
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<jl::MemoryFiles> files = std::make_shared<jl::MemoryFiles>(clock, style);
    std::shared_ptr<jl::Log> log = std::make_shared<WorldLog>(world);
    std::shared_ptr<WorldPlaylists> playlists = std::make_shared<WorldPlaylists>(world, log);
    std::shared_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();
    std::shared_ptr<SavedTree> saved = std::make_shared<SavedTree>();
    jl::plorg::PlaylistTree tree{{playlists, saved, settings, log, executor}};
    jl::plorg::Organizer organizer{.tree = tree, .playlists = playlists, .settings = settings, .files = files, .log = log, .clock = clock,
                                   .calendar = std::make_shared<jl::FixedCalendar>(), .prompts = std::make_shared<WorldPrompts>(world, executor),
                                   .profile = profile, .style = style};
    jl::plorg::TreeCommands commands{organizer};
    jl::plorg::PlaylistImports imports{organizer};
    jl::plorg::PlaylistCheck check{organizer};
};

inline void WorldLog::line(std::string_view text) { world.note("> " + shown(FakePanel::shortened("[Plorg] " + std::string(text)))); }

} // namespace organizer_cases
