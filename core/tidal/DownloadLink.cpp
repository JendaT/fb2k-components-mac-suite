//
//  DownloadLink.cpp
//

#include "tidal/DownloadLink.h"

#include "common/Text.h"
#include "tidal/TextRules.h"
#include "tidal/URLUtils.h"
#include <algorithm>
#include <unordered_map>

JL_COMPONENT_BEGIN(tidal)

std::optional<std::string> saveKey(std::string_view path) {
    if (!mayBeTidalUrl(path)) return std::nullopt;
    const auto parsed = parseUrl(path);
    if (!parsed || parsed->type != ContentType::Track) return std::nullopt;
    if (!parsed->quality) return parsed->id;
    return parsed->id + "|" + std::string(qualityName(*parsed->quality));
}

std::optional<std::string> trackIdFor(std::string_view path, std::string_view tag) {
    if (mayBeTidalUrl(path)) {
        if (const auto parsed = parseUrl(path)) {
            return parsed->type == ContentType::Track ? std::optional(parsed->id) : std::nullopt;
        }
    }
    // TIDAL track ids are numeric; the same rule the URL parser applies
    // before an id goes into an API path.
    const std::string_view id = text::trim(withoutByteOrderMark(tag));
    if (id.empty() || id.size() > 20) return std::nullopt;
    if (!std::ranges::all_of(id, [](char c) { return c >= '0' && c <= '9'; })) return std::nullopt;
    return std::string(id);
}

std::vector<std::optional<std::size_t>> substitutions(std::span<const std::string> importedIds,
                                                      std::span<const std::string> localIds) {
    std::unordered_map<std::string_view, std::size_t> firstLocal;
    for (std::size_t i = 0; i < localIds.size(); ++i) {
        if (!localIds[i].empty()) firstLocal.try_emplace(localIds[i], i);
    }
    std::vector<std::optional<std::size_t>> out;
    out.reserve(importedIds.size());
    for (const std::string &id : importedIds) {
        const auto local = firstLocal.find(id);
        out.push_back(local == firstLocal.end() ? std::nullopt : std::optional(local->second));
    }
    return out;
}

JL_COMPONENT_END
