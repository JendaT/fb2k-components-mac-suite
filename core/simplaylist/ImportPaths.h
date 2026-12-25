//
//  ImportPaths.h
//  foo_simplaylist_mac
//
//  What an import gives the host for dropped URLs and paths, and in which order, before any tag is read. ImportSorter.h
//  orders the tracks once they are.
//

#pragma once

#include "common/Base.h"
#include "common/Path.h"

#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

struct ImportSource {
    std::string location;             // a file's path, or a web URL whole. Empty: nothing to import
    bool isWeb = false;
    std::string scheme;               // a web URL's, as written
    std::optional<std::string> name;  // the last part of its path, which it's sorted by
};

// A URL as PlaylistEditHost::importURLs takes it. A file URL, and an absolute path with no scheme, whose escapes would stay
// otherwise, give their path; any other URL stays as it is (soundcloud://, https://). nullopt for what isn't a URL.
std::optional<ImportSource> importSourceOfUrl(std::string_view url, path::Style style = path::kNative);
// One of the host's own paths (file://, mac-volume://), which goes on as it is. nullopt if it isn't UTF-8.
std::optional<ImportSource> importSourceOfPath(std::string path, path::Style style = path::kNative);

// The places of these names in the order their files sort in, as the system's file lists do it. A name may be missing.
using NameOrder = std::function<std::vector<size_t>(const std::vector<std::optional<std::string>> &names)>;
// By digit runs as numbers and without case, a missing name as an empty one. For a system with no order of its own.
std::vector<size_t> orderByNumericName(const std::vector<std::optional<std::string>> &names);

// The locations to read, in order: as given with keepOrder, or by name, as files are usually named by their track numbers.
// The sources in between are in the same order, for what's said of them.
std::vector<ImportSource> planImportSources(std::vector<ImportSource> sources, bool keepOrder, const NameOrder &order);

JL_COMPONENT_END
