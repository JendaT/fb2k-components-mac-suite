#include "biography/FactValues.h"
#include "biography/ReplyValues.h"
JL_COMPONENT_BEGIN(biography)
namespace {
void put(Json& in, const char* key, const std::string& text) { if (!text.empty()) in.set(key, Json::string(text)); }

void put(Json& in, const Credit& c) {
    put(in, "author", c.author);
    put(in, "licence", c.licence);
    put(in, "licenceUrl", c.licenceUrl);
    put(in, "pageUrl", c.pageUrl);
    if (c.shortened) in.set("shortened", Json::boolean(true));
}

Credit creditIn(const Json& in) {
    const Json* shortened = in.find("shortened");
    return {in.stringOr("author"), in.stringOr("licence"), in.stringOr("licenceUrl"), in.stringOr("pageUrl"), shortened && shortened->asBool().value_or(false)};
}

std::optional<std::string> maybeText(const Json& in, std::string_view key) {
    const std::string* s = textIn(in, key);
    return s && !s->empty() ? std::optional(*s) : std::nullopt;
}
double numberIn(const Json& in, std::string_view key) { const Json* value = in.find(key); return value ? value->asDouble().value_or(0) : 0; }
}

LastFmFact lastFmFact(const Biography& b) {
    LastFmFact out{.name = b.artistName, .text = b.biography.value_or(""), .tags = b.tags.value_or(std::vector<std::string>()), .similar = {}};
    if (out.text.empty()) out.text = b.summary.value_or("");
    if (b.similar) for (const SimilarArtist& s : *b.similar) out.similar.push_back({.name = s.name, .thumbnailUrl = {}, .mbid = s.mbid});
    return out;
}

Json write(const LastFmFact& fact) {
    Json out = Json::object();
    out.set("name", Json::string(fact.name));
    put(out, "text", fact.text);
    if (!fact.tags.empty()) {
        Json all = Json::array();
        for (const std::string& tag : fact.tags) all.push(Json::string(tag));
        out.set("tags", std::move(all));
    }
    if (!fact.similar.empty()) {
        Json all = Json::array();
        for (const SimilarArtist& s : fact.similar) {
            Json one = Json::object();
            one.set("name", Json::string(s.name));
            if (s.mbid) put(one, "mbid", *s.mbid);
            all.push(std::move(one));
        }
        out.set("similar", std::move(all));
    }
    return out;
}

LastFmFact readLastFmFact(const Json& value) {
    LastFmFact out{.name = value.stringOr("name"), .text = value.stringOr("text"), .tags = {}, .similar = {}};
    if (const Json::Array* all = arrayIn(value, "tags")) for (const Json& tag : *all) if (const std::string* s = tag.asString()) out.tags.push_back(*s);
    if (const Json::Array* all = arrayIn(value, "similar"))
        for (const Json& one : *all) if (const auto name = maybeText(one, "name")) out.similar.push_back({.name = *name, .thumbnailUrl = {}, .mbid = maybeText(one, "mbid")});
    return out;
}

Json write(const ImagesFact& fact) {
    Json images = Json::array();
    for (const ArtistImage& image : fact.images) {
        Json one = Json::object();
        one.set("url", Json::string(image.url));
        if (image.thumbnailUrl) put(one, "thumbnail", *image.thumbnailUrl);
        one.set("type", Json::integer(static_cast<std::int64_t>(image.type)));
        if (image.likes != 0) one.set("likes", Json::integer(image.likes));
        if (image.originalSize != Size()) {
            one.set("width", Json::number(image.originalSize.w));
            one.set("height", Json::number(image.originalSize.h));
        }
        put(one, image.credit);
        images.push(std::move(one));
    }
    Json out = Json::object();
    if (fact.mbid) put(out, "mbid", *fact.mbid);
    out.set("images", std::move(images));
    return out;
}

ImagesFact readImagesFact(const Json& value, BiographySource source) {
    ImagesFact out{.images = {}, .mbid = maybeText(value, "mbid")};
    const Json::Array* all = arrayIn(value, "images");
    if (!all) return out;
    for (const Json& one : *all) {
        const auto url = maybeText(one, "url");
        if (!url) continue;
        out.images.push_back({.url = *url, .thumbnailUrl = maybeText(one, "thumbnail"), .type = static_cast<ArtistImageType>(one.intOr("type", 0)), .source = source,
                              .likes = one.intOr("likes", 0), .originalSize = {numberIn(one, "width"), numberIn(one, "height")}, .credit = creditIn(one)});
    }
    return out;
}

Json write(const TextFact& fact) {
    Json out = Json::object();
    put(out, "text", fact.text);
    put(out, fact.credit);
    return out;
}

TextFact readTextFact(const Json& value) { return {value.stringOr("text"), creditIn(value)}; }
JL_COMPONENT_END
