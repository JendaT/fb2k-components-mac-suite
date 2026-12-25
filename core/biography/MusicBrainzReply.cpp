#include "biography/MusicBrainzReply.h"
#include "biography/Names.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
#include <algorithm>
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

std::optional<std::string> lastPathPart(std::string_view address) {
    const auto parts = url::splitLikeNSURL(address);
    if (!parts) return std::nullopt;
    std::string_view path = parts->path;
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

std::optional<std::string> wikidataId(const Json& reply) {
    const Json::Array* relations = arrayIn(reply, "relations");
    if (!relations) return std::nullopt;
    for (const Json& relation : *relations) {
        const std::string* type = textIn(relation, "type");
        const Json* target = relation.find("url");
        const std::string* resource = target ? textIn(*target, "resource") : nullptr;
        if (!type || *type != "wikidata" || !resource) continue;
        const auto id = lastPathPart(*resource);
        if (id && id->starts_with('Q') && areDigits(std::string_view(*id).substr(1))) return id;
    }
    return std::nullopt;
}
JL_COMPONENT_END
