//
//  GenreMap.h
//
//  The genre collections chosen for artists and compilations, by the keys of
//  genreKey(): what the setting "genre_map" keeps
//

#pragma once

#include "common/Base.h"
#include <map>

JL_COMPONENT_BEGIN(tidal)

/// "[Ambient]" for what a user typed or a setting holds, with brackets or
/// without. It becomes a folder under the library, so nothing in it can lead
/// out of there.
std::string collectionFolder(std::string_view name);

class GenreMap {
public:
    GenreMap() = default;
    /// Empty if `json` is no object; values that are no text are dropped.
    explicit GenreMap(std::string_view json);

    /// Empty if nothing was chosen.
    std::string find(const std::string &key) const;
    void set(const std::string &key, std::string folder) { folders_[key] = std::move(folder); }
    std::string json() const;

private:
    std::map<std::string, std::string> folders_;
};

JL_COMPONENT_END
