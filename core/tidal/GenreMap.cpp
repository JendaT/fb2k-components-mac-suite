//
//  GenreMap.cpp
//

#include "tidal/GenreMap.h"

#include "common/Json.h"
#include "tidal/LibraryLayout.h"

JL_COMPONENT_BEGIN(tidal)

std::string collectionFolder(std::string_view name) {
    const std::size_t start = name.find_first_not_of("[]");
    name = start == std::string_view::npos ? "" : name.substr(start, name.find_last_not_of("[]") - start + 1);
    return "[" + sanitizeName(name) + "]";
}

GenreMap::GenreMap(std::string_view json) {
    const auto stored = parseJson(json);
    const Json::Object *const entries = stored ? stored.value().asObject() : nullptr;
    if (!entries) return;
    for (const auto &[key, value] : *entries) {
        if (const std::string *const folder = value.asString()) folders_[key] = collectionFolder(*folder);
    }
}

std::string GenreMap::find(const std::string &key) const {
    const auto found = folders_.find(key);
    return found == folders_.end() ? "" : found->second;
}

std::string GenreMap::json() const {
    Json out = Json::object();
    for (const auto &[key, folder] : folders_) out.set(key, Json::string(folder));
    return writeJson(out);
}

JL_COMPONENT_END
