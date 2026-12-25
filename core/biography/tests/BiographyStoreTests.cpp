#define _CRT_SECURE_NO_WARNINGS                                    // getenv
#include "biography/BiographyStore.h"
#include "common/Numbers.h"
#include "common/Url.h"
#include "common/tests/Fakes.h"
#include "Recorded.h"
#include "TemporaryFile.h"
using namespace jl;
using namespace jl::biography;

namespace {
struct World {
    std::shared_ptr<ManualClock> clock = std::make_shared<ManualClock>();
    ManualExecutor executor{clock};
    std::shared_ptr<Lines> log = std::make_shared<Lines>();
    std::unique_ptr<BiographyStore> open(const std::string& path, std::int64_t maxBytes = kMaxDatabaseBytes) {
        return std::make_unique<BiographyStore>(path, executor, clock, log, maxBytes);
    }
};

// Each row as "type:value" of its columns, one after another.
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
void execute(const std::string& path, std::string_view sql) {
    const auto db = Database::open(path, Database::Mode::ReadWrite);
    CHECK(db && db.value()->execute(sql));
}
std::int64_t count(const std::string& path, const std::string& where = "1") {
    const auto found = rows(path, "SELECT count(*) FROM artists WHERE " + where, 1);
    return found.empty() ? -1 : std::stoll(found[0]);
}

std::optional<std::string> textIn(const Json& in, std::string_view key) {
    const Json* value = in.find(key);
    return value && value->asString() ? std::optional(*value->asString()) : std::nullopt;
}
std::optional<std::string> urlIn(const Json& in, std::string_view key) {
    const auto s = textIn(in, key);
    return s ? url::cleanLikeNSURL(*s) : std::nullopt;
}
Biography biographyIn(const Json& in) {
    Biography b{.artistName = in.stringOr("name")};
    b.mbid = textIn(in, "mbid"); b.biography = textIn(in, "biography"); b.summary = textIn(in, "summary"); b.language = textIn(in, "language");
    b.genre = textIn(in, "genre"); b.country = textIn(in, "country"); b.imageUrl = urlIn(in, "image");
    b.source = static_cast<BiographySource>(in.intOr("source", 0));
    b.imageSource = static_cast<BiographySource>(in.intOr("imageSource", 0));
    b.imageType = static_cast<BiographyImageType>(in.intOr("imageType", 0));
    b.listeners = in.intOr("listeners", 0);
    b.playcount = in.intOr("playcount", 0);
    if (const Json* tags = in.find("tags")) { b.tags.emplace(); for (const Json& t : *tags->asArray()) b.tags->push_back(*t.asString()); }
    if (const Json* similar = in.find("similar")) {
        b.similar.emplace();
        for (const Json& s : *similar->asArray()) b.similar->push_back({s.stringOr("name"), urlIn(s, "thumbnail"), textIn(s, "mbid")});
    }
    return b;
}
const std::string kRecorded = JL_FIXTURES "/biography.db";
Biography named(const std::string& name, const std::string& text = "x") { Biography b{.artistName = name}; b.biography = text; return b; }
}

TEST(rows_are_written_as_on_record) {
    const TemporaryFile file, record(kRecorded);
    World w;
    const auto stored = recorded("stored.json");
    CHECK(stored.size() >= 4);
    {
        const auto store = w.open(file.path);
        for (const Json& s : stored) store->keep(biographyIn(*s.find("in")), s.stringOr("artist"));
    }                                                              // written before it is gone
    const std::string columns = "SELECT artist_name, display_name, mbid, biography, biography_summary, biography_source, language, image_url, image_source,"
                                " image_type, tags, similar_artists, genre, country, listeners, playcount, typeof(cached_at) FROM artists ORDER BY artist_name";
    CHECK_EQ(rows(file.path, columns, 17).size(), stored.size());
    CHECK(rows(file.path, columns, 17) == rows(record.path, columns, 17));
    const std::string schema = "SELECT type, name, tbl_name, sql FROM sqlite_master ORDER BY name";
    CHECK(rows(file.path, schema, 4) == rows(record.path, schema, 4));
    CHECK_EQ(count(file.path, "cached_at = last_accessed AND cached_at = " + num::fixed(unixSeconds(w.clock->wall()), 0)), stored.size());
    CHECK(w.log->all.empty());
}

TEST(the_recorded_database_is_read) {
    const TemporaryFile file(kRecorded);
    World w;
    const auto store = w.open(file.path);
    for (const Json& s : recorded("stored.json")) {
        const std::string artist = s.stringOr("artist");
        const auto b = store->find(s.stringOr("ask", artist));
        Json got;
        if (b) {
            got = described(*b);
            got.set("stale", Json::boolean(b->stale));
            got.set("fromCache", Json::boolean(b->fromCache));
            got.set("fetchedAt", Json::number(unixSeconds(b->fetchedAt)));
        }
        same(got, *s.find("out"), artist, __LINE__);
    }
    CHECK(!store->find("never stored"));
}

