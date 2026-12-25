#include "biography/ArtistStore.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr double kTouchAfter = 3600;                               // seconds: a read is noted once an hour
constexpr std::int64_t kRowsAtOnce = 10;

// The first table is version 1.1.0's, whose columns mustn't change. Times are Unix seconds.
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

            CREATE TABLE IF NOT EXISTS facts (
                artist TEXT NOT NULL,
                source INTEGER NOT NULL,
                kind INTEGER NOT NULL,
                language TEXT NOT NULL,
                found INTEGER NOT NULL,
                value TEXT,
                checked_at REAL NOT NULL,
                used_at REAL NOT NULL,
                PRIMARY KEY (artist, source, kind, language)
            );
            CREATE INDEX IF NOT EXISTS idx_facts_used_at ON facts(used_at);

            CREATE TABLE IF NOT EXISTS identities (
                name_key TEXT NOT NULL,
                album_key TEXT NOT NULL,
                value TEXT NOT NULL,
                checked_at REAL NOT NULL,
                used_at REAL NOT NULL,
                PRIMARY KEY (name_key, album_key)
            );
            CREATE INDEX IF NOT EXISTS idx_identities_used_at ON identities(used_at);
        )SQL";

// Text ends at a zero character, in the old table and in what is read from it.
std::string_view untilZero(std::string_view s) { return s.substr(0, s.find('\0')); }

// The old table's lists are JSON.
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
        const std::string* name = textIn(one, "name");
        if (!name || name->empty()) continue;
        SimilarArtist artist{.name = *name};
        if (const std::string* url = textIn(one, "thumbnailURL"); url && !url->empty()) artist.thumbnailUrl = url::cleanLikeNSURL(*url);
        if (const std::string* mbid = textIn(one, "mbid")) artist.mbid = *mbid;
        out.push_back(std::move(artist));
    }
    return out;
}

std::string written(const ArtistIdentity& i) {
    Json out = Json::object();
    out.set("name", Json::string(i.name));
    if (i.mbid) out.set("mbid", Json::string(*i.mbid));
    out.set("certainty", Json::integer(static_cast<int>(i.certainty)));
    out.set("shared", Json::integer(static_cast<int>(i.shared)));
    Json all = Json::array();
    for (const Namesake& n : i.namesakes) {
        Json one = Json::object();
        one.set("mbid", Json::string(n.mbid));
        one.set("name", Json::string(n.name));
        one.set("note", Json::string(n.note));
        one.set("score", Json::integer(n.score));
        all.push(std::move(one));
    }
    out.set("namesakes", std::move(all));
    return writeJson(out);
}

std::optional<ArtistIdentity> identityIn(const std::string& text) {
    const auto read = parseJson(text);
    if (!read) return std::nullopt;
    const Json& in = read.value();
    const std::string* name = textIn(in, "name");
    const std::int64_t certainty = in.intOr("certainty", -1), shared = in.intOr("shared", -1);
    if (!name || certainty < 0 || certainty > static_cast<int>(Certainty::Chosen) || shared < 0 || shared > static_cast<int>(ArtistIdentity::Shared::Yes))
        return std::nullopt;
    ArtistIdentity out{.name = *name, .mbid = {}, .certainty = static_cast<Certainty>(certainty), .shared = static_cast<ArtistIdentity::Shared>(shared)};
    if (const std::string* mbid = textIn(in, "mbid")) out.mbid = *mbid;
    if (const Json::Array* all = arrayIn(in, "namesakes"))
        for (const Json& one : *all) out.namesakes.push_back({one.stringOr("mbid"), one.stringOr("name"), one.stringOr("note"), static_cast<int>(one.intOr("score", 0))});
    return out;
}
}

ArtistStore::ArtistStore(const std::string& path, Executor& executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, std::int64_t maxBytes)
    : clock_(std::move(clock)), log_(std::move(log)), maxBytes_(maxBytes),
      lane_(executor.makeLane("com.foobar2000.biography.cache", Priority::Default)) {
    lane_->runAndWait([&] { open(path); });
}

ArtistStore::~ArtistStore() {
    lane_->runAndWait([this] { db_.reset(); });
}

void ArtistStore::open(const std::string& path) {
    auto db = Database::open(path, Database::Mode::ReadWriteCreate);
    if (!db) { log_->line("[Biography] Failed to open database: " + db.error().message); return; }
    db_ = std::move(db.value());
    if (const auto made = db_->execute(kCreate); !made) log_->line("[Biography] Failed to create tables: " + made.error().message);
}

// ---- What the sources said

