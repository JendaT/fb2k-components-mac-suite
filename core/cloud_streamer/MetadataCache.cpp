#include "cloud_streamer/MetadataCache.h"
#include "cloud_streamer/TextRules.h"
#include "common/Numbers.h"
#include <algorithm>
#include <cmath>
#include <stdexcept>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

constexpr Millis kSaveDelay{5000};

// Keys for serialization
constexpr const char* kVersionKey = "version";
constexpr const char* kEntriesKey = "entries";
constexpr const char* kLastAccessKey = "lastAccess";

// TrackInfo keys
constexpr const char* kInternalURLKey = "internalURL";
constexpr const char* kWebURLKey = "webURL";
constexpr const char* kServiceKey = "service";
constexpr const char* kTitleKey = "title";
constexpr const char* kArtistKey = "artist";
constexpr const char* kAlbumKey = "album";
constexpr const char* kUploaderKey = "uploader";
constexpr const char* kDescriptionKey = "description";
constexpr const char* kDurationKey = "duration";
constexpr const char* kThumbnailURLKey = "thumbnailURL";
constexpr const char* kTagsKey = "tags";
constexpr const char* kUploadDateKey = "uploadDate";
constexpr const char* kChaptersKey = "chapters";
constexpr const char* kStartTimeKey = "start";
constexpr const char* kEndTimeKey = "end";

[[noreturn]] void wrongType() { throw std::invalid_argument("metadata cache: a value of the wrong type"); }

std::string textOfValue(const Json& value) {
    const std::string* text = value.asString();
    if (!text) wrongType();
    return untilNul(withoutMark(*text));
}

// Numbers count as text too.
double numberOfValue(const Json& value) {
    if (const std::string* text = value.asString()) return num::leadingDouble(*text);
    const auto number = value.numberAsDouble();
    if (!number) wrongType();
    return *number;
}
int integerOfValue(const Json& value) {
    if (const std::string* text = value.asString()) return num::clampToInt32(num::leadingInt(*text));
    const auto number = value.numberAsInt();
    if (!number) wrongType();
    return static_cast<int>(*number);  // the low 32 bits, as NSNumber gives them
}

// An empty object counts as an empty list.
const Json::Array& arrayOfValue(const Json& value) {
    static const Json::Array none;
    if (const Json::Object* object = value.asObject(); object && object->empty()) return none;
    const Json::Array* array = value.asArray();
    if (!array) wrongType();
    return *array;
}

// null in the file would make the entry unreadable.
Json savedNumber(double value) { return Json::number(std::isfinite(value) ? value : 0.0); }

TrackInfo infoOf(const Json& entry) {
    if (!entry.asObject()) wrongType();
    TrackInfo info;
    const auto read = [&](const char* key, std::string& into) {
        if (const Json* value = entry.find(key)) into = textOfValue(*value);
    };
    read(kInternalURLKey, info.internalURL);
    read(kWebURLKey, info.webURL);
    if (const Json* service = entry.find(kServiceKey)) info.service = static_cast<CloudService>(integerOfValue(*service));
    read(kTitleKey, info.title);
    read(kArtistKey, info.artist);
    read(kAlbumKey, info.album);
    read(kUploaderKey, info.uploader);
    read(kDescriptionKey, info.description);
    if (const Json* duration = entry.find(kDurationKey)) info.duration = numberOfValue(*duration);
    read(kThumbnailURLKey, info.thumbnailURL);
    read(kUploadDateKey, info.uploadDate);

    if (const Json* tags = entry.find(kTagsKey)) {
        for (const Json& tag : arrayOfValue(*tags)) info.tags.push_back(textOfValue(tag));
    }
    if (const Json* chapters = entry.find(kChaptersKey)) {
        for (const Json& saved : arrayOfValue(*chapters)) {
            if (!saved.asObject()) wrongType();
            Chapter chapter;
            if (const Json* title = saved.find(kTitleKey)) chapter.title = textOfValue(*title);
            if (const Json* artist = saved.find(kArtistKey)) chapter.artist = textOfValue(*artist);
            if (const Json* start = saved.find(kStartTimeKey)) chapter.startTime = numberOfValue(*start);
            if (const Json* end = saved.find(kEndTimeKey)) chapter.endTime = numberOfValue(*end);
            info.chapters.push_back(std::move(chapter));
        }
    }
    return info;
}

double lastAccessOf(const Json& entry) {
    const Json* access = entry.find(kLastAccessKey);
    return access ? access->numberAsDouble().value_or(0.0) : 0.0;
}

} // anonymous namespace