TEST(fresh_for_a_week) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    store->keep(named("Quiet Harbour"), "QUIET Harbour");
    w.executor.runAll();                                           // written now
    w.clock->advance(kBiographyFresh);
    CHECK(store->find("quiet harbour") && !store->find("quiet harbour")->stale);
    w.clock->advance(std::chrono::seconds(1));
    CHECK(store->find("Quiet Harbour")->stale);
    CHECK(store->find("Quiet Harbour")->fromCache);
    store->keep(named("Quiet Harbour", "new"), "Quiet Harbour");
    CHECK(!store->find("Quiet Harbour")->stale && store->find("Quiet Harbour")->biography == "new");
    CHECK_EQ(count(file.path), 1);
}

TEST(a_read_is_noted_once_an_hour) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    store->keep(named("Quiet Harbour"), "Quiet Harbour");
    w.executor.runAll();
    const auto noted = [&] { return std::stod(rows(file.path, "SELECT last_accessed - cached_at FROM artists", 1).at(0)); };
    w.clock->advance(std::chrono::hours(1));
    (void)store->find("Quiet Harbour");
    CHECK_EQ(noted(), 0.0);
    w.clock->advance(std::chrono::seconds(1));
    (void)store->find("Quiet Harbour");
    CHECK_EQ(noted(), 3601.0);
}

TEST(what_a_damaged_row_still_has) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    for (const char* artist : {"a", "b", "c", "d"}) store->keep(named(artist), artist);
    CHECK(store->find("d"));
    execute(file.path, R"(UPDATE artists SET tags = '["one", 2, null, "three"]',
        similar_artists = '[1, {"name": ""}, {"name": 5}, {"name": "S", "thumbnailURL": "", "mbid": 3}, {"name": "T", "thumbnailURL": 4}]' WHERE artist_name = 'a')");
    execute(file.path, "UPDATE artists SET tags = '{\"a\": 1}', similar_artists = 'no list', display_name = NULL WHERE artist_name = 'b'");
    execute(file.path, "UPDATE artists SET tags = '[]', similar_artists = '[]', biography_source = 'x', cached_at = NULL WHERE artist_name = 'c'");
    const auto a = store->find("a"), b = store->find("B"), c = store->find("c");
    CHECK(a->tags == std::vector<std::string>({"one", "three"}));
    CHECK(a->similar == std::vector<SimilarArtist>({{"S", {}, {}}, {"T", {}, {}}}));
    CHECK(!b->tags && !b->similar);
    CHECK_EQ(b->artistName, "B");                                  // the name that was asked for
    CHECK(c->tags && c->tags->empty() && c->similar && c->similar->empty());
    CHECK(c->source == BiographySource::Unknown && c->stale);
}

TEST(text_ends_at_a_zero_character) {
    const TemporaryFile file;
    World w;
    const auto store = w.open(file.path);
    Biography b = named("Quiet Harbour", std::string("before\0after", 12));
    b.tags = {std::string("a\0b", 3)};
    store->keep(b, std::string("quiet\0harbour", 13));
    const auto found = store->find("Quiet");
    CHECK(found && found->biography == "before" && found->tags == b.tags);
}

// A known defect: once the file is too large, 500 rows go, however little is too much.
TEST(five_hundred_rows_go_when_it_is_too_large) {
    const TemporaryFile file;
    World w;
    {
        const auto store = w.open(file.path);
        for (int i = 0; i < 600; ++i) {
            store->keep(named("artist " + std::to_string(i), std::string(100, 'x')), "artist " + std::to_string(i));
            w.executor.runAll();                                   // written now
            w.clock->advance(std::chrono::seconds(1));
        }
        w.clock->advance(std::chrono::hours(1));
        CHECK(store->find("artist 0"));                            // the oldest, but read last
        CHECK_EQ(count(file.path), 600);
    }
    const std::int64_t bytes = std::stoll(rows(file.path, "SELECT page_count * page_size FROM pragma_page_count, pragma_page_size", 1).at(0));
    {
        const auto store = w.open(file.path, bytes);
        store->keep(named("artist 599", std::string(100, 'x')), "artist 599");
        CHECK(store->find("artist 0"));
    }
    CHECK_EQ(count(file.path), 600);                               // as large as it may be
    {
        const auto store = w.open(file.path, bytes - 1);
        store->keep(named("artist 599", std::string(100, 'x')), "artist 599");
        CHECK(!store->find("artist 1") && !store->find("artist 500"));   // the ones that weren't read for longest
        CHECK(store->find("artist 0") && store->find("artist 501"));
        CHECK(store->find("artist 599"));
    }
    CHECK_EQ(count(file.path), 100);
    CHECK(std::stoll(rows(file.path, "SELECT page_count * page_size FROM pragma_page_count, pragma_page_size", 1).at(0)) < bytes / 2);
}

TEST(without_a_database) {
    World w;
    const auto store = w.open(TemporaryFile().path + "/missing/biography.db");
    store->keep(named("Quiet Harbour"), "Quiet Harbour");
    CHECK(!store->find("Quiet Harbour"));
    CHECK(w.log->all.size() == 1 && w.log->all[0].starts_with("[Biography] Failed to open database: "));
}

TEST(a_file_that_is_no_database) {
    const TemporaryFile file;
    { std::ofstream out(file.path, std::ios::binary); out << std::string(5000, 'x'); }
    World w;
    const auto store = w.open(file.path);
    store->keep(named("Quiet Harbour"), "Quiet Harbour");
    CHECK(!store->find("Quiet Harbour"));
    CHECK(!w.log->all.empty() && w.log->all[0].starts_with("[Biography] Failed to create tables: "));
}
