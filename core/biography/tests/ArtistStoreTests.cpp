#define _CRT_SECURE_NO_WARNINGS                                    // getenv
#include "biography/ArtistStore.h"
#include "common/tests/Fakes.h"
#include "Recorded.h"
#include "TemporaryFile.h"
using namespace jl;
using namespace jl::biography;
using enum BiographySource;

namespace {
struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    ManualExecutor executor{clock};
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    std::unique_ptr<ArtistStore> open(const std::string& path, std::int64_t maxBytes = kMaxDatabaseBytes) {
        return std::make_unique<ArtistStore>(path, executor, clock, log, maxBytes);
    }
    Fact object(const std::string& text) const { Json value = Json::object(); value.set("text", Json::string(text)); return {true, value, clock->wall()}; }
    Fact none() const { return {false, {}, clock->wall()}; }
};

std::vector<std::string> rows(const std::string& path, std::string_view sql, int columns) {
    std::vector<std::string> out;
    const auto db = Database::open(path, Database::Mode::ReadOnly);
    CHECK(db);
    if (!db) return out;
    const auto statement = db.value()->prepare(sql);
    CHECK(statement);
    if (!statement) return out;
    for (auto row = statement.value()->step(); row && row.value(); row = statement.value()->step()) {
        std::string one;
        for (int i = 0; i < columns; ++i) one += statement.value()->isNull(i) ? "null|" : statement.value()->text(i) + "|";
        out.push_back(one);
    }
    return out;
}
std::int64_t count(const std::string& path, const std::string& from) {
    const auto found = rows(path, "SELECT count(*) FROM " + from, 1);
    return found.empty() ? -1 : std::stoll(found[0]);
}
void execute(const std::string& path, std::string_view sql) {
    const auto db = Database::open(path, Database::Mode::ReadWrite);
    CHECK(db && db.value()->execute(sql));
}

// "source kind language: value" for each.
std::string shown(ArtistStore& store, const std::string& artist) {
    std::string out;
    for (const auto& [key, fact] : store.facts(artist)) {
        CHECK_EQ(key.artist, artist);
        out += (out.empty() ? "" : "; ") + std::to_string(static_cast<int>(key.source)) + " " + std::to_string(static_cast<int>(key.kind)) + " " + key.language + ": "
            + (fact.found ? fact.value.stringOr("text") : "none");
    }
    return out;
}
const std::string kRecorded = JL_FIXTURES "/biography.db";
const std::string kOldRows = "SELECT artist_name, display_name, mbid, biography, biography_summary, biography_source, language, image_url, image_source, image_type,"
                             " tags, similar_artists, genre, country, listeners, playcount, cached_at, last_accessed FROM artists ORDER BY artist_name";
void addOld(const std::string& path, const std::string& name, int source, WallTime at) {
    execute(path, "INSERT INTO artists (artist_name, display_name, biography, biography_summary, biography_source, tags, similar_artists, image_url, listeners, cached_at, last_accessed)"
                  " VALUES ('" + name + "', '" + name + "', 'Text.', 'Short.', " + std::to_string(source) + ", '[\"slow\"]', '[{\"name\": \"S\"}]', 'http://l', 5, "
                  + std::to_string(static_cast<std::int64_t>(unixSeconds(at))) + ", 0)");
}
}

TEST(keys) {
    ArtistIdentity who{.name = "Björk", .mbid = {}};
    CHECK_EQ(who.key(), artistKey("BJORK"));
    CHECK(who.key().starts_with("name:"));
    who.mbid = "0A1B2C3D-1111-2222-3333-444455556666";
    CHECK_EQ(who.key(), "0a1b2c3d-1111-2222-3333-444455556666");
    who.mbid = "";
    CHECK_EQ(who.key(), artistKey("Björk"));
}

