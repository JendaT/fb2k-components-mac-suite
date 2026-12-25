#include "biography/MusicBrainzReply.h"
#include "biography/Names.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::int64_t kLeastScore = 90;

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

std::optional<std::string> bestMusicBrainzId(const Json& reply, std::string_view requestedName) {
    const Json::Array* artists = arrayIn(reply, "artists");
    if (!artists) return std::nullopt;
    std::optional<std::string> best;
    NameMatch bestMatch = NameMatch::None;
    for (const Json& artist : *artists) {
        if (countIn(artist, "score").value_or(0) < kLeastScore) continue;
        const std::string* name = textIn(artist, "name");
        const NameMatch match = name ? matchNames(*name, requestedName) : NameMatch::None;
        if (match <= bestMatch) continue;                          // of equal ones the first
        if (const std::string* id = textIn(artist, "id"); id && isMusicBrainzId(*id)) { best = *id; bestMatch = match; }
    }
    return best;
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
