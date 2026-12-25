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
Json textsJson(const std::vector<std::string>& texts) {
    Json all = Json::array();
    for (const std::string& s : texts) all.push(Json::string(s));
    return all;
}
std::vector<std::string> textsIn(const Json& in, std::string_view key) {
    std::vector<std::string> out;
    if (const Json::Array* all = arrayIn(in, key)) for (const Json& one : *all) if (const std::string* s = one.asString()) out.push_back(*s);
    return out;
}
double numberIn(const Json& in, std::string_view key) { const Json* value = in.find(key); return value ? value->asDouble().value_or(0) : 0; }
}

LastFmFact lastFmFact(const Biography& b) {
    LastFmFact out{.name = b.artistName, .text = b.biography.value_or(""), .pageUrl = b.pageUrl.value_or(""), .tags = b.tags.value_or(std::vector<std::string>()), .similar = {}};
    if (out.text.empty()) out.text = b.summary.value_or("");
    if (b.similar) for (const SimilarArtist& s : *b.similar) out.similar.push_back({.name = s.name, .thumbnailUrl = {}, .mbid = s.mbid});
    return out;
}

Json write(const LastFmFact& fact) {
    Json out = Json::object();
    out.set("name", Json::string(fact.name));
    put(out, "text", fact.text);
    put(out, "pageUrl", fact.pageUrl);
    if (!fact.tags.empty()) out.set("tags", textsJson(fact.tags));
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
    LastFmFact out{.name = value.stringOr("name"), .text = value.stringOr("text"), .pageUrl = value.stringOr("pageUrl"), .tags = textsIn(value, "tags"), .similar = {}};
    if (const Json::Array* all = arrayIn(value, "similar"))
        for (const Json& one : *all) if (const auto name = maybeText(one, "name")) out.similar.push_back({.name = *name, .thumbnailUrl = {}, .mbid = maybeText(one, "mbid")});
    return out;
}

Json write(const std::vector<ArtistImage>& images) {
    Json all = Json::array();
    for (const ArtistImage& image : images) {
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
        all.push(std::move(one));
    }
    Json out = Json::object();
    out.set("images", std::move(all));
    return out;
}

std::vector<ArtistImage> readImages(const Json& value, BiographySource source) {
    std::vector<ArtistImage> out;
    const Json::Array* all = arrayIn(value, "images");
    if (!all) return out;
    for (const Json& one : *all) {
        const auto url = maybeText(one, "url");
        if (!url) continue;
        out.push_back({.url = *url, .thumbnailUrl = maybeText(one, "thumbnail"), .type = static_cast<ArtistImageType>(one.intOr("type", 0)), .source = source,
                       .likes = one.intOr("likes", 0), .originalSize = {numberIn(one, "width"), numberIn(one, "height")}, .credit = creditIn(one)});
    }
    return out;
}

Json write(const AudioDbArtist& artist) {
    Json out = write(artist.images), texts = Json::array();
    for (const ArtistText& text : artist.texts) texts.push(write(text));
    out.set("texts", std::move(texts));
    if (artist.mbid) put(out, "mbid", *artist.mbid);
    return out;
}

AudioDbArtist readAudioDbArtist(const Json& value) {
    AudioDbArtist out{.images = readImages(value, BiographySource::AudioDb), .texts = {}, .mbid = maybeText(value, "mbid")};
    if (const Json::Array* all = arrayIn(value, "texts"))
        for (const Json& one : *all) if (ArtistText text = readText(one, BiographySource::AudioDb); !text.text.empty()) out.texts.push_back(std::move(text));
    return out;
}

Json write(const DeezerArtist& artist) {
    Json out = write(artist.images);
    put(out, "id", artist.id);
    return out;
}

DeezerArtist readDeezerArtist(const Json& value) { return {value.stringOr("id"), readImages(value, BiographySource::Deezer)}; }

Json write(const ArtistText& text) {
    Json out = Json::object();
    put(out, "text", text.text);
    put(out, "language", text.language);
    put(out, text.credit);
    return out;
}

ArtistText readText(const Json& value, BiographySource source) {
    return {.source = source, .language = value.stringOr("language"), .text = value.stringOr("text"), .credit = creditIn(value)};
}

Json write(const ArtistLinks& links) {
    Json out = Json::object(), pages = Json::array();
    put(out, "wikidata", links.wikidata);
    out.set("deezer", textsJson(links.deezer));
    put(out, "lastFm", links.lastFm);
    out.set("names", textsJson(links.names));
    for (const ArtistLink& page : links.pages) {
        Json one = Json::object();
        one.set("title", Json::string(page.title));
        one.set("url", Json::string(page.url));
        pages.push(std::move(one));
    }
    out.set("pages", std::move(pages));
    return out;
}

ArtistLinks readLinks(const Json& value) {
    ArtistLinks out{.wikidata = value.stringOr("wikidata"), .deezer = textsIn(value, "deezer"), .lastFm = value.stringOr("lastFm"), .names = textsIn(value, "names")};
    if (const Json::Array* pages = arrayIn(value, "pages")) for (const Json& one : *pages) out.pages.push_back({one.stringOr("title"), one.stringOr("url")});
    return out;
}

Json write(const WikidataEntry& entry) {
    Json out = Json::object(), articles = Json::object();
    put(out, "id", entry.id);
    for (const auto& [language, title] : entry.articles) articles.set(language, Json::string(title));
    out.set("articles", std::move(articles));
    put(out, "image", entry.image);
    put(out, "category", entry.category);
    return out;
}

WikidataEntry readWikidataEntry(const Json& value) {
    WikidataEntry out{.id = value.stringOr("id"), .articles = {}, .image = value.stringOr("image"), .category = value.stringOr("category")};
    if (const Json* articles = value.find("articles"); articles && articles->asObject())
        for (const auto& [language, title] : *articles->asObject()) if (const std::string* s = title.asString()) out.articles.emplace(language, *s);
    return out;
}
JL_COMPONENT_END