TEST(a_database_of_version_1_1_0) {
    const TemporaryFile file(kRecorded);
    const auto before = rows(file.path, kOldRows, 18);
    CHECK(before.size() >= 4);
    World w;
    for (int opened = 0; opened < 2; ++opened) {
        const auto store = w.open(file.path);
        CHECK(rows(file.path, kOldRows, 18) == before);
        CHECK_EQ(count(file.path, "sqlite_master WHERE type = 'table' AND name IN ('artists', 'facts', 'identities')"), 3);
        CHECK_EQ(shown(*store, "a"), opened == 0 ? "" : "2 0 en: Kept.");
        store->keep({"a", Wikipedia, FactKind::Text, "en"}, w.object("Kept."));
    }
    CHECK_EQ(rows(file.path, kOldRows, 18).size(), before.size());
    CHECK(w.log->all.empty());
}

TEST(old_biographies_are_read) {
    const TemporaryFile file(kRecorded);
    World w;
    w.clock->setWall(fromUnixSeconds(1600000100));                 // soon after they were kept: later Last.fm's are at an end
    const auto store = w.open(file.path);
    int read = 0;
    for (const Json& s : recorded("stored.json")) {
        const auto b = store->oldBiography(s.stringOr("ask", s.stringOr("artist")));
        Json got;
        Json expected = *s.find("out");
        expected.erase("stale");                                   // on record it depends on the day of recording
        if (b) {
            ++read;
            got = described(*b);
            got.set("fromCache", Json::boolean(b->fromCache));
            got.set("fetchedAt", Json::number(unixSeconds(b->fetchedAt)));
        } else {
            got = Json::object();
        }
        same(got, expected, s.stringOr("artist"), __LINE__);
    }
    CHECK(read >= 4);
    CHECK(!store->oldBiography("never stored"));
}

TEST(found_none_and_never_asked) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    CHECK(store->facts("a").empty());
    store->keep({"a", LastFm, FactKind::Text}, w.none());
    store->keep({"a", Wikipedia, FactKind::Text, "en"}, w.object("English."));
    store->keep({"a", Wikipedia, FactKind::Text, "cs"}, w.object("Czech."));
    store->keep({"a", AudioDb, FactKind::Images}, w.object("i"));
    store->keep({"b", AudioDb, FactKind::Images}, w.object("other"));
    CHECK_EQ(shown(*store, "a"), "1 0 : none; 2 0 cs: Czech.; 2 0 en: English.; 3 1 : i");
    const WallTime first = w.clock->wall();
    w.clock->advance(std::chrono::hours(5));
    store->keep({"a", LastFm, FactKind::Text}, w.object("Now there is one."));
    const auto facts = store->facts("a");
    CHECK_EQ(facts.size(), 4);
    CHECK(facts[0].second.checkedAt == w.clock->wall() && facts[1].second.checkedAt == first);
    CHECK_EQ(facts[0].second.value.stringOr("text"), "Now there is one.");
}

TEST(identities) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    ArtistIdentity one{.name = "James Murray", .mbid = "0a1b2c3d-1111-2222-3333-444455556666", .certainty = Certainty::Guess,
                       .namesakes = {{"0a1b2c3d-1111-2222-3333-444455556666", "James Murray", "ambient", 100}, {"x", "James \"M\"", "", 85}},
                       .shared = ArtistIdentity::Shared::Yes, .foundAt = w.clock->wall()};
    ArtistIdentity album = one;
    album.certainty = Certainty::Release;
    album.mbid.reset();
    store->keepIdentity("jamesmurray", "", one);
    store->keepIdentity("jamesmurray", "floods", album);
    CHECK(store->identity("jamesmurray", "") == one);
    CHECK(store->identity("jamesmurray", "floods") == album);
    CHECK(!store->identity("jamesmurray", "other") && !store->identity("other", ""));
    CHECK(store->facts("jamesmurray").empty());

    for (const char* damaged : {"no JSON", "[]", R"({"name": "a"})", R"({"name": "a", "certainty": 9, "shared": 0})", R"({"certainty": 1, "shared": 0})"}) {
        execute(file.path, "UPDATE identities SET value = '" + std::string(damaged) + "' WHERE album_key = ''");
        CHECK(!store->identity("jamesmurray", ""));
    }
}

