#include "common/DependencyGate.h"

#include "common/Json.h"
#include "common/Numbers.h"
#include "common/Url.h"

JL_COMPONENT_BEGIN(dependency)
namespace {

const std::string *textIn(const Json &object, std::string_view key) {
    const Json *value = object.find(key);
    return value ? value->asString() : nullptr;
}

// Anything not plainly false counts. NSNumber's reading: 0 is false too, and so is 0.0, but 0.5 isn't.
bool flagIn(const Json &object, std::string_view key) {
    const Json *value = object.find(key);
    if (!value) return true;
    const std::optional<double> number = value->numberAsDouble();
    return !number || *number != 0;
}

Asset assetFrom(const Json &a, const std::string &name, const std::string &url) {
    Asset asset;
    asset.name = name;
    asset.url = url;
    if (const std::string *digest = textIn(a, "digest")) asset.digest = *digest;
    if (const Json *size = a.find("size")) {
        // As NSNumber's unsignedLongLongValue: a negative one wraps, and no real size does
        if (const std::optional<std::int64_t> bytes = size->numberAsInt()) asset.size = static_cast<std::uint64_t>(*bytes);
    }
    return asset;
}

} // namespace

std::vector<Release> releasesFromJson(std::string_view json) {
    std::vector<Release> out;
    const Result<Json> parsed = parseJson(json);
    if (!parsed) return out;
    Json root = parsed.value();
    if (root.asObject() && root.find("tag_name")) root = Json::array({root});   // one release
    if (!root.asArray()) return out;
    for (const Json &r : *root.asArray()) {
        const std::string *tag = textIn(r, "tag_name");
        const Json *assets = r.find("assets");
        if (!tag || !assets || !assets->asArray()) continue;
        Release release;
        release.tag = *tag;
        if (const std::string *title = textIn(r, "name")) release.title = *title;
        if (const std::string *notes = textIn(r, "body")) release.notes = *notes;
        release.draft = flagIn(r, "draft");
        release.prerelease = flagIn(r, "prerelease");
        for (const Json &a : *assets->asArray()) {
            const std::string *name = textIn(a, "name"), *url = textIn(a, "browser_download_url");
            if (name && url) release.assets.push_back(assetFrom(a, *name, *url));
        }
        out.push_back(std::move(release));
    }
    return out;
}

std::vector<std::string> refNamesFromJson(std::string_view json) {
    std::vector<std::string> out;
    const Result<Json> parsed = parseJson(json);
    if (!parsed || !parsed.value().asArray()) return out;
    for (const Json &item : *parsed.value().asArray()) {
        if (const std::string *ref = textIn(item, "ref")) out.push_back(*ref);
    }
    return out;
}

std::string releasesPageUrl(const std::string &repo, const std::string &tagPrefix) {
    std::string_view query = tagPrefix;
    if (query.ends_with("-v")) query.remove_suffix(2);
    return "https://github.com/" + repo + "/releases?q=" + url::encode(query, url::Allowed::Query);
}

std::string packageMegabytes(uint64_t bytes) {
    return num::fixed(static_cast<double>(bytes) / (1024.0 * 1024.0), 1) + " MB";
}
JL_COMPONENT_END
