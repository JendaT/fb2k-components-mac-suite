#include "album_art/CoverLog.h"
#include "album_art/CoverCheck.h"
#include "common/Json.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>
#include <ranges>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr int kMostDamaged = 100;                                  // files put aside

// A name and nothing else: what is read from the file goes into paths.
bool isName(const std::string& s) { return !s.empty() && s != "." && s != ".." && s.find_first_of("/\\") == s.npos; }

Json jsonOf(const SavedCover& c) {
    Json j = Json::object();
    j.set("id", Json::string(c.id));
    j.set("track", Json::string(c.location));
    j.set("subsong", Json::integer(c.subsong));
    j.set("artist", Json::string(c.artist));
    j.set("album", Json::string(c.album));
    j.set("type", Json::string(remoteTypeFileName(c.type)));
    j.set("file", Json::string(c.file));
    j.set("bytes", Json::integer(static_cast<std::int64_t>(c.size)));
    j.set("sha256", Json::string(c.hash));
    j.set("width", Json::integer(num::toInt64(c.pixels.w)));
    j.set("height", Json::integer(num::toInt64(c.pixels.h)));
    j.set("source", Json::string(c.source));
    j.set("level", Json::integer(static_cast<int>(c.level)));
    j.set("by", Json::integer(static_cast<int>(c.by)));
    j.set("when", Json::string(iso8601(c.when)));
    if (c.old.empty()) return j;
    Json old = Json::array();
    for (const SavedCover::Old& o : c.old) {
        Json one = Json::object();
        one.set("name", Json::string(o.name));
        one.set(o.trash ? "trash" : "now", Json::string(o.now));
        old.push(std::move(one));
    }
    j.set("moved", std::move(old));
    return j;
}

// Nothing if it can't be used for an Undo.
std::optional<SavedCover> savedOf(const Json& j) {
    SavedCover c;
    c.id = j.stringOr("id");
    c.location = j.stringOr("track");
    c.subsong = static_cast<std::uint32_t>(j.intOr("subsong", 0));
    c.artist = j.stringOr("artist");
    c.album = j.stringOr("album");
    c.type = RemoteType::Other;
    for (int t = 0; t < static_cast<int>(RemoteType::Other); ++t) if (j.stringOr("type") == remoteTypeFileName(static_cast<RemoteType>(t))) c.type = static_cast<RemoteType>(t);
    c.file = j.stringOr("file");
    c.size = static_cast<std::uint64_t>(j.intOr("bytes", 0));
    c.hash = j.stringOr("sha256");
    c.pixels = {static_cast<double>(j.intOr("width", 0)), static_cast<double>(j.intOr("height", 0))};
    c.source = j.stringOr("source");
    c.level = static_cast<MatchLevel>(std::clamp<std::int64_t>(j.intOr("level", static_cast<int>(MatchLevel::Possible)), 0, static_cast<int>(MatchLevel::Wrong)));
    c.by = j.intOr("by", 0) == static_cast<int>(SavedBy::Automatic) ? SavedBy::Automatic : SavedBy::Hand;
    c.when = parseIso8601(j.stringOr("when")).value_or(WallTime{});
    if (c.id.empty() || c.location.empty() || !isName(c.file) || c.hash.empty()) return std::nullopt;
    const Json* const old = j.find("moved");
    if (!old) return c;
    if (!old->asArray()) return std::nullopt;
    for (const Json& one : *old->asArray()) {
        SavedCover::Old o{.name = one.stringOr("name"), .now = one.stringOr("now"), .trash = false};
        if (o.now.empty()) o = {.name = std::move(o.name), .now = one.stringOr("trash"), .trash = true};
        if (!isName(o.name) || o.now.empty() || (!o.trash && !isName(o.now))) return std::nullopt;   // the old picture would be lost without a word
        c.old.push_back(std::move(o));
    }
    return c;
}

}  // namespace

std::string SavedCover::folder() const { return siblingOf(location, ""); }