TEST(damaged_values_were_never_asked_for) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    store->keep({"a", Wikipedia, FactKind::Text, "en"}, w.object("x"));
    store->keep({"a", AudioDb, FactKind::Images}, w.object("y"));
    CHECK_EQ(store->facts("a").size(), 2);
    execute(file.path, "UPDATE facts SET value = '{\"text' WHERE source = 2");
    CHECK_EQ(shown(*store, "a"), "3 1 : y");
}

TEST(last_fm_ends_after_30_days) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    const WallTime now = w.clock->wall(), young = now - std::chrono::hours(29 * 24), old = now - std::chrono::hours(31 * 24);
    const auto at = [&](WallTime t) { Fact f = w.object("x"); f.checkedAt = t; return f; };
    store->keep({"young", LastFm, FactKind::Text}, at(young));
    store->keep({"old", LastFm, FactKind::Text}, at(old));
    store->keep({"old", Wikipedia, FactKind::Text, "en"}, at(old));
    for (const auto& [name, source, time] : {std::tuple("young", 1, young), std::tuple("old", 1, old), std::tuple("old wiki", 2, old), std::tuple("young wiki", 2, young)})
        addOld(file.path, name, source, time);

    // Not given out, although nothing is deleted yet.
    CHECK_EQ(shown(*store, "young"), "1 0 : x");
    CHECK_EQ(shown(*store, "old"), "2 0 en: x");
    CHECK(store->oldBiography("Young") && !store->oldBiography("Old"));
    const auto wiki = store->oldBiography("old wiki");
    CHECK(wiki && wiki->biography == "Text." && !wiki->summary && !wiki->tags && !wiki->similar && !wiki->imageUrl && wiki->listeners == 0);
    CHECK(store->oldBiography("young wiki")->tags && store->oldBiography("young wiki")->similar);
    CHECK_EQ(count(file.path, "facts"), 3);
    CHECK_EQ(count(file.path, "artists"), 4);

    store->endLastFm(now - kLastFmKept);
    CHECK_EQ(shown(*store, "young"), "1 0 : x");                   // written now
    CHECK_EQ(count(file.path, "facts"), 2);
    CHECK_EQ(count(file.path, "facts WHERE artist = 'old' AND source = 2"), 1);
    CHECK(rows(file.path, "SELECT artist_name, biography, biography_summary, tags, similar_artists, image_url, listeners FROM artists ORDER BY artist_name", 7)
          == std::vector<std::string>({"old wiki|Text.|null|null|null|null|0|", "young|Text.|Short.|[\"slow\"]|[{\"name\": \"S\"}]|http://l|5|",
                                       "young wiki|Text.|Short.|[\"slow\"]|[{\"name\": \"S\"}]|http://l|5|"}));
}

TEST(a_read_is_noted_once_an_hour) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    store->keep({"a", Wikipedia, FactKind::Text, "en"}, w.object("x"));
    store->keepIdentity("a", "", {.name = "A", .mbid = {}, .foundAt = w.clock->wall()});
    w.executor.runAll();
    const auto read = [&] { (void)store->facts("a"); (void)store->identity("a", ""); };
    const auto noted = [&] { return rows(file.path, "SELECT used_at - checked_at FROM facts UNION ALL SELECT used_at - checked_at FROM identities", 1); };
    w.clock->advance(std::chrono::hours(1));
    read();
    CHECK(noted() == std::vector<std::string>({"0.0|", "0.0|"}));
    w.clock->advance(std::chrono::seconds(1));
    read();
    CHECK(noted() == std::vector<std::string>({"3601.0|", "3601.0|"}));
}