MetadataCache::MetadataCache(std::shared_ptr<Files> files, const std::shared_ptr<Executor>& executor,
                             std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, std::string folder,
                             path::Style style)
    : m_files(std::move(files))
    , m_clock(std::move(clock))
    , m_log(std::move(log))
    , m_folder(std::move(folder))
    , m_style(style)
    , m_lane(executor->makeLane(kLaneName, Priority::Default)) {
}

MetadataCache::~MetadataCache() {
    shutdown();
    m_lane->runAndWait([this] { m_save.reset(); });
}

void MetadataCache::initialize() {
    if (m_initialized) return;

    size_t count = 0;
    m_lane->runAndWait([&] {
        loadFromDisk();
        count = m_cache.size();
        m_initialized = true;
    });

    m_log->line("MetadataCache initialized with " + std::to_string(count) + " entries");
}

void MetadataCache::shutdown() {
    if (m_shutdown.exchange(true)) return;

    m_lane->runAndWait([this] {
        if (m_dirty) saveToDisk();
        m_cache.clear();
    });

    m_log->line("MetadataCache shutdown complete");
}

std::string MetadataCache::filePath() {
    m_files->makeFolder(m_folder, true);
    return path::join(m_folder, "metadata_cache.json", m_style);
}

void MetadataCache::loadFromDisk() {
    const auto data = m_files->read(filePath());
    if (!data) {
        m_log->line(data.error().kind == ErrorKind::NotFound ? "No existing metadata cache file" : "Failed to read metadata cache file");
        return;
    }

    const auto root = parseJson({reinterpret_cast<const char*>(data.value().data()), data.value().size()});
    if (!root || !root.value().asObject()) {
        m_log->line("Failed to parse metadata cache JSON");
        return;
    }

    // Version 0 -> 1: No schema changes, just set version
    // Future migrations would go here
    const Json* version = root.value().find(kVersionKey);
    const int loadedVersion = version ? integerOfValue(*version) : 0;
    if (loadedVersion != kCacheVersion) {
        m_log->line("Migrating metadata cache from version " + std::to_string(loadedVersion) + " to " +
                    std::to_string(kCacheVersion));
        m_dirty = true;  // Force save with new version
    }

    const Json* entries = root.value().find(kEntriesKey);
    if (!entries || !entries->asObject()) return;
    m_cache.clear();
    for (const auto& [key, entry] : *entries->asObject()) m_cache.emplace(withoutMark(key), entry);
}

void MetadataCache::saveToDisk() {
    Json::Object entries;
    entries.reserve(m_cache.size());
    for (const auto& [key, entry] : m_cache) entries.push_back({key, entry});
    Json root = Json::object();
    root.set(kVersionKey, Json::integer(kCacheVersion));
    root.set(kEntriesKey, Json::object(std::move(entries)));

    const std::string text = writeJson(root, {.pretty = true});
    if (m_files->write(filePath(), ByteView(reinterpret_cast<const uint8_t*>(text.data()), text.size()))) {
        m_dirty = false;
        m_log->line("Metadata cache saved: " + std::to_string(m_cache.size()) + " entries");
    } else {
        m_log->line("Failed to write metadata cache file");
    }
}

void MetadataCache::scheduleSave() {
    if (m_saveScheduled || m_shutdown) return;
    m_saveScheduled = true;

    m_save = m_lane->after(kSaveDelay, [this] {
        m_saveScheduled = false;
        if (m_dirty && !m_shutdown) saveToDisk();
    });
}

void MetadataCache::pruneIfNeeded() {
    if (m_cache.size() <= kMaxEntries) return;

    // Remove the entries used longest ago to get back under the limit, and some more to avoid frequent pruning
    std::vector<std::pair<double, Entries::iterator>> byAccess;
    byAccess.reserve(m_cache.size());
    for (auto it = m_cache.begin(); it != m_cache.end(); ++it) byAccess.emplace_back(lastAccessOf(it->second), it);
    std::stable_sort(byAccess.begin(), byAccess.end(), [](const auto& a, const auto& b) { return a.first < b.first; });

    const size_t toRemove = m_cache.size() - kMaxEntries + 100;
    for (size_t i = 0; i < toRemove; ++i) m_cache.erase(byAccess[i].second);

    m_log->line("Pruned " + std::to_string(toRemove) + " old metadata entries");
    m_dirty = true;
}

