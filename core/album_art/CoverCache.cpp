#include "album_art/CoverCache.h"
#include "common/Json.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>
#include <map>
#include <ranges>

JL_COMPONENT_BEGIN(album_art)

namespace {

// "<64 hex digits>.jpg": nothing else in the folder is read or removed.
bool isPictureName(std::string_view name) {
    constexpr std::size_t kDigits = 64;
    return name.size() == kDigits + 4 && (name.ends_with(".jpg") || name.ends_with(".png")) &&
           std::ranges::all_of(name.substr(0, kDigits), [](char c) { return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'); });
}

std::string pictureName(const std::string& key, PictureFormat format) {
    return hexLower(sha256({reinterpret_cast<const std::uint8_t*>(key.data()), key.size()})) + "." + pictureExtension(format);
}

Json jsonOf(const ShownCover& c) {
    Json j = Json::object();
    j.set("track", Json::string(c.location));
    j.set("subsong", Json::integer(c.subsong));
    j.set("key", Json::string(c.key));
    j.set("album", Json::string(c.album));
    j.set("source", Json::string(c.source));
    j.set("when", Json::string(iso8601(c.when)));
    j.set("width", Json::integer(num::toInt64(c.pixels.w)));
    j.set("height", Json::integer(num::toInt64(c.pixels.h)));
    j.set("file", Json::string(c.file));
    j.set("bytes", Json::integer(static_cast<std::int64_t>(c.size)));
    return j;
}

std::optional<ShownCover> shownOf(const Json& j) {
    ShownCover c;
    c.location = j.stringOr("track");
    c.subsong = static_cast<std::uint32_t>(j.intOr("subsong", 0));
    c.key = j.stringOr("key");
    c.album = j.stringOr("album");
    c.source = j.stringOr("source");
    c.when = parseIso8601(j.stringOr("when")).value_or(WallTime{});
    c.pixels = {static_cast<double>(j.intOr("width", 0)), static_cast<double>(j.intOr("height", 0))};
    c.file = j.stringOr("file");
    c.size = static_cast<std::uint64_t>(std::max<std::int64_t>(0, j.intOr("bytes", 0)));
    return c.location.empty() || c.key.empty() ? std::nullopt : std::optional(std::move(c));
}

bool isIn(const ShownCover& cover, const std::string& folder) { return text::normalize(cover.folder(), text::Form::Composed) == text::normalize(folder, text::Form::Composed); }

std::uint64_t sizeOf(const std::vector<ShownCover>& covers) {
    std::uint64_t all = 0;
    for (const ShownCover& c : covers) all += c.size;
    return all;
}

}  // namespace

std::string ShownCover::folder() const { return siblingOf(location, ""); }

void CoverCache::load() {
    if (std::exchange(asked_, true)) return;
    const Result<Bytes> data = files_->read(indexFile());
    if (!data && data.error().kind != ErrorKind::NotFound) return;
    const Result<std::vector<FolderEntry>> listed = files_->list(folder_);
    if (!listed) return;
    std::map<std::string, std::uint64_t> there;
    for (const FolderEntry& e : listed.value()) if (e.info.type == FileInfo::Type::File && isPictureName(e.name)) there[e.name] = e.info.size;

    std::vector<ShownCover> covers;
    const Result<Json> all = data ? parseJson(std::string_view(reinterpret_cast<const char*>(data.value().data()), data.value().size())) : Result<Json>(Error{});
    if (const Json::Array* const list = all ? all.value().asArray() : nullptr) {
        for (const Json& one : *list) {
            std::optional<ShownCover> cover = shownOf(one);
            const auto file = cover ? there.find(cover->file) : there.end();
            if (file == there.end() || file->second != cover->size) continue;
            there.erase(file);
            covers.push_back(std::move(*cover));
        }
    }
    for (const auto& [name, size] : there) files_->remove(path::join(folder_, name, style_));
    removeLeftovers(*files_, folder_, clock_->wall(), style_);
    std::lock_guard lock(mutex_);
    covers_ = std::move(covers);
}

Status CoverCache::writeIndex(const std::vector<ShownCover>& covers) {
    Json list = Json::array();
    for (const ShownCover& c : covers) list.push(jsonOf(c));
    const std::string text = writeJson(list, {.pretty = true, .escapeSlashes = false});
    return files_->write(indexFile(), {reinterpret_cast<const std::uint8_t*>(text.data()), text.size()});
}

// The index goes first: a picture that it doesn't name is removed at the next start, should this end in between.
void CoverCache::drop(const std::function<bool(const ShownCover&)>& which) {
    load();
    std::vector<ShownCover> stay, go;
    for (ShownCover& c : all()) (which(c) ? go : stay).push_back(std::move(c));
    if (go.empty()) return;
    (void)writeIndex(stay);                                        // it may name pictures that are gone
    {
        std::lock_guard lock(mutex_);
        covers_ = std::move(stay);
    }
    for (const ShownCover& c : go) files_->remove(pathOf(c));
}

Status CoverCache::add(ShownCover cover, const Picture& picture) {
    load();
    cover.pixels = picture.pixels;
    cover.size = picture.bytes->size();
    cover.file = pictureName(cover.key, picture.format);
    if (cover.size > most_) return Error{ErrorKind::TooLarge};
    drop([&](const ShownCover& c) { return c.key == cover.key; });
    if (const Status made = files_->makeFolder(folder_, true); !made) return made.error();
    if (const Status written = files_->write(pathOf(cover), *picture.bytes); !written) return written.error();
    std::vector<ShownCover> covers = all();
    covers.push_back(cover);
    std::vector<ShownCover> go;
    for (std::uint64_t size = sizeOf(covers); size > most_; covers.erase(covers.begin())) {
        size -= covers.front().size;
        go.push_back(covers.front());
    }
    if (const Status written = writeIndex(covers); !written) {
        files_->remove(pathOf(cover));
        return written.error();
    }
    {
        std::lock_guard lock(mutex_);
        covers_ = std::move(covers);
    }
    for (const ShownCover& c : go) files_->remove(pathOf(c));
    return std::monostate{};
}

void CoverCache::removeIn(const std::string& folder) {
    drop([&](const ShownCover& c) { return isIn(c, folder); });
}

std::vector<ShownCover> CoverCache::clear() {
    load();
    std::vector<ShownCover> gone = all();
    drop([](const ShownCover&) { return true; });
    return gone;
}

std::optional<ShownCover> CoverCache::find(const std::string& key) const {
    std::lock_guard lock(mutex_);
    const auto found = std::ranges::find(covers_, key, &ShownCover::key);
    return found == covers_.end() ? std::nullopt : std::optional(*found);
}

std::optional<ShownCover> CoverCache::latestIn(const std::string& folder) const {
    std::lock_guard lock(mutex_);
    for (const ShownCover& c : std::views::reverse(covers_)) if (isIn(c, folder)) return c;
    return std::nullopt;
}

std::vector<ShownCover> CoverCache::all() const {
    std::lock_guard lock(mutex_);
    return covers_;
}

std::uint64_t CoverCache::size() const {
    std::lock_guard lock(mutex_);
    return sizeOf(covers_);
}

std::string CoverCache::pathOf(const ShownCover& cover) const { return path::join(folder_, cover.file, style_); }

std::optional<Bytes> CoverCache::read(const ShownCover& cover) {
    Result<Bytes> data = files_->read(pathOf(cover), cover.size);
    if (data && data.value().size() == cover.size) return std::move(data.value());
    std::lock_guard lock(mutex_);
    // Unless another picture has taken its place meanwhile.
    std::erase_if(covers_, [&](const ShownCover& c) { return c.file == cover.file && c.when == cover.when; });
    return std::nullopt;
}

bool isLeftAlone(const ShownCover& cover, const CoverLog& covers) { return covers.isLeftAlone(cover.key) || covers.isLeftAlone(albumKey(cover.folder(), cover.album)); }

std::optional<ShownCover> coverToShow(const TrackInfo& track, const CoverCache& shown, const CoverLog& covers, SettingsStore& settings, path::Style style) {
    if (storedAutoMode(settings) == AutoMode::Off) return std::nullopt;
    std::optional<ShownCover> cover = shown.find(albumKey(siblingOf(track.location, "", style), track.album));
    return cover && isLeftAlone(*cover, covers) ? std::nullopt : cover;
}

std::string shownLine(const ShownCover& cover) { return "Cover from " + cover.source + ", " + sizeText(cover.pixels) + ", not saved"; }

JL_COMPONENT_END