SavedCover savedCoverOf(const TrackInfo& track, const RemoteArtwork& artwork, const Picture& picture, const SaveReport& report, SavedBy by, WallTime when, path::Style style) {
    SavedCover c;
    c.id = Uuid::random().text(false);
    c.location = track.location;
    c.subsong = track.subsong;
    c.artist = track.albumArtist;
    c.album = track.album;
    c.type = artwork.type;
    c.file = path::fileName(report.path, style);
    c.size = picture.bytes->size();
    c.hash = hexLower(sha256(*picture.bytes));
    c.pixels = picture.pixels;
    c.source = artwork.sourceName;
    c.level = artwork.match.level;
    c.by = by;
    c.when = when;
    for (const Moved& m : report.moved) c.old.push_back({std::string(path::fileName(m.from, style)), m.trash ? m.to : std::string(path::fileName(m.to, style)), m.trash});
    return c;
}

std::string albumKey(const std::string& folder, const std::string& album) {
    const std::string key = matchKey(album);
    return text::normalize(folder, text::Form::Composed) + "\n" + (key.empty() ? album : key);
}

Status CoverLog::load() {
    if (!std::exchange(asked_, true)) {
        const Status done = read();
        if (!done) unusable_ = done.error();
        {
            std::lock_guard lock(mutex_);
            usable_ = static_cast<bool>(done);
        }
        tell();
    }
    return unusable_ ? Status(*unusable_) : Status(std::monostate{});
}

Status CoverLog::read() {
    const Result<Bytes> data = files_->read(file_);
    if (!data) return data.error().kind == ErrorKind::NotFound ? Status(std::monostate{}) : Status(data.error());
    const Result<Json> all = parseJson(std::string_view(reinterpret_cast<const char*>(data.value().data()), data.value().size()));
    const Json* const saved = all ? all.value().find("saved") : nullptr;
    const Json* const tried = all ? all.value().find("tried") : nullptr;
    const Json* const left = all ? all.value().find("undone") : nullptr;
    if (!saved || !saved->asArray() || !tried || !tried->asObject() || !left || !left->asArray()) {
        const std::string folder = path::parent(file_, style_), name(path::stem(file_, style_));
        Status renamed = std::monostate{};
        for (int n = 1; n <= kMostDamaged; ++n) {
            renamed = files_->rename(file_, path::join(folder, name + "-damaged" + (n > 1 ? "-" + std::to_string(n) : "") + ".json", style_), false);
            if (renamed || renamed.error().kind != ErrorKind::Exists) break;
        }
        return renamed;
    }
    std::lock_guard lock(mutex_);
    for (const Json& one : *saved->asArray()) if (auto cover = savedOf(one)) saved_.push_back(std::move(*cover));
    for (const Json::Member& m : *tried->asObject()) {
        const auto when = parseIso8601(m.value.stringOr("when"));
        const Json* const sources = m.value.find("sources");
        if (!when || !sources || !sources->asArray()) continue;    // it is only tried again
        Tried t{.when = *when, .sources = {}, .smallest = static_cast<int>(m.value.intOr("smallest", 0))};
        for (const Json& s : *sources->asArray()) if (s.asString()) t.sources.insert(*s.asString());
        tried_[m.key] = std::move(t);
    }
    for (const Json& key : *left->asArray()) if (key.asString()) leftAlone_.insert(*key.asString());
    return std::monostate{};
}

Status CoverLog::write() {
    if (unusable_) {
        tell();
        return *unusable_;
    }
    Json all = Json::object();
    {
        std::lock_guard lock(mutex_);
        Json saved = Json::array(), left = Json::array();
        Json::Object tried;
        for (const SavedCover& c : saved_) saved.push(jsonOf(c));
        for (const auto& [key, t] : tried_) {
            Json one = Json::object(), sources = Json::array();
            for (const std::string& s : t.sources) sources.push(Json::string(s));
            one.set("when", Json::string(iso8601(t.when)));
            one.set("sources", std::move(sources));
            one.set("smallest", Json::integer(t.smallest));
            tried.push_back({key, std::move(one)});
        }
        for (const std::string& key : leftAlone_) left.push(Json::string(key));
        all.set("saved", std::move(saved));
        all.set("tried", Json::object(std::move(tried)));
        all.set("undone", std::move(left));
    }
    const std::string text = writeJson(all, {.pretty = true, .escapeSlashes = false});
    Status done = files_->makeFolder(path::parent(file_, style_), true);
    if (done) done = files_->write(file_, {reinterpret_cast<const std::uint8_t*>(text.data()), text.size()}, {.flush = true});
    {
        std::lock_guard lock(mutex_);
        usable_ = static_cast<bool>(done);
    }
    tell();
    return done;
}