Json MetadataCache::entryFor(const TrackInfo& info) const {
    Json entry = Json::object();
    // What isn't UTF-8 is left out.
    const auto write = [&](const char* key, const std::string& value) {
        if (auto text = textOf(value)) entry.set(key, Json::string(std::move(*text)));
    };
    write(kInternalURLKey, info.internalURL);
    write(kWebURLKey, info.webURL);
    entry.set(kServiceKey, Json::integer(static_cast<int>(info.service)));
    write(kTitleKey, info.title);
    write(kArtistKey, info.artist);
    write(kAlbumKey, info.album);
    write(kUploaderKey, info.uploader);
    write(kDescriptionKey, info.description);
    entry.set(kDurationKey, savedNumber(info.duration));
    write(kThumbnailURLKey, info.thumbnailURL);
    write(kUploadDateKey, info.uploadDate);

    Json tags = Json::array();
    for (const auto& tag : info.tags) {
        auto text = textOf(tag);
        if (!text) throw std::invalid_argument("metadata cache: a tag that isn't UTF-8");
        tags.push(Json::string(std::move(*text)));
    }
    entry.set(kTagsKey, std::move(tags));

    // Chapters: a track played from the cached stream link has them only from here
    if (!info.chapters.empty()) {
        Json chapters = Json::array();
        for (const auto& chapter : info.chapters) {
            Json saved = Json::object();
            saved.set(kTitleKey, Json::string(textOf(chapter.title).value_or("")));
            saved.set(kArtistKey, Json::string(textOf(chapter.artist).value_or("")));
            saved.set(kStartTimeKey, savedNumber(chapter.startTime));
            saved.set(kEndTimeKey, savedNumber(chapter.endTime));
            chapters.push(std::move(saved));
        }
        entry.set(kChaptersKey, std::move(chapters));
    }

    entry.set(kLastAccessKey, Json::number(unixSeconds(m_clock->wall())));
    return entry;
}

void MetadataCache::touch(Json& entry) {
    entry.set(kLastAccessKey, Json::number(unixSeconds(m_clock->wall())));
    m_dirty = true;
    scheduleSave();
}

std::optional<TrackInfo> MetadataCache::get(const std::string& internalURL) {
    if (m_shutdown || !m_initialized || internalURL.empty()) return std::nullopt;
    const auto key = textOf(internalURL);
    if (!key) return std::nullopt;

    std::optional<Json> entry;
    m_lane->runAndWait([&] {
        const auto found = m_cache.find(*key);
        if (found == m_cache.end()) return;
        entry = found->second;
        if (entry->asObject()) touch(found->second);
    });
    if (!entry) return std::nullopt;
    return infoOf(*entry);  // here, so that what it throws reaches the caller
}

void MetadataCache::set(const std::string& internalURL, const TrackInfo& info) {
    store(internalURL, info, false);
}

void MetadataCache::setIfAbsent(const std::string& internalURL, const TrackInfo& info) {
    store(internalURL, info, true);
}

void MetadataCache::store(const std::string& internalURL, const TrackInfo& info, bool keepExisting) {
    if (m_shutdown || !m_initialized || internalURL.empty()) return;
    auto key = textOf(internalURL);
    if (!key) return;

    m_lane->post([this, key = std::move(*key), entry = entryFor(info), keepExisting] {
        const auto existing = m_cache.find(key);
        if (keepExisting && existing != m_cache.end()) {
            touch(existing->second);
            return;
        }
        m_cache.insert_or_assign(key, entry);
        m_dirty = true;
        pruneIfNeeded();
        scheduleSave();
    });
}

void MetadataCache::remove(const std::string& internalURL) {
    if (m_shutdown || internalURL.empty()) return;
    auto key = textOf(internalURL);
    if (!key) return;

    m_lane->post([this, key = std::move(*key)] {
        m_cache.erase(key);
        m_dirty = true;
        scheduleSave();
    });
}

void MetadataCache::clear() {
    if (m_shutdown) return;

    m_lane->post([this] {
        m_cache.clear();
        m_dirty = true;
        saveToDisk();
    });

    m_log->line("MetadataCache cleared");
}

size_t MetadataCache::size() {
    if (m_shutdown) return 0;

    size_t count = 0;
    m_lane->runAndWait([&] { count = m_cache.size(); });
    return count;
}

uint64_t MetadataCache::diskUsage() {
    const auto info = m_files->stat(filePath());
    return info ? info.value().size : 0;
}

void MetadataCache::flush() {
    if (m_shutdown) return;

    m_lane->runAndWait([this] {
        if (m_dirty) saveToDisk();
    });
}

JL_COMPONENT_END
