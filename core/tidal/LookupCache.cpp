//
//  LookupCache.cpp
//

#include "tidal/LookupCache.h"

#include "tidal/TidalLog.h"

JL_COMPONENT_BEGIN(tidal)

static constexpr double kNotFoundLifetime = 30 * 24 * 60 * 60;

LookupCacheFile jsonLookupCacheFile(std::function<Result<std::string>()> path, std::shared_ptr<Files> files) {
    return {.path = std::move(path),
            .read = [files](const std::string &from) -> std::optional<Json> {
                const auto data = files->read(from);
                if (!data) return std::nullopt;
                const auto records = parseJson(std::string(data.value().begin(), data.value().end()));
                return records ? std::optional(records.value()) : std::nullopt;
            },
            .write =
                [files](const std::string &to, const Json &records) {
                    const std::string text = writeJson(records);
                    return files->write(to, ByteView(reinterpret_cast<const std::uint8_t *>(text.data()), text.size()));
                }};
}

double LookupCache::now() const { return std::chrono::duration<double>(clock_->wall().time_since_epoch()).count(); }

bool LookupCache::isCurrent(const Record &record) const {
    return record.facts.status != LookupStatus::NotFound || now() - record.time <= kNotFoundLifetime;
}

/// Nothing for what is no record.
std::optional<LookupCache::Record> LookupCache::recordFrom(const Json &json) {
    const auto number = [&](const char *name) {
        const Json *const value = json.find(name);
        return value ? value->numberAsDouble().value_or(0) : 0;
    };
    const auto whole = [&](const char *name) {
        const Json *const value = json.find(name);
        return static_cast<std::uint32_t>(value ? value->numberAsInt().value_or(0) : 0);
    };
    const auto status = static_cast<LookupStatus>(whole("s"));
    if (status != LookupStatus::Found && status != LookupStatus::NotFound) return std::nullopt;
    return Record{.facts = {.status = status,
                            .match = static_cast<LookupMatch>(whole("m")),
                            .bpm = static_cast<float>(number("b")),
                            .key = json.stringOr("k"),
                            .trackId = json.stringOr("id")},
                  .time = number("t")};
}

Json LookupCache::jsonFrom(const Record &record) {
    return Json::object({{"s", Json::integer(static_cast<std::int64_t>(record.facts.status))},
                         {"m", Json::integer(static_cast<std::int64_t>(record.facts.match))},
                         {"b", Json::number(static_cast<double>(record.facts.bpm))},
                         {"k", Json::string(record.facts.key)},
                         {"id", Json::string(record.facts.trackId)},
                         {"t", Json::number(record.time)}});
}

void LookupCache::load() {
    if (isLoaded_) return;
    isLoaded_ = true;
    const auto path = file_.path();
    if (!path) return logError(("Lookup cache path unavailable: " + path.error().message).c_str());
    path_ = path.value();
    const auto stored = file_.read(*path_);
    const Json::Object *const records = stored ? stored->asObject() : nullptr;
    if (!records) return;
    for (const auto &[key, json] : *records) {
        const auto record = recordFrom(json);
        if (record && isCurrent(*record)) records_[key] = *record;
    }
}

std::optional<TrackFacts> LookupCache::find(const std::string &key) {
    const std::lock_guard lock(mutex_);
    load();
    const auto found = records_.find(key);
    return found != records_.end() && isCurrent(found->second) ? std::optional(found->second.facts) : std::nullopt;
}

void LookupCache::store(const std::string &key, TrackFacts facts) {
    const std::lock_guard lock(mutex_);
    load();
    records_[key] = {std::move(facts), now()};
    isChanged_ = true;
}

std::function<void()> LookupCache::takeChanges() {
    const std::lock_guard lock(mutex_);
    if (!isChanged_ || !path_) return nullptr;
    isChanged_ = false;
    Json::Object records;
    for (const auto &[key, record] : records_) records.push_back({key, jsonFrom(record)});
    return [write = file_.write, path = *path_, records = Json::object(std::move(records))] {
        if (const Status written = write(path, records); !written) logError(("Lookup cache not saved: " + written.error().message).c_str());
    };
}

JL_COMPONENT_END