void CoverLog::tell() {
    executor_->postMain([this] { changed_.notify(); });
}

Status CoverLog::add(SavedCover cover) {
    (void)load();
    {
        std::lock_guard lock(mutex_);
        saved_.push_back(std::move(cover));
        if (saved_.size() > kMostSaved) saved_.erase(saved_.begin(), saved_.end() - static_cast<std::ptrdiff_t>(kMostSaved));
    }
    return write();
}

Status CoverLog::undone(const std::string& id) {
    (void)load();
    {
        std::lock_guard lock(mutex_);
        const auto found = std::ranges::find(saved_, id, &SavedCover::id);
        if (found != saved_.end()) {
            if (found->type == RemoteType::Front) leftAlone_.insert(albumKey(found->folder(), found->album));
            saved_.erase(found);
        }
    }
    return write();
}

Status CoverLog::noteTried(const std::string& key, Tried tried) {
    (void)load();
    {
        std::lock_guard lock(mutex_);
        std::erase_if(tried_, [&](const auto& t) { return t.second.when + kTriedFor < tried.when; });
        tried_[key] = std::move(tried);
    }
    return write();
}

bool CoverLog::usable() const {
    std::lock_guard lock(mutex_);
    return usable_;
}

std::vector<SavedCover> CoverLog::saved() const {
    std::lock_guard lock(mutex_);
    return {saved_.rbegin(), saved_.rend()};
}

std::optional<SavedCover> CoverLog::find(const std::string& id) const {
    std::lock_guard lock(mutex_);
    const auto found = std::ranges::find(saved_, id, &SavedCover::id);
    return found == saved_.end() ? std::nullopt : std::optional(*found);
}

std::optional<SavedCover> CoverLog::latestIn(const std::string& folder, std::optional<RemoteType> type) const {
    const std::string wanted = text::normalize(folder, text::Form::Composed);
    std::lock_guard lock(mutex_);
    for (const SavedCover& c : std::views::reverse(saved_)) if ((!type || c.type == *type) && text::normalize(c.folder(), text::Form::Composed) == wanted) return c;
    return std::nullopt;
}

bool CoverLog::isLeftAlone(const std::string& key) const {
    std::lock_guard lock(mutex_);
    return leftAlone_.contains(key);
}

bool CoverLog::wasTried(const std::string& key, const std::set<std::string>& sources, int smallest, WallTime now) const {
    std::lock_guard lock(mutex_);
    const auto found = tried_.find(key);
    if (found == tried_.end()) return false;
    const Tried& t = found->second;
    const auto ago = now > t.when ? now - t.when : t.when - now;   // the clock may have been set back
    return ago < kTriedFor && smallest >= t.smallest && std::ranges::includes(t.sources, sources);
}

std::string sizeText(Size pixels) { return num::fixed(pixels.w, 0) + " x " + num::fixed(pixels.h, 0); }

std::string savedLine(const SavedCover& cover) {
    const std::string what = cover.type == RemoteType::Front ? "Cover" : remoteTypeDisplayName(cover.type);
    return what + " saved" + (cover.source.empty() ? "" : " from " + cover.source) + ", " + sizeText(cover.pixels);
}

std::vector<SavedRow> savedRows(const CoverLog& covers, const LocalCalendar& calendar) {
    std::vector<SavedRow> rows;
    for (const SavedCover& c : covers.saved()) {
        SavedRow row{.id = c.id, .album = c.artist.empty() ? c.album : c.artist + " - " + c.album, .source = c.source, .size = sizeText(c.pixels), .time = calendar.displayDate(c.when), .tip = {}};
        if (c.album.empty()) row.album = c.file;
        else if (c.type != RemoteType::Front) row.album += " (" + c.file + ")";
        row.tip = c.file + (c.by == SavedBy::Automatic ? ", saved automatically" : ", saved by you");
        rows.push_back(std::move(row));
    }
    return rows;
}

JL_COMPONENT_END
