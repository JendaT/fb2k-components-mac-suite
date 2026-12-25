//
//  SyncRunnerTests.cpp
//
//  What fb2k/tests/SyncScenarios.h, which runs on the SDK, doesn't have: a
//  start without a session, a host that imports during the call, and playlists
//  of the user's that have the name of a synced one.
//

#include "ClientHarness.h"
#include "common/tests/Check.h"
#include "tidal/SyncRunner.h"

using namespace jl;
using namespace jl::tidal;

namespace {

/// Playlists in memory. Imports land at once, inside the call.
struct FakePlaylists final : PlaylistHost {
    struct List { std::string name; std::vector<std::string> ids; bool isLocked = false; std::optional<std::string> guid = {}; };
    std::vector<List> lists;
    int removals = 0;
    bool createsNothing = false;

    std::vector<LocalPlaylist> playlists() override {
        std::vector<LocalPlaylist> out;
        for (std::size_t i = 0; i < lists.size(); ++i) out.push_back({.index = i, .guid = lists[i].guid, .name = lists[i].name, .itemCount = static_cast<std::int64_t>(lists[i].ids.size())});
        return out;
    }
    std::vector<PlaylistRow> rows(std::size_t index) override {
        std::vector<PlaylistRow> out;
        for (const std::string &id : lists.at(index).ids) out.push_back({.path = "tidal://track/" + id});
        return out;
    }
    std::size_t rowCount(std::size_t index) override { return lists.at(index).ids.size(); }
    std::string name(std::size_t index) override { return lists.at(index).name; }
    std::optional<std::string> guid(std::size_t index) override { return lists.at(index).guid; }
    std::optional<std::size_t> findGuid(const std::string &guid) override {
        for (std::size_t i = 0; i < lists.size(); ++i) {
            if (lists[i].guid == guid) return i;
        }
        return std::nullopt;
    }
    std::optional<std::size_t> findName(std::string_view name, std::optional<std::size_t> except) override {
        for (std::size_t i = 0; i < lists.size(); ++i) {
            if (i != except && lists[i].name == name) return i;
        }
        return std::nullopt;
    }
    std::optional<std::size_t> create(const std::string &name) override {
        if (createsNothing) return std::nullopt;
        lists.push_back({name, {}});
        return lists.size() - 1;
    }
    bool remove(std::size_t index) override { ++removals; lists.erase(lists.begin() + static_cast<std::ptrdiff_t>(index)); return true; }
    bool rename(std::size_t index, const std::string &name) override { lists.at(index).name = name; return true; }
    void lock(std::size_t index) override { lists.at(index).isLocked = true; }
    void import(std::size_t index, const std::vector<std::string> &ids, std::optional<TextMap> replacing, Imported done) override {
        if (replacing) lists.at(index).ids.clear();
        for (const std::string &id : ids) lists.at(index).ids.push_back(id);
        done(true);
    }
};

struct Setup {
    ClientHarness h;
    std::shared_ptr<FakePlaylists> host = std::make_shared<FakePlaylists>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(nullptr, path::Style::Posix);
    std::vector<std::string> said;
    std::function<void()> whileAsked;
    int made = 0;
    SyncRunner runner{{.executor = h.executor,
                       .hasSession = [this] { return h.api.session() != nullptr; },
                       .sync = [this, sync = std::shared_ptr<PlaylistSync>()]() mutable {
                           if (!sync) {
                               ++made;
                               sync = std::make_shared<PlaylistSync>(PlaylistSyncDeps{
                                   h.api, h.executor, host,
                                   jsonSyncMapFile("/map", files, std::shared_ptr<Clock>(h.executor, &h.executor->clock()), std::make_shared<FixedCalendar>()),
                                   [](const ListOf<Track> &) {}});
                           }
                           return sync;
                       },
                       .confirm = [this](std::string_view title, const std::string &text) {
                           said.push_back("? " + std::string(title) + ": " + text);
                           if (whileAsked) std::exchange(whileAsked, nullptr)();
                           return true;
                       },
                       .showMessage = [this](std::string_view, const std::string &text) { said.push_back(text); }}};
};

}

TEST(signedOut) {
    Setup s;
    s.h.api.setSession(std::nullopt);
    CHECK(!s.runner.canStart());
    CHECK_EQ(s.runner.start(SyncDirection::Pull, nullptr).value_or(""), "Not signed in - configure in Preferences");
    CHECK(!s.runner.isRunning());
    CHECK_EQ(s.made, 0);
}

