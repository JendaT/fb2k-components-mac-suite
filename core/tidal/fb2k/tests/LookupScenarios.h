#pragma once
//
//  LookupScenarios.h
//
//  Another component asking for tempo and key: what is asked of TIDAL, what is
//  answered in which order, and what the cache keeps. The text is compared with
//  ../../tests/fixtures/lookup_scenarios.txt, recorded from the Mac code before
//  it came to core.
//

#include "FakeSync.h"
#include "../../../../shared/jl_tidal_api.h"
#include <thread>

JL_COMPONENT_BEGIN(tidal)
namespace lookups {

using player::world;
using syncing::account;
using syncing::executor;
using syncing::inQuotes;
using syncing::line;

/// What each platform's test gives.
struct Rig {
    virtual ~Rig() = default;
    /// foobar2000 has just been started. The cache file stays.
    virtual void restart() = 0;
    virtual void shutdown() = 0;
    virtual jl_tidal_lookup &service() = 0;
    /// The records by key, in the platform's format; nothing: no file.
    virtual void writeCache(const std::optional<Json> &records) = 0;
    virtual std::optional<Json> readCache() = 0;
    /// Something that isn't the format.
    virtual void damageCache() = 0;
    virtual void setWritable(bool isWritable) = 0;
};

inline bool &isSignedIn() {
    static bool is = true;
    return is;
}
inline double unixNow() { return std::chrono::duration<double>(executor()->clock().wall().time_since_epoch()).count(); }

inline std::string factsText(const jl_tidal_track_facts &f) {
    const char *const statuses[] = {"unavailable", "found", "not found"};
    const char *const matches[] = {"", " by id", " by ISRC", " by search"};
    std::string out = std::string(statuses[f.status]) + matches[f.match];
    if (f.bpm != 0) out += ", " + num::fixed(static_cast<double>(f.bpm), 3) + " BPM";
    if (f.key.length() > 0) out += ", " + inQuotes(f.key.c_str());
    if (f.tidal_track_id.length() > 0) out += ", track " + std::string(f.tidal_track_id.c_str());
    return out;
}

/// Who asks.
struct Receiver : jl_tidal_lookup_notify {
    std::string name;
    int cancelsAfter = -1;  // answers
    bool isCancelled = false;
    std::function<void()> onAnswer, onEnd;  // once

    void on_item(const metadb_handle_ptr &item, const jl_tidal_track_facts &facts) override {
        if (!executor()->onMain()) line("!! an answer off the main thread");
        line(name + ": " + item->get_path() + " " + factsText(facts));
        if (cancelsAfter > 0 && --cancelsAfter == 0) isCancelled = true;
        if (onAnswer) std::exchange(onAnswer, nullptr)();
    }
    void on_done() override {
        line(name + ": done");
        if (onEnd) std::exchange(onEnd, nullptr)();
    }
    bool is_cancelled() override { return isCancelled; }
};

using Tags = std::vector<std::pair<std::string, std::string>>;

class Lookups {
public:
    explicit Lookups(Rig &r) : rig(r) {
        executor() = std::make_shared<ManualExecutor>();
        account() = syncing::Account();
        isSignedIn() = true;
        world().stored.clear();
        debugLoggingCacheRef() = true;
        rig.setWritable(true);
        rig.writeCache(std::nullopt);
        rig.restart();
        world().written.clear();
    }

    Rig &rig;

    // MARK: Setting up

