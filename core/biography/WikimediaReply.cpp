#include "biography/WikimediaReply.h"
#include "biography/ReplyValues.h"
#include "common/PlainText.h"
#include "common/Text.h"
#include <algorithm>
#include <iterator>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::string_view kTile = "500px-", kFullScreen = "1920px-";
constexpr double kFullScreenWidth = 1920, kLeastPortrait = 250, kLeastPhoto = 500;
constexpr std::size_t kMostPhotos = 8;

// "zh_yuewiki" is "zh-yue". Nothing for the wikis that aren't Wikipedia.
std::optional<std::string> languageOfWiki(std::string_view site) {
    constexpr std::string_view suffix = "wiki";
    constexpr std::string_view others[] = {"commons", "species", "meta", "wikidata", "mediawiki", "sources", "outreach", "incubator", "wikimania", "foundation", "wikifunctions"};
    if (!site.ends_with(suffix) || site.size() == suffix.size()) return std::nullopt;
    const std::string_view name = site.substr(0, site.size() - suffix.size());
    if (std::ranges::find(others, name) != std::end(others)) return std::nullopt;
    if (std::ranges::any_of(name, [](char c) { return !(c >= 'a' && c <= 'z') && c != '_'; })) return std::nullopt;   // it becomes part of a host's name
    return text::replaceAll(name, "_", "-");
}

// Sounds, footnotes and the like are missing in the plain text, but not what stood around them: "Bj\u00F6rk  (, BYURK, ...] ; born 1965)".
std::string withoutLeftovers(std::string_view extract) {
    std::string out;
    for (const char c : extract) {
        const char last = out.empty() ? '\n' : out.back();
        if (c == ' ' && (last == ' ' || last == '(')) continue;
        if ((c == ',' || c == ';') && last == '(') continue;
        if (c == ')' && last == '(') { out.pop_back(); continue; }
        if ((c == ';' || c == ',') && out.ends_with("] ")) out.pop_back();
        out += c;
    }
    return out;
}

// The text of a statement: the preferred one, else the first.
std::string statement(const Json& entity, std::string_view property) {
    const Json* claims = entity.find("claims");
    const Json::Array* all = claims ? arrayIn(*claims, property) : nullptr;
    std::string found;
    if (!all) return found;
    for (const Json& claim : *all) {
        const Json* snak = claim.find("mainsnak");
        const Json* data = snak ? snak->find("datavalue") : nullptr;
        const std::string* value = data ? textIn(*data, "value") : nullptr;
        const std::string rank = claim.stringOr("rank");
        if (!value || value->empty() || rank == "deprecated") continue;
        if (rank == "preferred") return *value;
        if (found.empty()) found = *value;
    }
    return found;
}

const Json* firstPage(const Json& reply) {
    const Json* query = reply.find("query");
    const Json::Array* pages = query ? arrayIn(*query, "pages") : nullptr;
    return pages && !pages->empty() ? &pages->front() : nullptr;
}

std::string withoutQuery(std::string_view address) { return std::string(address.substr(0, address.find_first_of("?#"))); }

// The same picture at another width; the address as it is if it has no width.
std::string atWidth(std::string address, std::string_view width) {
    const std::size_t name = address.rfind('/') + 1;
    if (std::string_view(address).substr(name).starts_with(kTile)) address.replace(name, kTile.size(), width);
    return address;
}

bool isLogoOrCover(std::string_view categories) {
    constexpr std::string_view names[] = {"text logos", "pd textlogo", "pd ineligible", "pd shape", "with trademark", "album covers"};
    const std::string all = text::lower(categories);
    return std::ranges::any_of(text::split(all, "|"), [&](std::string_view c) {
        c = text::trim(c);
        return std::ranges::find(names, c) != std::end(names) || c.starts_with("covers of ") || c.find(" covers of ") != c.npos;
    });
}