void ArtistStore::keep(const FactKey& key, Fact fact) {
    lane_->post([this, key, fact = std::move(fact)] {
        if (!db_) return;
        auto prepared = db_->prepare("INSERT OR REPLACE INTO facts (artist, source, kind, language, found, value, checked_at, used_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)");
        if (!prepared) { log_->line("[Biography] Failed to prepare cache statement"); return; }
        Database::Statement& row = *prepared.value();
        row.bind(1, std::string_view(key.artist));
        row.bind(2, static_cast<std::int64_t>(key.source));
        row.bind(3, static_cast<std::int64_t>(key.kind));
        row.bind(4, std::string_view(key.language));
        row.bind(5, static_cast<std::int64_t>(fact.found));
        if (fact.found) row.bind(6, std::string_view(writeJson(fact.value))); else row.bindNull(6);
        row.bind(7, unixSeconds(fact.checkedAt));
        row.bind(8, now());
        if (const auto done = row.step(); !done) log_->line("[Biography] Failed to keep an answer: " + done.error().message);
        prepared.value().reset();                                  // an open statement refuses VACUUM
        limitSize();
    });
}

std::vector<std::pair<FactKey, Fact>> ArtistStore::facts(const std::string& artist) {
    std::vector<std::pair<FactKey, Fact>> out;
    lane_->runAndWait([&] {
        if (!db_) return;
        {
            auto prepared = db_->prepare("SELECT source, kind, language, found, value, checked_at FROM facts WHERE artist = ? AND NOT (source = ? AND checked_at < ?)"
                                         " ORDER BY source, kind, language");
            if (!prepared) return;
            Database::Statement& row = *prepared.value();
            row.bind(1, std::string_view(artist));
            row.bind(2, static_cast<std::int64_t>(BiographySource::LastFm));
            row.bind(3, unixSeconds(clock_->wall() - kLastFmKept));
            for (auto there = row.step(); there && there.value(); there = row.step()) {
                Fact fact{.found = row.integer(3) != 0, .value = {}, .checkedAt = fromUnixSeconds(row.real(5))};
                if (fact.found) {
                    auto value = parseJson(row.text(4));
                    if (!value) continue;                          // damaged: as if it had never been asked for
                    fact.value = std::move(value.value());
                }
                out.push_back({{artist, static_cast<BiographySource>(row.integer(0)), static_cast<FactKind>(row.integer(1)), row.text(2)}, std::move(fact)});
            }
        }
        if (!out.empty()) note("facts", "artist = ?", {artist});
    });
    return out;
}

void ArtistStore::note(std::string_view table, std::string_view where, std::initializer_list<std::string_view> keys) {
    const std::string column = table == "artists" ? "last_accessed" : "used_at";
    auto prepared = db_->prepare("UPDATE " + std::string(table) + " SET " + column + " = ? WHERE " + column + " < ? AND " + std::string(where));
    if (!prepared) return;
    prepared.value()->bind(1, now());
    prepared.value()->bind(2, now() - kTouchAfter);
    int index = 3;
    for (const std::string_view key : keys) prepared.value()->bind(index++, key);
    (void)prepared.value()->step();
}

// ---- Who the artists are

void ArtistStore::keepIdentity(const std::string& nameKey, const std::string& albumKey, const ArtistIdentity& identity) {
    lane_->post([this, nameKey, albumKey, identity] {
        if (!db_) return;
        auto prepared = db_->prepare("INSERT OR REPLACE INTO identities (name_key, album_key, value, checked_at, used_at) VALUES (?, ?, ?, ?, ?)");
        if (!prepared) { log_->line("[Biography] Failed to prepare cache statement"); return; }
        Database::Statement& row = *prepared.value();
        row.bind(1, std::string_view(nameKey));
        row.bind(2, std::string_view(albumKey));
        row.bind(3, std::string_view(written(identity)));
        row.bind(4, unixSeconds(identity.foundAt));
        row.bind(5, now());
        if (const auto done = row.step(); !done) log_->line("[Biography] Failed to keep an artist: " + done.error().message);
        prepared.value().reset();
        limitSize();
    });
}

std::optional<ArtistIdentity> ArtistStore::identity(const std::string& nameKey, const std::string& albumKey) {
    std::optional<ArtistIdentity> out;
    lane_->runAndWait([&] {
        if (!db_) return;
        {
            auto prepared = db_->prepare("SELECT value, checked_at FROM identities WHERE name_key = ? AND album_key = ?");
            if (!prepared) return;
            Database::Statement& row = *prepared.value();
            row.bind(1, std::string_view(nameKey));
            row.bind(2, std::string_view(albumKey));
            if (const auto there = row.step(); !there || !there.value()) return;
            out = identityIn(row.text(0));
            if (!out) return;
            out->foundAt = fromUnixSeconds(row.real(1));
        }
        note("identities", "name_key = ? AND album_key = ?", {nameKey, albumKey});
    });
    return out;
}

// ---- Version 1.1.0's

std::optional<Biography> ArtistStore::oldBiography(const std::string& name) {
    std::optional<Biography> found;
    lane_->runAndWait([&] { if (db_) found = readOld(name); });
    return found;
}

