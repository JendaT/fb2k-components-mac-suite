#pragma once
#include "biography/ApiConstants.h"
#include "biography/ArtistIdentity.h"
#include "biography/Biography.h"
#include "common/Executor.h"
#include "common/Json.h"
#include "common/Log.h"
#include "common/sqlite/Database.h"
JL_COMPONENT_BEGIN(biography)
enum class FactKind : std::int32_t { Text = 0, Images = 1, Links = 2 };   // the numbers are in the database
struct FactKey {
    std::string artist;                                            // ArtistIdentity::key() of what the source was asked with: the ID or the name
    BiographySource source = BiographySource::Unknown;
    FactKind kind = FactKind::Text;
    std::string language = {};
    auto operator<=>(const FactKey&) const = default;
};
// What a source answered: that it has something, or that it has nothing. One that failed has no fact.
struct Fact {
    bool found = false;
    Json value;                                                    // null if nothing was found
    WallTime checkedAt{};
};

// What the sources said and who the artists are, in the database that version 1.1.0 made: its table stays, so that one can go
// back to it, but gets no new rows. Any thread; what reads waits for what was kept before.
// Last.fm's texts may be stored only for a while: older ones than kLastFmKept aren't given out.
class ArtistStore {
public:
    // The folder has to exist. Without a database nothing is found and nothing kept.
    ArtistStore(const std::string& path, Executor& executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log,
                std::int64_t maxBytes = kMaxDatabaseBytes);
    ~ArtistStore();                                                // writes what is waiting and closes the file
    ArtistStore(const ArtistStore&) = delete;
    ArtistStore& operator=(const ArtistStore&) = delete;

    void keep(const FactKey& key, Fact fact);                      // soon, in place of the one before. With the fact's time
    std::vector<std::pair<FactKey, Fact>> facts(const std::string& artist);   // in the order of source, kind and language
    void keepIdentity(const std::string& nameKey, const std::string& albumKey, const ArtistIdentity& identity);   // soon, with foundAt
    std::optional<ArtistIdentity> identity(const std::string& nameKey, const std::string& albumKey);

    std::optional<Biography> oldBiography(const std::string& name);   // of version 1.1.0
    void endLastFm(WallTime before);                               // deletes what Last.fm said until then, in the old table too
    std::uint64_t bytes();
    void clear();                                                  // all of it, the old table included

private:
    void open(const std::string& path);
    std::optional<Biography> readOld(const std::string& name);
    void note(std::string_view table, std::string_view where, std::initializer_list<std::string_view> keys);   // that it was read, once an hour
    void limitSize();
    std::int64_t size();
    double now() const { return unixSeconds(clock_->wall()); }

    const std::shared_ptr<Clock> clock_;
    const std::shared_ptr<Log> log_;
    const std::int64_t maxBytes_;
    std::unique_ptr<Database> db_;                                 // on the lane only
    const std::shared_ptr<Lane> lane_;
};
JL_COMPONENT_END