    /// A file with tags, and its length.
    std::string file(const std::string &path, double seconds, const Tags &tags) {
        file_info_impl info;
        info.set_length(seconds);
        for (const auto &[name, value] : tags) info.meta_add(name.c_str(), value.c_str());
        world().stored[path] = info;
        return path;
    }
    void answer(const std::string &key, syncing::Answer a) {
        account().instead["GET " + key] = {std::move(a)};
        account().always.insert("GET " + key);
    }
    void track(const std::string &id, const std::string &more) { answer("/v1/tracks/" + id, {.body = trackBody(id, more)}); }
    static std::string trackBody(const std::string &id, const std::string &more) {
        return "{\"id\":" + id + ",\"title\":\"First Light\",\"duration\":200,\"artist\":{\"id\":5,\"name\":\"Ada\"}" + (more.empty() ? "" : "," + more) + "}";
    }
    void isrc(const std::vector<std::string> &ids) {
        std::vector<std::string> all;
        for (const std::string &id : ids) all.push_back("{\"id\":\"" + id + "\",\"type\":\"tracks\"}");
        answer("https://openapi.tidal.com/v2/tracks", {.body = "{\"data\":[" + text::join(all, ",") + "]}"});
    }
    void search(const std::vector<std::string> &tracks) {
        const std::string items = "{\"items\":[" + text::join(tracks, ",") + "]}";
        answer("/v1/search", {.body = "{\"tracks\":" + items + "}"});
        answer("/v1/search/tracks", {.body = items});  // by ISRC
    }
    static Json record(double status, double match, double bpm, const std::string &key, const std::string &id, double time) {
        return Json::object({{"s", Json::number(status)}, {"m", Json::number(match)}, {"b", Json::number(bpm)},
                             {"k", Json::string(key)}, {"id", Json::string(id)}, {"t", Json::number(time)}});
    }

    // MARK: Asking

    service_ptr_t<service_impl_t<Receiver>> ask(const std::string &name, const std::vector<std::string> &paths, int cancelsAfter = -1) {
        const service_ptr_t<service_impl_t<Receiver>> receiver = new service_impl_t<Receiver>();
        receiver->name = name;
        receiver->cancelsAfter = cancelsAfter;
        line("> " + name + " asks for" + syncing::joined(paths));
        rig.service().lookup(handles(paths), receiver);
        line("> asked");
        return receiver;
    }
    void run() {
        executor()->runAll();
        while (!account().waiting.empty()) one();
    }
    /// One answer of TIDAL's.
    void one() {
        executor()->runAll();
        if (account().waiting.empty()) return;
        const syncing::Waiting next = std::move(account().waiting.front());
        account().waiting.pop_front();
        syncing::SyncServer::answer(next);
        executor()->runAll();
    }
    void lookup(const std::vector<std::string> &paths) {
        ask("A", paths);
        run();
    }
    /// Until the client has given up asking again.
    void runPatiently() {
        for (int i = 0; i < 15; ++i) {
            run();
            pass(1);
        }
    }
    void cached(const std::string &path) {
        jl_tidal_track_facts facts;
        const bool is = rig.service().get_cached(player::handleOf(path), facts);
        line("cached " + path + ": " + (is ? factsText(facts) : "no"));
    }
    void pass(double seconds) {
        executor()->advance(Millis(static_cast<std::int64_t>(seconds * 1000)));
        executor()->runAll();
    }
    void say(const std::string &s) { line("> " + s); }
    void theFile() {
        const auto records = rig.readCache();
        if (!records) return line("the file: none");
        line("the file:");
        std::vector<std::string> lines;
        for (const auto &member : *records->asObject()) {
            std::string out = "  " + text::replaceAll(member.key, "\t", "|") + ":";
            for (const char *field : {"s", "m", "b", "k", "id", "t"}) {
                const Json *value = member.value.find(field);
                const auto number = value ? value->asDouble() : std::nullopt;
                const std::string *words = value ? value->asString() : nullptr;
                out += std::string(" ") + field + " " + (number ? num::fixed(*number, field[0] == 'b' ? 4 : 0) : words ? inQuotes(*words) : "-");
            }
            lines.push_back(out);
        }
        std::ranges::sort(lines);
        for (const std::string &l : lines) line(l);
    }

