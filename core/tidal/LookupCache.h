//
//  LookupCache.h
//
//  What TIDAL's catalogue says about tempo and key, and the file that keeps it
//

#pragma once

#include "common/Files.h"
#include "common/Json.h"
#include <map>
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

/// The numbers are those of shared/jl_tidal_api.h, and stored.
enum class LookupStatus : std::uint32_t { Unavailable, Found, NotFound };
enum class LookupMatch : std::uint32_t { None, TrackId, Isrc, Search };

struct TrackFacts {
    LookupStatus status = LookupStatus::Unavailable;
    LookupMatch match = LookupMatch::None;
    float bpm = 0;  // 0: TIDAL has none
    std::string key = {};
    std::string trackId = {};
};

/// Where the platform keeps the records, and in which format: an object by
/// cache key (TrackMatcher.h) of objects with "s" status, "m" match, "b" bpm,
/// "k" key, "id" TIDAL's track and "t" seconds since 1970.
struct LookupCacheFile {
    /// Asked once.
    std::function<Result<std::string>()> path;
    /// Nothing when the file is missing or something else.
    std::function<std::optional<Json>(const std::string &path)> read;
    /// Readers see the old file or the new one, whole.
    std::function<Status(const std::string &path, const Json &records)> write;
};

/// A JSON file, for a platform without a format of its own.
LookupCacheFile jsonLookupCacheFile(std::function<Result<std::string>()> path, std::shared_ptr<Files> files);

/// Any thread. The file is read at the first use.
class LookupCache {
public:
    LookupCache(LookupCacheFile file, std::shared_ptr<Clock> clock) : file_(std::move(file)), clock_(std::move(clock)) {}

    /// Found tracks are kept for good, "not found" for 30 days: the catalogue
    /// grows.
    std::optional<TrackFacts> find(const std::string &key);
    void store(const std::string &key, TrackFacts facts);

    /// Writes what changed since the last time, on the thread that runs it;
    /// null when there is nothing to write. A failure is logged.
    std::function<void()> takeChanges();

private:
    struct Record {
        TrackFacts facts;
        double time = 0;
    };
    static std::optional<Record> recordFrom(const Json &json);
    static Json jsonFrom(const Record &record);
    double now() const;
    bool isCurrent(const Record &record) const;
    void load();

    const LookupCacheFile file_;
    const std::shared_ptr<Clock> clock_;
    std::mutex mutex_;
    bool isLoaded_ = false;
    std::optional<std::string> path_;
    std::map<std::string, Record> records_;
    bool isChanged_ = false;
};

JL_COMPONENT_END
