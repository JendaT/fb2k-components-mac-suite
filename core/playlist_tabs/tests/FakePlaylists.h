#pragma once
#include "playlist_tabs/TabsModel.h"
#include <algorithm>
// For the tests of TabsModel and of the Mac view.

namespace {
using namespace jl;
using namespace jl::playlist_tabs;

// Three playlists: Rock (active), Jazz and a locked one. Writes down each call in `done`.
struct FakePlaylists final : Playlists {
    TabList now{{{"a", "Rock"}, {"b", "Jazz"}, {.id = "l", .name = "Locked", .canRename = false, .canDelete = false}}, "a"};
    std::size_t tracks = 0;
    bool quitting = false;
    std::vector<DeletedPlaylist> bin;
    std::string wrongQuery;
    std::vector<std::string> done;

    std::optional<TabList> list() override { return quitting ? std::nullopt : std::optional(now); }
    std::optional<std::size_t> trackCount(const std::string& id) override {
        const bool known = std::any_of(now.tabs.begin(), now.tabs.end(), [&](const Tab& t) { return t.id == id; });
        return known ? std::optional(tracks) : std::nullopt;
    }
    void activate(const std::string& id) override { done.push_back("activate " + id); }
    void createAndActivate() override { done.push_back("create"); }
    void rename(const std::string& id, const std::string& name) override { done.push_back("rename " + id + " " + name); }
    void duplicate(const std::string& id, const std::string& name) override { done.push_back("duplicate " + id + " " + name); }
    bool addRows(const std::string& id, const DroppedRows& rows) override {
        done.push_back("rows " + id + " " + std::to_string(rows.rows.size()));
        return true;
    }
    bool addTracks(const std::string& id, const std::vector<DroppedTrack>& tracks) override {
        done.push_back("tracks " + id + " " + tracks[0].location);
        return true;
    }
    bool addPlaces(const std::string& id, const std::vector<std::string>& places) override {
        done.push_back("places " + id + " " + places[0]);
        return true;
    }
    void reorder(const std::vector<std::size_t>& order) override {
        std::string text = "order";
        for (const std::size_t i : order) text += " " + std::to_string(i);
        done.push_back(text);
    }
    void remove(const std::string& id) override { done.push_back("remove " + id); }
    Status createAutoplaylist(const AutoplaylistSpec& spec) override {
        if (spec.query == wrongQuery) return Error{ErrorKind::Failed, 0, "Bad query"};
        done.push_back("auto " + spec.name + "|" + spec.query + "|" + spec.sort);
        return std::monostate{};
    }
    void showProperties(const std::string& id) override { done.push_back("properties " + id); }
    void load() override { done.push_back("load"); }
    void save(const std::string& id) override { done.push_back("save " + id); }
    std::vector<DeletedPlaylist> deleted() override { return bin; }
    void restore(std::uint32_t id) override { done.push_back("restore " + std::to_string(id)); }
};
struct FakePrompts final : Prompts {
    std::vector<Prompt> asked;
    std::function<void(int)> answer;
    void ask(Prompt p, std::function<void(int)> onMain) override { asked.push_back(std::move(p)); answer = std::move(onMain); }
};
}  // namespace
