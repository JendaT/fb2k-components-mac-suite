#pragma once
#include "biography/ArtistPages.h"
#include "FakeServices.h"
#include "Recorded.h"
#include "TemporaryFile.h"

struct FakeReachability final : jl::Reachability {
    bool on = true;
    std::map<int, std::shared_ptr<jl::Task>> watchers;
    int last = 0;
    bool online() const override { return on; }
    jl::TimerToken onChange(jl::Task t) override {
        watchers[++last] = std::make_shared<jl::Task>(std::move(t));
        return jl::TimerToken([this, id = last] { watchers.erase(id); });
    }
    void set(bool now) { on = now; const auto all = watchers; for (const auto& [id, t] : all) (*t)(); }
};

// The services, a database of its own and what asks them.
struct PagesWorld {
    std::shared_ptr<jl::ManualClock> clock = std::make_shared<jl::ManualClock>();
    std::shared_ptr<jl::ManualExecutor> executor = std::make_shared<jl::ManualExecutor>(clock);
    std::shared_ptr<FakeReachability> network = std::make_shared<FakeReachability>();
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    FakeServices services;
    TemporaryFile file;
    std::shared_ptr<jl::biography::ArtistSources> sources = std::make_shared<jl::biography::ArtistSources>(services.http, *executor, clock, log, jl::biography::ServiceKeys{});
    std::shared_ptr<jl::biography::ArtistStore> store;
    std::unique_ptr<jl::SettingsStore> settings = jl::makeMemorySettings();
    std::shared_ptr<jl::biography::ArtistChoices> choices = std::make_shared<jl::biography::ArtistChoices>(*settings);

    explicit PagesWorld(const std::string& database = {}) : file(database.empty() ? TemporaryFile() : TemporaryFile(database)) {
        store = std::make_shared<jl::biography::ArtistStore>(file.path, *executor, clock, log);
        services.says("audiodb", R"({"artists": null})");          // the others answer 404 without a reply, which means that they have nothing
        services.says("deezer", R"({"data": []})");
    }
    std::shared_ptr<jl::biography::ArtistPages> makePages(jl::biography::Rules rules = {}) {
        return std::make_shared<jl::biography::ArtistPages>(sources, store, choices, network, executor, clock, log, rules);
    }
    // Time passes, in tenths of a second.
    void pass(int ms) {
        for (int i = 0; i <= ms; i += 100) { executor->runAll(); services.http->deliverAll(); executor->runAll(); if (i < ms) executor->advance(jl::Millis(100)); }
        executor->runAll();
    }
    // Each of these IDs an artist of this name, for a search at MusicBrainz.
    void namesakes(const std::string& name, std::initializer_list<std::string> ids) {
        std::string all;
        for (const std::string& id : ids) all += (all.empty() ? "" : ", ") + (R"({"id": ")" + id) + R"(", "name": ")" + name + R"(", "score": 90})";
        services.says("id", R"({"artists": [)" + all + "]}");
    }
    void lastFm(const std::string& name, const std::string& text) {
        services.says("lastfm", R"({"artist": {"name": ")" + name + R"(", "tags": {"tag": [{"name": "ambient"}]}, "bio": {"content": ")" + text + R"("}}})");
    }
    void deezer(const std::string& name) { services.says("deezer", R"({"data": [{"name": ")" + name + R"(", "picture_xl": "http://d"}]})"); }
    void fanartTv() { services.says("fanarttv", R"({"artistbackground": [{"id": "1", "url": "http://f", "likes": "3"}, {"id": "2", "url": "http://g", "likes": "1"}]})"); }
    void links(const std::string& more = {}) {
        services.says("links", R"({"relations": [{"type": "wikidata", "url": {"resource": "https://www.wikidata.org/wiki/Q1"}})" + more + "]}");
    }
    static std::string article(const std::string& text) {
        return R"({"query": {"pages": [{"extract": ")" + text + R"(", "fullurl": "https://w", "pageprops": {"wikibase_item": "Q1"}}]}})";
    }
    void wikipedia(const std::string& text) {
        links();
        services.says("wikidata", R"({"entities": {"Q1": {"sitelinks": {"enwiki": {"title": "It"}}}}})");
        services.says("wikipedia", article(text));
    }
    void allFail() { for (const char* name : {"lastfm", "id", "links", "wikidata", "wikipedia", "commons", "fanarttv", "audiodb", "deezer"}) services.fails(name); }
    // How often each was asked, in alphabetical order: "deezer fanarttv id*2".
    std::string asked() const {
        std::map<std::string, int> counts;
        for (std::size_t i = seen; i < services.http->requests().size(); ++i) ++counts[FakeServices::nameOf(services.http->requests()[i])];
        std::string out;
        for (const auto& [name, n] : counts) out += (out.empty() ? "" : " ") + name + (n > 1 ? "*" + std::to_string(n) : "");
        return out;
    }
    void forgetAsked() { seen = services.http->requests().size(); }
    std::size_t seen = 0;
};