    static metadb_handle_list handles(const std::vector<std::string> &paths) {
        metadb_handle_list out;
        for (const std::string &path : paths) out.add_item(player::handleOf(path));
        return out;
    }
};

struct Scenario {
    const char *name;
    void (*run)(Lookups &s);
};

/// Before the SDK starts.
inline void beginLookups() {
    player::Program &p = player::program();
    p.add(main_thread_callback_manager::class_guid, new service_impl_t<syncing::MainThread>());
    p.add(metadb::class_guid, new service_impl_t<player::Library>());
    p.add(filesystem::class_guid, new service_impl_t<player::Network>());
    p.add(fb2k::configStore::class_guid, new service_impl_t<player::Settings>());
    setLogBackend([](LogLevel level, const char *message) {
        std::string s = message;
        if (s.starts_with("[Tidal] ")) s.erase(0, 8);
        if (!s.starts_with("Lookup ")) return;
        if (s.starts_with("Lookup cache not saved: ")) s = "Lookup cache not saved: WHY";
        line(std::string("log ") + (level == LogLevel::Error ? "E " : "") + s);
    });
}
inline std::string outcome(Rig &rig, const Scenario &scenario) {
    Lookups lookups(rig);
    scenario.run(lookups);
    lookups.run();
    rig.setWritable(true);
    return world().written;
}

/// Tags that are no UTF-8. Beside the recording: it was made without them.
inline std::string damagedTags(Rig &rig) {
    Lookups s(rig);
    s.search({s.trackBody("7", R"("bpm":128)")});
    const std::string damaged = "\xE9t\xE9";
    s.lookup({s.file("/title.flac", 200, {{"ARTIST", "Ada"}, {"TITLE", damaged}}), s.file("/artist.flac", 200, {{"ARTIST", damaged}, {"TITLE", "First Light"}}),
              s.file("/isrc.flac", 200, {{"ISRC", damaged}})});
    s.lookup({s.file("/second.flac", 200, {{"ARTIST", damaged}, {"ARTIST", "Ada"}, {"TITLE", "\xEF\xBB\xBF" "First Light"}})});
    return world().written;
}
inline constexpr const char *kDamagedTags = R"(  > A asks for /title.flac /artist.flac /isrc.flac
  > asked
  A: /title.flac not found
  A: /artist.flac not found
  A: /isrc.flac not found
  A: done
  > A asks for /second.flac
  > asked
  GET /v1/search?query=Ada%20First%20Light&types=TRACKS&limit=10&offset=0
  < 200 GET /v1/search
  log Lookup search:ada	first light	200: found via search, bpm 128.0, key ''
  A: /second.flac found by search, 128.000 BPM, track 7
  A: done
)";

