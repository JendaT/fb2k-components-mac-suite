#include "biography/MusicBrainzReply.h"
#include "biography/Names.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
#include <algorithm>
#include <map>
JL_COMPONENT_BEGIN(biography)
namespace {
// Of any script, as NSCharacterSet has them: a number goes on with a digit and ends before anything else.
bool areDigits(std::string_view s) {
    for (std::size_t i = 0; i < s.size();) {
        const std::size_t next = text::nextCharacter(s, i);
        if (num::leadingInt("1" + std::string(s.substr(i, next - i))) < 10) return false;
        i = next;
    }
    return !s.empty();
}

std::optional<std::string> lastPathPart(std::string_view path) {   // decoded
    while (path.ends_with('/')) path.remove_suffix(1);
    return url::decode(path.substr(path.rfind('/') + 1));
}

std::optional<Namesake> namesake(const Json& artist) {
    const std::string* id = textIn(artist, "id");
    const std::string* name = textIn(artist, "name");
    if (!id || !isMusicBrainzId(*id) || !name) return std::nullopt;
    return Namesake{text::lower(*id), *name, artist.stringOr("disambiguation"), static_cast<int>(countIn(artist, "score").value_or(0))};
}

void add(std::vector<Namesake>& all, const Namesake& one) {
    if (std::ranges::none_of(all, [&](const Namesake& n) { return n.mbid == one.mbid; })) all.push_back(one);
}
}

bool isMusicBrainzId(std::string_view s) {
    if (s.size() != 36) return false;
    for (std::size_t i = 0; i < s.size(); ++i) {
        const char c = text::lowerAscii(s[i]);
        const bool dash = i == 8 || i == 13 || i == 18 || i == 23;
        if (dash ? c != '-' : !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
    }
    return true;
}

std::vector<Namesake> namesakesIn(const Json& reply, std::string_view name) {
    const Json::Array* artists = arrayIn(reply, "artists");
    if (!artists) return {};
    std::vector<Namesake> named, known, loosely;
    for (const Json& artist : *artists) {
        const std::string* its = textIn(artist, "name");
        auto one = namesake(artist);
        if (!its || !one) continue;
        const NameMatch match = matchNames(*its, name);
        if (match >= NameMatch::Folded) { add(named, *one); continue; }
        const Json::Array* aliases = arrayIn(artist, "aliases");
        const bool alias = aliases && std::ranges::any_of(*aliases, [&](const Json& a) {
            const std::string* other = textIn(a, "name");
            return other && matchNames(*other, name) >= NameMatch::Folded;
        });
        if (alias) add(known, *one);
        else if (match == NameMatch::WithoutArticle) {
            one->nearly = true;
            add(loosely, *one);
        }
    }
    return !named.empty() ? named : !known.empty() ? known : loosely;
}

std::vector<Namesake> artistsOfRelease(const Json& release) {
    std::vector<Namesake> out;
    const Json::Array* credits = arrayIn(release, "artist-credit");
    if (!credits) return out;
    for (const Json& credit : *credits) {
        const Json* artist = credit.find("artist");
        const auto one = artist ? namesake(*artist) : std::nullopt;
        if (!one) continue;
        if (const std::string* as = textIn(credit, "name"); as && *as != one->name) {
            Namesake credited = *one;
            credited.name = *as;
            out.push_back(std::move(credited));
        }
        out.push_back(*one);
    }
    return out;
}

std::vector<Namesake> artistsOfReleases(const Json& reply, std::string_view title) {
    const Json::Array* releases = arrayIn(reply, "releases");
    if (!releases) return {};
    std::vector<Namesake> exact, all;
    for (const Json& release : *releases) {
        const std::string* its = textIn(release, "title");
        for (const Namesake& one : artistsOfRelease(release)) {
            all.push_back(one);
            if (its && nameKey(*its) == nameKey(title)) exact.push_back(one);
        }
    }
    return exact.empty() ? all : exact;
}

ArtistLinks artistLinks(const Json& reply) {
    constexpr std::pair<std::string_view, std::string_view> kinds[] = {
        {"official homepage", "Homepage"}, {"bandcamp", "Bandcamp"}, {"soundcloud", "SoundCloud"}, {"discogs", "Discogs"}, {"last.fm", "Last.fm"}};
    ArtistLinks out;
    if (const std::string* name = textIn(reply, "name")) out.names.push_back(*name);
    if (const Json::Array* aliases = arrayIn(reply, "aliases"))
        for (const Json& alias : *aliases) if (const std::string* name = textIn(alias, "name")) out.names.push_back(*name);
    const Json::Array* relations = arrayIn(reply, "relations");
    if (!relations) return out;
    std::map<std::string_view, std::string> pages;                 // by the kind: the first of each
    for (const Json& relation : *relations) {
        const std::string* type = textIn(relation, "type");
        const Json* target = relation.find("url");
        const std::string* address = target ? textIn(*target, "resource") : nullptr;
        const Json* ended = relation.find("ended");
        if (!type || !address || (ended && ended->asBool().value_or(false))) continue;
        const auto parts = url::splitLikeNSURL(*address);
        if (!parts || (parts->scheme != "https" && parts->scheme != "http")) continue;
        if (const auto id = lastPathPart(parts->path); *type == "wikidata") {
            if (out.wikidata.empty() && id && id->starts_with('Q') && areDigits(std::string_view(*id).substr(1))) out.wikidata = *id;
        } else if ((parts->host == "www.deezer.com" || parts->host == "deezer.com") && parts->path.find("/artist/") != std::string::npos) {
            if (id && areDigits(*id) && std::ranges::find(out.deezer, *id) == out.deezer.end()) out.deezer.push_back(*id);
        } else if (*type == "last.fm" && out.lastFm.empty()) {
            out.lastFm = lastPathPart(text::replaceAll(parts->path, "+", " ")).value_or("");
        }
        for (const auto& [kind, title] : kinds) if (*type == kind) pages.emplace(kind, *address);
    }
    for (const auto& [kind, title] : kinds)
        if (const auto page = pages.find(kind); page != pages.end()) out.pages.push_back({std::string(title), page->second});
    return out;
}
JL_COMPONENT_END