std::optional<CommonsFile> commonsFile(const Json& page) {
    const std::string* title = textIn(page, "title");
    const Json::Array* infos = arrayIn(page, "imageinfo");
    if (!title || !infos || infos->empty()) return std::nullopt;
    const Json& info = infos->front();
    const Json* metadata = info.find("extmetadata");
    const auto said = [&](std::string_view key) {
        const Json* one = metadata ? metadata->find(key) : nullptr;
        return one ? one->stringOr("value") : std::string();
    };
    const auto original = url::cleanLikeNSURL(withoutQuery(info.stringOr("url")));
    const std::string licence = plainLine(said("LicenseShortName"));
    if (!original || original->empty() || licence.empty() || isLogoOrCover(said("Categories"))) return std::nullopt;

    CommonsFile file{.title = *title, .image = {.url = *original, .thumbnailUrl = {}, .type = ArtistImageType::Thumbnail, .source = BiographySource::WikimediaCommons,
                                                .originalSize = {static_cast<double>(countIn(info, "width").value_or(0)), static_cast<double>(countIn(info, "height").value_or(0))}}};
    const std::string mime = info.stringOr("mime");
    file.isJpeg = mime == "image/jpeg";
    file.isPng = mime == "image/png";
    if (const auto tile = url::cleanLikeNSURL(withoutQuery(info.stringOr("thumburl"))); tile && !tile->empty()) {
        file.image.thumbnailUrl = *tile;
        if (file.image.originalSize.w > kFullScreenWidth) file.image.url = atWidth(*tile, kFullScreen);
    }
    std::string author = plainLine(said("Attribution"));
    if (author.empty()) author = plainLine(said("Artist"));
    file.image.credit = {.author = std::move(author), .licence = licence, .licenceUrl = said("LicenseUrl"), .pageUrl = withoutQuery(info.stringOr("descriptionurl"))};
    return file;
}

double shortSide(const CommonsFile& f) { return std::min(f.image.originalSize.w, f.image.originalSize.h); }

// "#160" and "#x2013". Nothing if that is no character.
std::string character(std::string_view entity) {
    entity.remove_prefix(1);
    const bool isHex = entity.starts_with('x') || entity.starts_with('X');
    if (isHex) entity.remove_prefix(1);
    std::uint32_t code = 0;
    if (entity.empty()) return {};
    for (const char c : entity) {
        const char l = text::lowerAscii(c);
        const int digit = l >= '0' && l <= '9' ? l - '0' : isHex && l >= 'a' && l <= 'f' ? l - 'a' + 10 : -1;
        if (digit < 0) return {};
        code = code * (isHex ? 16 : 10) + static_cast<std::uint32_t>(digit);
        if (code > 0x10FFFF) return {};
    }
    if (code == 0 || (code >= 0xD800 && code < 0xE000)) return {};
    std::u16string units;
    if (code < 0x10000) units += static_cast<char16_t>(code);
    else {
        units += static_cast<char16_t>(0xD800 + ((code - 0x10000) >> 10));
        units += static_cast<char16_t>(0xDC00 + ((code - 0x10000) & 0x3FF));
    }
    return text::fromUtf16(units);
}

std::string withNumericEntities(std::string_view s) {
    constexpr std::size_t kLongest = 10;
    std::string out;
    for (std::size_t i = 0; i < s.size();) {
        const std::size_t end = s.substr(i).starts_with("&#") ? s.substr(i, kLongest + 1).find(';') : s.npos;
        const std::string decoded = end == s.npos ? std::string() : character(s.substr(i + 1, end - 1));
        if (decoded.empty()) { out += s[i++]; continue; }
        out += decoded;
        i += end + 1;
    }
    return out;
}
}

std::string plainLine(std::string_view html) {
    std::string spaced(html);
    for (const std::string_view end : {"<br", "</p>", "</li>", "</div>", "</td>"}) spaced = text::replaceAll(spaced, end, " " + std::string(end));   // where a new line begins
    const auto units = text::toUtf16(withNumericEntities(text::plainFromHtml(spaced)));
    std::u16string out;
    bool gap = false;
    for (const char16_t c : units.value_or(std::u16string())) {
        if (text::isWhitespace(c, text::TrimSet::WhitespaceAndNewlines)) { gap = !out.empty(); continue; }
        if (gap) out += u' ';
        gap = false;
        out += c;
    }
    return text::fromUtf16(out);
}