TEST(what_was_read_longest_ago_goes_first_and_no_more_than_needed) {
    const TemporaryFile file;
    World w;
    std::uint64_t bytes = 0;
    {
        const auto store = w.open(file.path);
        for (int i = 0; i < 300; ++i) {
            store->keep({"artist " + std::to_string(i), Wikipedia, FactKind::Text, "en"}, w.object(std::string(1000, 'x')));
            w.executor.runAll();
            w.clock->advance(std::chrono::seconds(1));
        }
        addOld(file.path, "older than all", 2, w.clock->wall());
        store->keepIdentity("read last", "", {.name = "A", .mbid = {}, .foundAt = w.clock->wall()});
        w.clock->advance(std::chrono::hours(1));
        CHECK(!store->facts("artist 0").empty());                  // the oldest answer, but read last
        bytes = store->bytes();
        CHECK(bytes > 300000);
    }
    {
        const auto store = w.open(file.path, static_cast<std::int64_t>(bytes));
        CHECK(!store->facts("artist 1").empty());                  // as large as it may be
    }
    execute(file.path, "UPDATE facts SET used_at = checked_at WHERE artist = 'artist 1'");
    {
        const auto store = w.open(file.path, static_cast<std::int64_t>(bytes) - 1);
        store->keepIdentity("read last", "", {.name = "A", .mbid = {}, .foundAt = w.clock->wall()});
        CHECK(store->identity("read last", ""));
        CHECK(!store->facts("artist 0").empty() && !store->facts("artist 299").empty());
        CHECK(store->facts("artist 1").empty());
        CHECK(store->bytes() < bytes);
    }
    CHECK_EQ(count(file.path, "artists"), 0);
    CHECK_EQ(count(file.path, "facts"), 291);                      // ten rows, one of them version 1.1.0's
}

TEST(one_answer_larger_than_the_limit) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path, 1);
    store->keep({"a", Wikipedia, FactKind::Text, "en"}, w.object("x"));
    CHECK(store->facts("a").empty());                              // and it ends
}

TEST(cleared) {
    const TemporaryFile file(kRecorded);
    World w;
    const auto store = w.open(file.path);
    for (int i = 0; i < 50; ++i) store->keep({"artist " + std::to_string(i), Wikipedia, FactKind::Text, "en"}, w.object(std::string(1000, 'x')));
    store->keepIdentity("a", "", {.name = "A", .mbid = {}});
    const std::uint64_t bytes = store->bytes();
    store->clear();
    for (const char* table : {"artists", "facts", "identities"}) CHECK_EQ(count(file.path, table), 0);
    CHECK(store->bytes() < bytes);
    store->keep({"a", Wikipedia, FactKind::Text, "en"}, w.object("x"));
    CHECK_EQ(shown(*store, "a"), "2 0 en: x");
}

TEST(without_a_database) {
    World w;
    const auto store = w.open(TemporaryFile().path + "/missing/biography.db");
    store->keep({"a", Wikipedia, FactKind::Text, "en"}, w.object("x"));
    store->keepIdentity("a", "", {.name = "A", .mbid = {}});
    store->endLastFm(w.clock->wall());
    store->clear();
    CHECK(store->facts("a").empty() && !store->identity("a", "") && !store->oldBiography("a"));
    CHECK_EQ(store->bytes(), 0);
    CHECK(w.log->all.size() == 1 && w.log->all[0].starts_with("[Biography] Failed to open database: "));
}

TEST(a_file_that_is_no_database) {
    const TemporaryFile file;
    { std::ofstream out(file.path, std::ios::binary); out << std::string(5000, 'x'); }
    World w;
    const auto store = w.open(file.path, 1);
    store->keep({"a", Wikipedia, FactKind::Text, "en"}, w.object("x"));
    CHECK(store->facts("a").empty());
    CHECK(!w.log->all.empty() && w.log->all[0].starts_with("[Biography] Failed to create tables: "));
}
