#include "biography/LastFmReply.h"
#include "biography/ApiConstants.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
#include <algorithm>
#include <ranges>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::size_t kLongestText = 50000;

std::string_view withoutReadMore(std::string_view s) {
    const auto all = text::findAll(s, "Read more on Last.fm", text::FoldCase);
    return all.empty() ? s : text::trim(s.substr(0, all.back().at));
}

// "<", at least one other character, ">". A "<" without that stays.
std::string withoutTags(std::string_view s) {
    std::string out;
    for (std::size_t i = 0; i < s.size();) {
        const std::size_t open = std::min(s.find('<', i), s.size());
        out.append(s, i, open - i);
        const std::size_t close = s.find('>', open);
        if (close == s.npos) return out.append(s, open);
        i = open + 1;
        if (close == i) out += '<';
        else i = close + 1;
    }
    return out;
}

// A field that is missing is fine, one that has another type isn't.
struct Reader {
    bool ok = true;
    const std::string* text(const Json& object, std::string_view key) {
        const Json* value = object.find(key);
        if (!value) return nullptr;
        ok = ok && value->asString();
        return value->asString();
    }
    std::int64_t count(const Json& object, std::string_view key) {
        const auto value = countIn(object, key);
        ok = ok && (value || !object.find(key));
        return value.value_or(0);
    }
    bool object(const Json& value) { ok = ok && value.asObject(); return ok; }
};

std::optional<std::string> notEmpty(const std::string* s) { return s && !s->empty() ? std::optional(*s) : std::nullopt; }

// The last one that is an address: they go from small to large.
std::optional<std::string> largestImage(const Json& artist, Reader& read) {
    const Json::Array* images = arrayIn(artist, "image");
    if (!images) return std::nullopt;
    for (const Json& image : std::views::reverse(*images)) {
        if (!read.object(image)) return std::nullopt;
        const std::string* address = read.text(image, "#text");
        if (!address || address->empty()) continue;
        if (auto url = url::cleanLikeNSURL(*address)) return url;
    }
    return std::nullopt;
}

std::optional<std::string> mediumImage(const Json& artist, Reader& read) {
    const Json::Array* images = arrayIn(artist, "image");
    if (!images) return std::nullopt;
    for (const Json& image : *images) {
        if (!read.object(image)) return std::nullopt;
        const std::string* size = read.text(image, "size");
        if (!size || *size != "medium") continue;
        const auto address = notEmpty(read.text(image, "#text"));
        return address ? url::cleanLikeNSURL(*address) : std::nullopt;
    }
    return std::nullopt;
}
}

std::string cleanBiographyText(std::string_view text) {
    std::string s(text::prefixUtf16(text, kLongestText));
    // Entities before tags, so that no "&lt;script&gt;" comes through; "&amp;lt;" is one of them.
    constexpr std::pair<std::string_view, std::string_view> entities[] = {
        {"&amp;", "&"}, {"&lt;", "<"}, {"&gt;", ">"}, {"&quot;", "\""}, {"&#39;", "'"}, {"&nbsp;", " "}};
    for (const auto& [entity, character] : entities) s = text::replaceLikeNSString(s, entity, character);
    return std::string(withoutReadMore(text::trim(withoutTags(s))));
}

bool mixesArtists(std::string_view text) {
    constexpr std::size_t kStart = 1000, kSentence = 120;          // UTF-16 units, bytes
    const std::string start = text::lower(text::prefixUtf16(text, kStart));
    const auto has = [](std::string_view s, std::initializer_list<std::string_view> words) {
        return std::ranges::any_of(words, [&](std::string_view w) { return s.find(w) != s.npos; });
    };
    for (const std::string_view opening : {"there are ", "there is more than one ", "there's more than one "}) {
        for (std::size_t at = start.find(opening); at != start.npos; at = start.find(opening, at + 1)) {
            std::string_view sentence = std::string_view(start).substr(at, kSentence);
            sentence = sentence.substr(0, sentence.find_first_of(".\n"));
            if (has(sentence, {"artist", "band", "group", "act ", "acts ", "musician", "project", "producer"}) && has(sentence, {" name", " called", " known as"})) return true;
        }
    }
    return false;
}

std::optional<Biography> readLastFmArtist(const Json& artist, std::string_view askedFor, WallTime now) {
    Reader read;
    if (!read.object(artist)) return std::nullopt;
    Biography b{.source = BiographySource::LastFm, .fetchedAt = now};
    b.artistName = notEmpty(read.text(artist, "name")).value_or(std::string(askedFor));
    b.mbid = notEmpty(read.text(artist, "mbid"));
    b.language = "en";

    if (const Json* bio = artist.find("bio"); bio && read.object(*bio)) {
        if (const auto content = notEmpty(read.text(*bio, "content"))) b.biography = cleanBiographyText(*content);
        if (const auto summary = notEmpty(read.text(*bio, "summary"))) b.summary = cleanBiographyText(*summary);
    }

    const Json* tags = artist.find("tags");
    if (const Json::Array* names = tags ? arrayIn(*tags, "tag") : nullptr; names && !names->empty()) {
        b.tags.emplace();
        for (const Json& tag : *names) if (const std::string* name = textIn(tag, "name")) b.tags->push_back(*name);
    }

    // The star that stands for "no picture" isn't one.
    if (auto image = largestImage(artist, read); image && image->find(kLastFmPlaceholderHash) == image->npos) {
        b.imageUrl = std::move(image);
        b.imageSource = BiographySource::LastFm;
    }

    if (const Json* stats = artist.find("stats"); stats && read.object(*stats)) {
        b.listeners = read.count(*stats, "listeners");
        b.playcount = read.count(*stats, "playcount");
    }

    const Json* similar = artist.find("similar");
    if (const Json::Array* others = similar ? arrayIn(*similar, "artist") : nullptr; others && !others->empty()) {
        b.similar.emplace();
        for (const Json& other : *others) {
            if (!read.object(other)) return std::nullopt;
            const auto name = notEmpty(read.text(other, "name"));
            if (!name) continue;
            SimilarArtist one{.name = *name, .thumbnailUrl = mediumImage(other, read)};
            if (const std::string* mbid = textIn(other, "mbid")) one.mbid = *mbid;
            b.similar->push_back(std::move(one));
        }
    }
    return read.ok ? std::optional(std::move(b)) : std::nullopt;
}
JL_COMPONENT_END
