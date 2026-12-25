#include "biography/BiographyStore.h"
#include "common/Json.h"
#include "common/Text.h"
#include "common/Url.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr double kTouchAfter = 3600;                               // seconds: a read is noted once an hour
constexpr int kMostRounds = 50;

constexpr std::string_view kCreate = R"SQL(
            CREATE TABLE IF NOT EXISTS artists (
                artist_name TEXT PRIMARY KEY COLLATE NOCASE,
                display_name TEXT,
                mbid TEXT,
                biography TEXT,
                biography_summary TEXT,
                biography_source INTEGER,
                language TEXT,
                image_url TEXT,
                image_source INTEGER,
                image_type INTEGER,
                tags TEXT,
                similar_artists TEXT,
                genre TEXT,
                country TEXT,
                listeners INTEGER,
                playcount INTEGER,
                cached_at REAL,
                last_accessed REAL
            );

            CREATE INDEX IF NOT EXISTS idx_artists_cached_at ON artists(cached_at);
            CREATE INDEX IF NOT EXISTS idx_artists_last_accessed ON artists(last_accessed);
        )SQL";

// Text ends at a zero character, in the table and in what is read from it.
std::string_view untilZero(std::string_view s) { return s.substr(0, s.find('\0')); }
std::string keyOf(std::string_view artist) { return std::string(untilZero(text::lower(artist))); }

// Lists as JSON, none of them for an empty one.
std::optional<std::string> tagsText(const std::optional<std::vector<std::string>>& tags) {
    if (!tags || tags->empty()) return std::nullopt;
    Json out = Json::array();
    for (const std::string& tag : *tags) out.push(Json::string(tag));
    return writeJson(out);
}

std::optional<std::string> similarText(const std::optional<std::vector<SimilarArtist>>& similar) {
    if (!similar || similar->empty()) return std::nullopt;
    Json out = Json::array();
    for (const SimilarArtist& artist : *similar) {
        Json one = Json::object();
        one.set("name", Json::string(artist.name));
        if (artist.mbid) one.set("mbid", Json::string(*artist.mbid));
        if (artist.thumbnailUrl) one.set("thumbnailURL", Json::string(*artist.thumbnailUrl));
        out.push(std::move(one));
    }
    return writeJson(out);
}

std::optional<Json> list(const std::optional<std::string>& text) {
    if (!text) return std::nullopt;
    auto read = parseJson(*text);
    if (!read || !read.value().asArray()) return std::nullopt;
    return std::move(read.value());
}

std::optional<std::vector<std::string>> tagsIn(const std::optional<std::string>& text) {
    const auto all = list(text);
    if (!all) return std::nullopt;
    std::vector<std::string> out;
    for (const Json& tag : *all->asArray()) if (const std::string* s = tag.asString()) out.push_back(*s);
    return out;
}

std::optional<std::vector<SimilarArtist>> similarIn(const std::optional<std::string>& text) {
    const auto all = list(text);
    if (!all) return std::nullopt;
    std::vector<SimilarArtist> out;
    for (const Json& one : *all->asArray()) {
        const auto field = [&](std::string_view key) { const Json* value = one.find(key); return value ? value->asString() : nullptr; };
        const std::string* name = field("name");
        if (!name || name->empty()) continue;
        SimilarArtist artist{.name = *name};
        if (const std::string* url = field("thumbnailURL"); url && !url->empty()) artist.thumbnailUrl = url::cleanLikeNSURL(*url);
        if (const std::string* mbid = field("mbid")) artist.mbid = *mbid;
        out.push_back(std::move(artist));
    }
    return out;
}
}

BiographyStore::BiographyStore(const std::string& path, Executor& executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, std::int64_t maxBytes)
    : clock_(std::move(clock)), log_(std::move(log)), maxBytes_(maxBytes),
      lane_(executor.makeLane("com.foobar2000.biography.cache", Priority::Default)) {
    lane_->runAndWait([&] { open(path); });
}

BiographyStore::~BiographyStore() {
    lane_->runAndWait([this] { db_.reset(); });
}

void BiographyStore::open(const std::string& path) {
    auto db = Database::open(path, Database::Mode::ReadWriteCreate);
    if (!db) { log_->line("[Biography] Failed to open database: " + db.error().message); return; }
    db_ = std::move(db.value());
    if (const auto made = db_->execute(kCreate); !made) log_->line("[Biography] Failed to create tables: " + made.error().message);
}

void BiographyStore::keep(Biography b, const std::string& artist) {
    lane_->post([this, b = std::move(b), key = keyOf(artist)] {
        if (!db_) return;
        write(b, key);
        limitSize();
    });
}

