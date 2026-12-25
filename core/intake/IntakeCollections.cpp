//
//  IntakeCollections.cpp
//  foo_jl_intake
//

#include "intake/IntakeCollections.h"

#include "intake/IntakeErrorMap.h"
#include "intake/IntakeJson.h"
#include "intake/IntakeTargetPath.h"  // nfcText

#include <algorithm>
#include <cmath>
#include <unordered_set>

JL_COMPONENT_BEGIN(intake)

namespace {

// A finite JSON number.
bool countValue(const Json *value, double &out) {
    if (!value || !value->isNumber()) return false;
    const double v = *value->asDouble();
    if (!std::isfinite(v)) return false;
    out = v;
    return true;
}

} // anonymous namespace

CollectionsParseResult parseCollections(const Json &data, size_t maxEntries) {
    CollectionsParseResult result;
    const Json::Array *list = data.asArray();
    if (!list) {
        result.error = data.isNull() ? "data is null" : "data is not an array";
        return result;
    }
    if (list->size() > maxEntries) {
        result.error = "more than " + std::to_string(maxEntries) + " entries";
        return result;
    }
    result.ok = true;
    std::unordered_set<std::string> seen;
    for (const Json &entry : *list) {
        const std::string *name = stringOf(entry.find("collection"));
        if (!name || name->empty() || name->find('\0') != std::string::npos) {
            result.skipped++;
            continue;
        }
        if (!seen.insert(*name).second) {
            result.duplicates++;
            continue;
        }
        CollectionInfo info;
        info.name = *name;
        info.hasArtists = countValue(entry.find("artists"), info.artists);
        info.hasReleases = countValue(entry.find("releases"), info.releases);
        result.collections.push_back(std::move(info));
    }
    return result;
}

std::vector<std::string> collectionNames(const std::vector<CollectionInfo> &collections) {
    std::vector<std::string> out;
    out.reserve(collections.size());
    for (const CollectionInfo &c : collections) out.push_back(c.name);
    return out;
}

const std::string *listedCollectionFor(const std::vector<std::string> &names, const std::string &text) {
    if (text.empty()) return nullptr;
    auto exact = std::find(names.begin(), names.end(), text);
    if (exact != names.end()) return &*exact;
    const std::string *found = nullptr;
    const std::string wanted = nfcText(text);
    for (const std::string &name : names) {
        if (nfcText(name) != wanted) continue;
        if (found != nullptr) return nullptr;  // ambiguous
        found = &name;
    }
    return found;
}

bool isListedCollection(const std::vector<std::string> &names, const std::string &text) {
    return listedCollectionFor(names, text) != nullptr;
}

std::string collectionsFailureText(const EnvelopeResult &result) {
    if (result.errors.empty()) return cliOutcomeName(result.outcome);
    std::string out = renderError(result.errors.front());
    if (result.errors.size() > 1) out += " (+" + std::to_string(result.errors.size() - 1) + " more)";
    return out;
}

JL_COMPONENT_END