std::optional<WikidataEntry> wikidataEntry(const Json& reply, const std::string& id) {
    const Json* entities = reply.find("entities");
    const Json::Object* all = entities ? entities->asObject() : nullptr;
    if (!all || all->empty() || all->front().value.find("missing")) return std::nullopt;
    const Json& entity = all->front().value;                       // the only one
    WikidataEntry out{.id = entity.stringOr("id", id)};            // another one if the two were merged
    if (const Json* links = entity.find("sitelinks"); links && links->asObject()) {
        for (const auto& [site, link] : *links->asObject()) {
            const std::string* title = textIn(link, "title");
            if (!title || title->empty()) continue;
            if (const auto language = languageOfWiki(site)) out.articles.emplace(*language, *title);
            constexpr std::string_view prefix = "Category:";
            if (site == "commonswiki" && title->starts_with(prefix)) out.category = title->substr(prefix.size());
        }
    }
    out.image = statement(entity, "P18");
    if (std::string category = statement(entity, "P373"); !category.empty()) out.category = std::move(category);
    return out;
}

Credit wikipediaCredit(std::string pageUrl) {
    return {.licence = "CC BY-SA 4.0", .licenceUrl = "https://creativecommons.org/licenses/by-sa/4.0/", .pageUrl = std::move(pageUrl), .shortened = true};
}

std::string articleUrl(const std::string& language, const std::string& title) {
    return "https://" + language + ".wikipedia.org/wiki/" + url::encode(text::replaceAll(title, " ", "_"), url::Allowed::Path, "?");
}

std::optional<ArtistText> introduction(const Json& reply, const std::string& language, const std::string& wikidataId) {
    const Json* page = firstPage(reply);
    const Json* about = page ? page->find("pageprops") : nullptr;
    if (!about || about->find("disambiguation") || about->stringOr("wikibase_item") != wikidataId) return std::nullopt;
    const std::string extract = page->stringOr("extract");
    std::string text = withoutLeftovers(text::trim(extract));
    if (text.empty()) return std::nullopt;
    return ArtistText{.source = BiographySource::Wikipedia, .language = language, .text = std::move(text),
                      .credit = wikipediaCredit(page->stringOr("fullurl"))};
}

std::vector<CommonsFile> commonsFiles(const Json& reply) {
    std::vector<CommonsFile> out;
    const Json* query = reply.find("query");
    const Json::Array* pages = query ? arrayIn(*query, "pages") : nullptr;
    if (pages) for (const Json& page : *pages) if (auto file = commonsFile(page)) out.push_back(std::move(*file));
    return out;
}

std::vector<ArtistImage> chosenPhotos(const std::vector<CommonsFile>& files, const std::string& image) {
    const std::string own = "File:" + text::replaceAll(image, "_", " ");
    const CommonsFile* portrait = nullptr;
    std::vector<const CommonsFile*> photos;
    for (const CommonsFile& f : files) {
        if (!image.empty() && f.title == own) {
            if ((f.isJpeg || f.isPng) && shortSide(f) >= kLeastPortrait) portrait = &f;
        } else if (f.isJpeg && shortSide(f) >= kLeastPhoto) photos.push_back(&f);
    }
    std::ranges::sort(photos, {}, [](const CommonsFile* f) { return f->title; });
    const std::size_t count = std::min(photos.size(), kMostPhotos - (portrait ? 1 : 0));
    std::vector<ArtistImage> out;
    for (std::size_t i = 0; i < count; ++i) out.push_back(photos[i * photos.size() / count]->image);
    if (portrait) out.insert(shortSide(*portrait) >= kLeastPhoto ? out.begin() : out.end(), portrait->image);
    return out;
}
JL_COMPONENT_END