void BiographyStore::write(const Biography& b, const std::string& key) {
    auto prepared = db_->prepare(R"SQL(
            INSERT OR REPLACE INTO artists
            (artist_name, display_name, mbid, biography, biography_summary,
             biography_source, language, image_url, image_source, image_type,
             tags, similar_artists, genre, country, listeners, playcount,
             cached_at, last_accessed)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        )SQL");
    if (!prepared) { log_->line("[Biography] Failed to prepare cache statement"); return; }
    Database::Statement& row = *prepared.value();
    const auto text = [&row](int column, const std::optional<std::string>& s) { if (s) row.bind(column, untilZero(*s)); else row.bindNull(column); };
    const auto number = [&row](int column, auto value) { row.bind(column, static_cast<std::int64_t>(value)); };

    row.bind(1, std::string_view(key));
    text(2, b.artistName);
    text(3, b.mbid);
    text(4, b.biography);
    text(5, b.summary);
    number(6, b.source);
    text(7, b.language);
    text(8, b.imageUrl);
    number(9, b.imageSource);
    number(10, b.imageType);
    text(11, tagsText(b.tags));
    text(12, similarText(b.similar));
    text(13, b.genre);
    text(14, b.country);
    number(15, b.listeners);
    number(16, b.playcount);
    const double now = unixSeconds(clock_->wall());
    row.bind(17, now);
    row.bind(18, now);
    if (const auto done = row.step(); !done) log_->line("[Biography] Failed to cache biography: " + done.error().message);
}

std::optional<Biography> BiographyStore::find(const std::string& artist) {
    std::optional<Biography> found;
    lane_->runAndWait([&] { if (db_) found = read(artist); });
    return found;
}

std::optional<Biography> BiographyStore::read(const std::string& artist) {
    const std::string key = keyOf(artist);
    const double now = unixSeconds(clock_->wall());
    Biography b;
    double readAt = 0;
    {
        auto prepared = db_->prepare(R"SQL(
            SELECT display_name, mbid, biography, biography_summary,
                   biography_source, language, image_url, image_source, image_type,
                   tags, similar_artists, genre, country, listeners, playcount,
                   cached_at, last_accessed
            FROM artists
            WHERE artist_name = ?
        )SQL");
        if (!prepared) return std::nullopt;
        Database::Statement& row = *prepared.value();
        row.bind(1, std::string_view(key));
        if (const auto there = row.step(); !there || !there.value()) return std::nullopt;

        const auto text = [&row](int column) { return row.isNull(column) ? std::nullopt : std::optional(std::string(untilZero(row.text(column)))); };
        const auto number = [&row](int column) { return static_cast<std::int32_t>(row.integer(column)); };
        b.artistName = text(0).value_or(artist);
        b.mbid = text(1);
        b.biography = text(2);
        b.summary = text(3);
        b.source = static_cast<BiographySource>(number(4));
        b.language = text(5);
        if (const auto url = text(6)) b.imageUrl = url::cleanLikeNSURL(*url);
        b.imageSource = static_cast<BiographySource>(number(7));
        b.imageType = static_cast<BiographyImageType>(number(8));
        b.tags = tagsIn(text(9));
        b.similar = similarIn(text(10));
        b.genre = text(11);
        b.country = text(12);
        b.listeners = row.integer(13);
        b.playcount = row.integer(14);
        const double keptAt = row.real(15);
        b.fetchedAt = fromUnixSeconds(keptAt);
        b.fromCache = true;
        b.stale = now - keptAt > static_cast<double>(kBiographyFresh.count());
        readAt = row.real(16);
    }
    if (now - readAt > kTouchAfter) {
        if (auto touch = db_->prepare("UPDATE artists SET last_accessed = ? WHERE artist_name = ?")) {
            touch.value()->bind(1, now);
            touch.value()->bind(2, std::string_view(key));
            (void)touch.value()->step();
        }
    }
    return b;
}

// Deleting rows doesn't make the file smaller before VACUUM, so all rounds run once it is too large.
void BiographyStore::limitSize() {
    int rounds = 0;
    for (; rounds < kMostRounds; ++rounds) {
        auto size = db_->prepare("SELECT page_count * page_size FROM pragma_page_count, pragma_page_size");
        if (!size) break;
        const auto row = size.value()->step();
        const std::int64_t bytes = row && row.value() ? size.value()->integer(0) : 0;
        size.value().reset();
        if (bytes <= maxBytes_) break;
        if (!db_->execute("DELETE FROM artists WHERE artist_name IN (SELECT artist_name FROM artists ORDER BY last_accessed ASC LIMIT 10)")) break;
    }
    if (rounds > 0) (void)db_->execute("VACUUM");
}
JL_COMPONENT_END