inline const std::vector<Scenario> &scenarios() {
    static const std::vector<Scenario> all = {
        {"tracks of TIDAL's",
         [](Lookups &s) {
             s.track("1", R"("bpm":123.456,"key":"FSharp","keyScale":"MINOR")");
             s.track("2", "");
             s.track("3", R"("bpm":90,"key":"D","keyScale":"DORIAN")");
             s.lookup({"tidal://track/1", "tidal://track/2", "https://tidal.com/browse/track/3?u"});
             s.cached("tidal://track/1");
             s.cached("tidal://track/2");
             s.cached("tidal://track/9");
             s.cached("tidal://album/1");
             s.pass(10);
             s.theFile();
         }},
        {"tracks that TIDAL doesn't give",
         [](Lookups &s) {
             s.answer("/v1/tracks/1", {.status = 404});
             s.answer("/v1/tracks/2", {.networkError = "offline"});
             s.answer("/v1/tracks/3", {.status = 403});
             s.answer("/v1/tracks/4", {.body = "{}"});
             s.answer("/v1/tracks/5", {.body = "no JSON"});
             s.lookup({"tidal://track/1", "tidal://track/2", "tidal://track/3", "tidal://track/4", "tidal://track/5"});
             s.runPatiently();
             s.theFile();
         }},
        {"a file with an ISRC",
         [](Lookups &s) {
             s.isrc({"7", "8"});
             s.track("7", R"("bpm":128,"key":"Eb","keyScale":"MAJOR")");
             s.lookup({s.file("/a.flac", 200, {{"ISRC", "qz-ab1-24-00001"}}), s.file("/b.flac", 100, {{"ISRC", "QZAB12400001"}, {"ARTIST", "Somebody"}, {"TITLE", "Else"}})});
             s.cached("/b.flac");
             s.pass(10);
             s.theFile();
         }},
        {"an ISRC that TIDAL doesn't have",
         [](Lookups &s) {
             s.isrc({});
             s.search({s.trackBody("7", R"("bpm":128)")});
             s.lookup({s.file("/a.flac", 201, {{"ISRC", "QZAB12400001"}, {"ARTIST", "Ada"}, {"TITLE", "First Light"}}), s.file("/b.flac", 200, {{"ISRC", "QZAB12400002"}})});
         }},
        {"an ISRC while TIDAL refuses",
         [](Lookups &s) {
             s.answer("https://openapi.tidal.com/v2/tracks", {.status = 403});
             s.search({s.trackBody("7", R"("bpm":128,"isrc":"QZAB12400001")")});
             s.lookup({s.file("/a.flac", 200, {{"ISRC", "QZAB12400001"}})});
             s.answer("/v1/search/tracks", {.networkError = "offline"});
             s.lookup({s.file("/b.flac", 200, {{"ISRC", "QZAB12400002"}})});
             s.runPatiently();
         }},
        {"an ISRC that is none",
         [](Lookups &s) {
             s.search({s.trackBody("7", R"("bpm":128)")});
             s.lookup({s.file("/a.flac", 200, {{"ISRC", "nonsense"}, {"ARTIST", "Ada"}, {"TITLE", "First Light"}})});
         }},
        {"files found by search",
         [](Lookups &s) {
             s.search({s.trackBody("6", R"("bpm":1,"version":"Live")"), s.trackBody("7", R"("bpm":128,"key":"C","keyScale":"MAJOR")")});
             s.lookup({s.file("/a.flac", 201.9, {{"ARTIST", "Ada & Béla"}, {"ARTIST", "Cyril"}, {"TITLE", "First Light (Original Mix) [Remastered]"}}),
                       s.file("/b.flac", 202.1, {{"ARTIST", "Ada"}, {"TITLE", "First Light"}}),
                       s.file("/c.flac", 200, {{"ARTIST", "ÁDA"}, {"TITLE", "first light"}}),
                       s.file("/d.flac", 200, {{"ARTIST", "Nobody"}, {"TITLE", "First Light"}})});
             s.pass(10);
             s.theFile();
         }},
        {"a search result without tempo and key",
         [](Lookups &s) {
             s.search({s.trackBody("7", "")});
             s.track("7", R"("bpm":99.5)");
             s.lookup({s.file("/a.flac", 200, {{"ARTIST", "Ada"}, {"TITLE", "First Light"}})});
             s.answer("/v1/tracks/7", {.status = 404});
             s.lookup({s.file("/b.flac", 201, {{"ARTIST", "Ada"}, {"TITLE", "First Light"}})});
             s.track("7", "");
             s.lookup({s.file("/c.flac", 199, {{"ARTIST", "Ada"}, {"TITLE", "First Light"}})});
         }},
        {"a search that fails, and one without results",
         [](Lookups &s) {
             s.answer("/v1/search", {.networkError = "offline"});
             s.lookup({s.file("/a.flac", 200, {{"ARTIST", "Ada"}, {"TITLE", "First Light"}})});
             s.runPatiently();
             s.cached("/a.flac");
             s.search({});
             s.lookup({"/a.flac"});
             s.cached("/a.flac");
         }},
        {"files with nothing to go by",
         [](Lookups &s) {
             s.lookup({"/not-read.flac", s.file("/no-tags.flac", 200, {}), s.file("/no-artist.flac", 200, {{"TITLE", "First Light"}}),
                       s.file("/no-title.flac", 200, {{"ARTIST", "Ada"}}), s.file("/no-length.flac", 0, {{"ARTIST", "Ada"}, {"TITLE", "First Light"}}),
                       s.file("/empty.flac", 200, {{"ARTIST", ""}, {"TITLE", ""}, {"ISRC", ""}})});
             s.cached("/no-tags.flac");
             s.pass(10);
             s.theFile();
         }},
        {"nothing to look up", [](Lookups &s) { s.lookup({}); }},
        {"known ones first",
         [](Lookups &s) {
             s.track("1", R"("bpm":100)");
             s.track("2", R"("bpm":110)");
             s.track("3", R"("bpm":120)");
             s.lookup({"tidal://track/2"});
             s.lookup({"tidal://track/1", "tidal://track/2", "tidal://track/3", "tidal://track/1"});
         }},
        {"two who ask",
         [](Lookups &s) {
             s.track("1", R"("bpm":100)");
             s.track("2", R"("bpm":110)");
             s.track("3", R"("bpm":120)");
             s.ask("A", {"tidal://track/1", "tidal://track/2"});
             s.ask("B", {"tidal://track/2", "tidal://track/3"});
             s.run();
         }},
        {"one cancels",
         [](Lookups &s) {
             for (const char *id : {"1", "2", "3"}) s.track(id, R"("bpm":100)");
             s.ask("A", {"tidal://track/1", "tidal://track/2", "tidal://track/3"}, 1);
             s.ask("B", {"tidal://track/3"});
             s.run();
             s.say("before it starts");
             s.ask("C", {"tidal://track/1", "tidal://track/2"})->isCancelled = true;
             s.run();
             s.say("while it is asked for");
             s.track("4", R"("bpm":104)");
             const auto last = s.ask("D", {"tidal://track/4", "tidal://track/5"});
             executor()->runAll();
             last->isCancelled = true;
             s.run();
             s.cached("tidal://track/4");
         }},
        {"asking again from an answer",
         [](Lookups &s) {
             for (const char *id : {"1", "2", "3"}) s.track(id, R"("bpm":100)");
             const auto first = s.ask("A", {"tidal://track/1", "tidal://track/2"});
             first->onAnswer = [&s] { s.ask("B", {"tidal://track/1", "tidal://track/3"}); };
             first->onEnd = [&s] { s.ask("C", {"tidal://track/1"}); };
             s.run();
         }},
        {"signed out",
         [](Lookups &s) {
             s.track("1", R"("bpm":100)");
             s.lookup({"tidal://track/1"});
             isSignedIn() = false;
             s.lookup({"tidal://track/1", "tidal://track/2", "/not-read.flac"});
             isSignedIn() = true;
             s.track("2", R"("bpm":101)");
             s.lookup({"tidal://track/2"});
         }},
        {"asked for on another thread",
         [](Lookups &s) {
             s.track("1", R"("bpm":100)");
             const service_ptr_t<service_impl_t<Receiver>> receiver = new service_impl_t<Receiver>();
             receiver->name = "T";
             std::thread([&] {
                 s.rig.service().lookup(Lookups::handles({"tidal://track/1"}), receiver);
             }).join();
             s.say("asked");
             s.run();
         }},
        {"the cache over a restart",
         [](Lookups &s) {
             s.track("1", R"("bpm":123.456,"key":"A","keyScale":"MINOR")");
             s.answer("/v1/tracks/2", {.status = 404});
             s.lookup({"tidal://track/1", "tidal://track/2"});
             s.pass(9.9);
             s.theFile();
             s.pass(0.1);
             s.theFile();
             s.track("3", "");
             s.lookup({"tidal://track/3"});
             s.pass(5);
             s.say("quit");
             s.rig.shutdown();
             s.theFile();
             s.rig.restart();
             s.lookup({"tidal://track/1", "tidal://track/2", "tidal://track/3"});
             s.say("quit, nothing new");
             s.rig.writeCache(std::nullopt);
             s.rig.shutdown();
             s.theFile();
         }},
        {"old answers",
         [](Lookups &s) {
             const double day = 86400, now = unixNow();
             s.rig.writeCache(Json::object({{"id:1", Lookups::record(1, 1, 120.5, "C", "1", now - 1000 * day)},
                                            {"id:2", Lookups::record(2, 0, 0, "", "", now - 29.9 * day)},
                                            {"id:3", Lookups::record(2, 0, 0, "", "", now - 30.1 * day)},
                                            {"isrc:QZAB12400001", Lookups::record(1, 2, 99.75, "F#m", "5", now)}}));
             s.rig.restart();
             for (const char *id : {"1", "2", "3"}) s.cached(std::string("tidal://track/") + id);
             s.cached(s.file("/a.flac", 1, {{"ISRC", "QZAB12400001"}}));
             s.track("3", R"("bpm":130)");
             s.lookup({"tidal://track/2", "tidal://track/3"});
             s.pass(0.2 * day);
             s.cached("tidal://track/2");
             s.theFile();
             s.answer("/v1/tracks/2", {.status = 404});
             s.lookup({"tidal://track/2"});
             s.pass(10);
             s.theFile();
         }},
        {"records that are none",
         [](Lookups &s) {
             const double now = unixNow();
             s.rig.writeCache(Json::object({{"id:1", Json::string("no record")},
                                            {"id:2", Lookups::record(0, 0, 0, "", "", now)},
                                            {"id:3", Lookups::record(3, 1, 100, "", "3", now)},
                                            {"id:4", Json::object({{"s", Json::number(1)}})},
                                            {"id:5", Json::object({{"s", Json::number(2)}})},
                                            {"id:6", Json::object({{"s", Json::number(1)}, {"k", Json::number(5)}, {"id", Json::number(6)}, {"b", Json::number(80)}})}}));
             s.rig.restart();
             for (const char *id : {"1", "2", "3", "4", "5", "6"}) s.cached(std::string("tidal://track/") + id);
         }},
        {"a file that can't be read",
         [](Lookups &s) {
             s.rig.damageCache();
             s.rig.restart();
             s.track("1", R"("bpm":100)");
             s.cached("tidal://track/1");
             s.lookup({"tidal://track/1"});
             s.pass(10);
             s.theFile();
         }},
        {"a file that can't be written",
         [](Lookups &s) {
             s.track("1", R"("bpm":100)");
             s.track("2", R"("bpm":101)");
             s.lookup({"tidal://track/1"});
             s.rig.setWritable(false);
             s.pass(10);
             s.rig.setWritable(true);
             s.pass(100);
             s.theFile();
             s.lookup({"tidal://track/2"});
             s.pass(10);
             s.theFile();
         }},
        {"quit while TIDAL is asked",
         [](Lookups &s) {
             s.track("1", R"("bpm":100)");
             s.track("2", R"("bpm":100)");
             s.lookup({"tidal://track/1"});
             s.ask("A", {"tidal://track/2", "tidal://track/1"});
             executor()->runAll();
             s.say("quit");
             s.rig.shutdown();
             s.run();
             s.ask("B", {"tidal://track/1"});
             s.run();
             s.cached("tidal://track/1");
             s.cached("tidal://track/2");
             s.pass(20);
             s.theFile();
         }},
        {"quit before the known ones are answered",
         [](Lookups &s) {
             s.track("1", R"("bpm":100)");
             s.lookup({"tidal://track/1"});
             s.ask("A", {"tidal://track/1"});
             s.say("quit");
             s.rig.shutdown();
             s.run();
         }},
    };
    return all;
}

}
JL_COMPONENT_END