TEST(aPullWhoseImportsLandAtOnce) {
    Setup s;
    s.h.http->setAnswer([](const HttpRequest &request) {
        const auto has = [&](std::string_view part) { return request.url.find(part) != std::string::npos; };
        if (has("/playlists/u1/tracks")) return FakeHttp::text(200, R"({"totalNumberOfItems":2,"items":[{"item":{"id":5,"title":"E"}},{"item":{"id":6,"title":"F"}}]})");
        if (has("folders")) return FakeHttp::text(200, R"({"items":[],"totalNumberOfItems":0})");
        if (has("playlists") && !has("favorites")) return FakeHttp::text(200, R"({"totalNumberOfItems":1,"items":[{"uuid":"u1","title":"One","numberOfTracks":2}]})");
        return FakeHttp::text(200, R"({"totalNumberOfItems":0,"items":[]})");
    });
    s.whileAsked = [&s] { CHECK_EQ(s.runner.start(SyncDirection::Push, nullptr).value_or(""), "A sync is already running"); };
    CHECK(!s.runner.start(SyncDirection::Pull, nullptr));
    CHECK(s.runner.isRunning() && !s.runner.canStart());
    s.h.answerAll();
    CHECK(!s.runner.isRunning());
    const auto made = s.host->findName("TIDAL » One", {});
    CHECK(made.has_value());
    if (!made) return;
    CHECK((s.host->lists[*made].ids == std::vector<std::string>{"5", "6"}));
    CHECK(s.host->lists[*made].isLocked);
    CHECK_EQ(s.said.size(), 2u);
    CHECK_EQ(s.said.back(), "Pull complete: 2 new");
    CHECK_EQ(s.made, 1);
}

TEST(anotherPlaylistWithTheNameStays) {
    const std::string kSynced = "11111111-1111-1111-1111-111111111111", kOther = "22222222-2222-2222-2222-222222222222";
    Setup s;
    SyncMap map;
    map.setName("TIDAL » Gone", kSynced, "u9");
    map.takeUserId("1");
    s.files->addFile("/map", writeJson(map.stored()));
    s.host->lists = {{"TIDAL » Gone", {"5"}, true, kSynced}};
    s.h.http->setAnswer([](const HttpRequest &) { return FakeHttp::text(200, R"({"totalNumberOfItems":0,"items":[]})"); });
    // The user removes the synced one and makes another with its name.
    s.whileAsked = [&] { s.host->lists = {{"TIDAL » Gone", {"8", "9"}, false, kOther}}; };
    CHECK(!s.runner.start(SyncDirection::Pull, nullptr));
    s.h.answerAll();
    CHECK(!s.runner.isRunning());
    CHECK(!s.said.empty() && s.said.front().find("Remove: TIDAL » Gone") != std::string::npos);
    CHECK_EQ(s.host->removals, 0);
    CHECK(s.host->findGuid(kOther).has_value());
}

TEST(anAlbumWithoutItsPlaylistLeavesTheUsersAlone) {
    const std::string kUsers = "33333333-3333-3333-3333-333333333333", kName = "TIDAL » Favorite Albums » Doors";
    Setup s;
    s.host->createsNothing = true;
    int asked = 0;
    s.h.http->setAnswer([&asked](const HttpRequest &request) {
        const auto has = [&](std::string_view part) { return request.url.find(part) != std::string::npos; };
        if (has("/albums/73/tracks")) {
            ++asked;
            return FakeHttp::text(200, R"({"totalNumberOfItems":1,"items":[{"id":5,"title":"E"}]})");
        }
        if (has("/favorites/albums")) return FakeHttp::text(200, R"({"totalNumberOfItems":1,"items":[{"item":{"id":73,"title":"Doors","numberOfTracks":1}}]})");
        return FakeHttp::text(200, R"({"totalNumberOfItems":0,"items":[]})");
    });
    // The user makes an empty playlist with the album's name during the preview.
    s.whileAsked = [&] { s.host->lists = {{kName, {}, false, kUsers}}; };
    CHECK(!s.runner.start(SyncDirection::Pull, nullptr));
    s.h.answerAll();
    CHECK(!s.runner.isRunning());
    CHECK_EQ(asked, 1);
    CHECK_EQ(s.host->lists.size(), 1u);
    CHECK_EQ(s.host->rowCount(0), 0u);
    CHECK_EQ(s.said.size(), 2u);
    CHECK_EQ(s.said.back(), "Sync error: 1 playlist import(s) or move(s) failed");
}