std::optional<Biography> ArtistStore::readOld(const std::string& name) {
    const std::string key(untilZero(text::lower(name)));
    Biography b;
    {
        auto prepared = db_->prepare(R"SQL(
            SELECT display_name, mbid, biography, biography_summary,
                   biography_source, language, image_url, image_source, image_type,
                   tags, similar_artists, genre, country, listeners, playcount,
                   cached_at
            FROM artists
            WHERE artist_name = ?
        )SQL");
        if (!prepared) return std::nullopt;
        Database::Statement& row = *prepared.value();
        row.bind(1, std::string_view(key));
        if (const auto there = row.step(); !there || !there.value()) return std::nullopt;

        const auto text = [&row](int column) { return row.isNull(column) ? std::nullopt : std::optional(std::string(untilZero(row.text(column)))); };
        const auto number = [&row](int column) { return static_cast<std::int32_t>(row.integer(column)); };
        b.artistName = text(0).value_or(name);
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
        b.fetchedAt = fromUnixSeconds(row.real(15));
        b.fromCache = true;
        b.stale = clock_->wall() - b.fetchedAt > kBiographyFresh;
    }
    if (clock_->wall() - b.fetchedAt > kLastFmKept) {              // all but Wikipedia's text is Last.fm's
        if (b.source != BiographySource::Wikipedia) return std::nullopt;
        b.summary.reset();
        b.tags.reset();
        b.similar.reset();
        b.imageUrl.reset();
        b.listeners = b.playcount = 0;
    }
    note("artists", "artist_name = ?", {key});
    return b;
}

void ArtistStore::endLastFm(WallTime before) {
    lane_->post([this, before = unixSeconds(before)] {
        if (!db_) return;
        const auto run = [&](std::string_view sql) {
            auto prepared = db_->prepare(sql);
            if (!prepared) return;
            prepared.value()->bind(1, before);
            if (const auto done = prepared.value()->step(); !done) log_->line("[Biography] Failed to delete old texts: " + done.error().message);
        };
        run("DELETE FROM facts WHERE source = 1 AND checked_at < ?");
        // A damaged row has no time and compares with nothing.
        run("DELETE FROM artists WHERE ifnull(cached_at, 0) < ? AND ifnull(biography_source, 0) <> 2");
        run("UPDATE artists SET biography_summary = NULL, tags = NULL, similar_artists = NULL, image_url = NULL, listeners = 0, playcount = 0"
            " WHERE ifnull(cached_at, 0) < ? AND (biography_summary IS NOT NULL OR tags IS NOT NULL OR similar_artists IS NOT NULL OR image_url IS NOT NULL)");
    });
}

// ---- Size

std::int64_t ArtistStore::size() {
    auto prepared = db_->prepare("SELECT page_count * page_size FROM pragma_page_count, pragma_page_size");
    if (!prepared) return 0;
    const auto row = prepared.value()->step();
    return row && row.value() ? prepared.value()->integer(0) : 0;
}

std::uint64_t ArtistStore::bytes() {
    std::int64_t all = 0;
    lane_->runAndWait([&] { if (db_) all = size(); });
    return static_cast<std::uint64_t>(all);
}

void ArtistStore::clear() {
    lane_->runAndWait([this] {
        if (!db_) return;
        if (const auto done = db_->execute("DELETE FROM facts; DELETE FROM identities; DELETE FROM artists; VACUUM"); !done)
            log_->line("[Biography] Failed to clear the database: " + done.error().message);
    });
}

// What was read longest ago goes first, from all three tables. The file only gets smaller by VACUUM.
void ArtistStore::limitSize() {
    while (size() > maxBytes_) {
        std::vector<std::pair<std::int64_t, std::int64_t>> rows;   // table and rowid
        {
            auto prepared = db_->prepare("SELECT 0, rowid, used_at AS used FROM facts UNION ALL SELECT 1, rowid, used_at FROM identities"
                                         " UNION ALL SELECT 2, rowid, ifnull(last_accessed, 0) FROM artists ORDER BY used, 1, 2 LIMIT ?");
            if (!prepared) return;
            prepared.value()->bind(1, kRowsAtOnce);
            for (auto there = prepared.value()->step(); there && there.value(); there = prepared.value()->step())
                rows.push_back({prepared.value()->integer(0), prepared.value()->integer(1)});
        }
        if (rows.empty()) return;                                  // as small as it gets
        for (const auto& [table, row] : rows) {
            const char* names[] = {"facts", "identities", "artists"};
            if (!db_->execute("DELETE FROM " + std::string(names[table]) + " WHERE rowid = " + std::to_string(row))) return;
        }
        if (!db_->execute("VACUUM")) return;
    }
}
JL_COMPONENT_END
