//
//  ImportPaths.cpp
//  foo_simplaylist_mac
//

#include "ImportPaths.h"

#include "common/Text.h"
#include "common/Url.h"

#include <algorithm>
#include <numeric>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

// The last name of a path that ends in a separator is the one before it.
std::string lastName(std::string_view p, path::Style style) { return std::string(path::fileName(p, style)); }

std::string withoutEndingSlash(std::string p) {
    if (p.size() > 1 && p.back() == '/') p.pop_back();
    return p;
}

}  // namespace

std::optional<ImportSource> importSourceOfUrl(std::string_view text, path::Style style) {
    const std::optional<url::Parts> parts = url::splitLikeNSURL(text);
    ImportSource source;
    if (!parts) {
        // The one thing with an empty scheme that NSURL takes for a URL.
        const std::optional<std::string> rest = text.starts_with(':') ? url::cleanLikeNSURL(text.substr(1)) : std::nullopt;
        if (!rest) return std::nullopt;
        source.isWeb = true;
        source.location = ":" + *rest;
        return source;
    }
    if (text::equalsAsciiCase(parts->scheme, "file")) {
        if (const std::optional<std::string> file = url::pathOfFileUrl(text, style)) {
            source.location = *file;
            source.name = lastName(*file, style);
        }
        return source;
    }
    const std::optional<std::string> decoded = url::decode(parts->path);
    if (parts->scheme.empty() && decoded && decoded->starts_with('/')) {
        source.location = withoutEndingSlash(*decoded);
        source.name = lastName(*decoded, path::Style::Posix);
        return source;
    }
    source.isWeb = true;
    source.scheme = parts->scheme;
    source.location = *url::cleanLikeNSURL(text);
    // One with no path at all has no name, and neither has cloud:abc, whose rest isn't a path.
    const bool isPath = parts->scheme.empty() ? !parts->path.empty() : parts->path.starts_with('/');
    if (decoded && (isPath || parts->hasHost)) source.name = lastName(*decoded, path::Style::Posix);
    return source;
}

std::optional<ImportSource> importSourceOfPath(std::string p, path::Style style) {
    if (!text::isValidUtf8(p)) return std::nullopt;
    ImportSource source;
    source.name = lastName(p, style);
    source.location = std::move(p);
    return source;
}

std::vector<size_t> orderByNumericName(const std::vector<std::optional<std::string>> &names) {
    std::vector<size_t> order(names.size());
    std::iota(order.begin(), order.end(), size_t{0});
    std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) {
        return text::compareNumeric(names[a].value_or(""), names[b].value_or(""), text::FoldCase) < 0;
    });
    return order;
}

std::vector<ImportSource> planImportSources(std::vector<ImportSource> sources, bool keepOrder, const NameOrder &order) {
    std::vector<size_t> places(sources.size());
    std::iota(places.begin(), places.end(), size_t{0});
    if (!keepOrder) {
        std::vector<std::optional<std::string>> names;
        names.reserve(sources.size());
        for (const ImportSource &source : sources) names.push_back(source.name);
        places = order(names);
    }
    std::vector<ImportSource> planned;
    planned.reserve(sources.size());
    for (const size_t place : places) {
        if (!sources[place].location.empty()) planned.push_back(std::move(sources[place]));
    }
    return planned;
}

JL_COMPONENT_END
