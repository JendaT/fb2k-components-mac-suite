//
//  LayoutFile.cpp
//  foo_simplaylist_mac
//
//  See LayoutFile.h.
//

#include "LayoutFile.h"

#include "common/Json.h"
#include "common/Text.h"

#include <cmath>
#include <cstdio>
#include <memory>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace layoutfile {
namespace {

const std::int64_t kVersion = 2;

// A list with more tracks than this isn't a list. Well inside what a double holds exactly.
const double kMaxItems = 9007199254740992.0;  // 2^53

constexpr std::string_view kByteOrderMark = "\xEF\xBB\xBF";

std::optional<std::int64_t> wholeNumberBelow(const Json &value, double limit) {
    const std::optional<double> number = value.asDouble();
    if (!number || !(*number >= 0) || !(*number < limit) || *number != std::floor(*number)) return std::nullopt;
    return (std::int64_t)*number;
}

bool readRisingIndexes(const Json::Array &values, double limit, std::vector<std::int64_t> &out) {
    out.reserve(values.size());
    for (const Json &value : values) {
        const std::optional<std::int64_t> index = wholeNumberBelow(value, limit);
        if (!index || (!out.empty() && *index <= out.back())) return false;
        out.push_back(*index);
    }
    return true;
}

bool readTexts(const Json::Array &values, std::vector<std::string> &out) {
    out.reserve(values.size());
    for (const Json &value : values) {
        const std::string *text = value.asString();
        if (!text) return false;
        out.push_back(text->starts_with(kByteOrderMark) ? text->substr(kByteOrderMark.size()) : *text);
    }
    return true;
}

// The same double the kept durations have (GroupLayout.h's keptGroupDuration), whatever the parser made of the text, so a
// file's durations compare equal to newly detected ones.
bool readDurations(const Json::Array &values, std::vector<double> &out) {
    out.reserve(values.size());
    for (const Json &value : values) {
        const std::optional<double> seconds = value.asDouble();
        if (!seconds || !std::isfinite(*seconds) || *seconds < 0) return false;
        out.push_back(std::round(*seconds * 10) / 10);
    }
    return true;
}

// Exactly what the encoder writes: 16 lower-case hex digits.
std::optional<std::uint64_t> readFingerprint(const std::string &text) {
    if (text.size() != 16) return std::nullopt;
    std::uint64_t value = 0;
    for (const char c : text) {
        int digit;
        if (c >= '0' && c <= '9') digit = c - '0';
        else if (c >= 'a' && c <= 'f') digit = c - 'a' + 10;
        else return std::nullopt;
        value = (value << 4) | (std::uint64_t)digit;
    }
    return value;
}

Json indexes(const SharedList<std::int64_t> &values) {
    Json::Array out;
    out.reserve(values.size());
    for (const std::int64_t value : values) out.push_back(Json::integer(value));
    return Json::array(std::move(out));
}

// Nothing if one isn't UTF-8, which the writer would replace rather than refuse.
std::optional<Json> texts(const SharedList<std::string> &values) {
    Json::Array out;
    out.reserve(values.size());
    for (const std::string &value : values) {
        if (!text::isValidUtf8(value)) return std::nullopt;
        out.push_back(Json::string(value));
    }
    return Json::array(std::move(out));
}

// As the decimals they are: 2412.3, where a double would be written 2412.3000000000002.
Json durations(const SharedList<double> &values) {
    Json::Array out;
    out.reserve(values.size());
    for (const double value : values) {
        const long long tenths = std::llround(value * 10);
        out.push_back(tenths % 10 == 0 ? Json::integer(tenths / 10) : Json::decimal((double)tenths / 10, 1));
    }
    return Json::array(std::move(out));
}

}  // namespace

std::optional<std::string> encode(const GroupLayout &layout) {
    const std::size_t groups = layout.groupStarts.size();
    if (!layout.isFull() || layout.groupHeaders.size() != groups || layout.groupDurations.size() != groups ||
        layout.subgroupHeaders.size() != layout.subgroupStarts.size() || !text::isValidUtf8(layout.specKey)) {
        return std::nullopt;
    }
    std::optional<Json> groupHeaders = texts(layout.groupHeaders);
    std::optional<Json> subgroupHeaders = texts(layout.subgroupHeaders);
    if (!groupHeaders || !subgroupHeaders) return std::nullopt;

    char fingerprint[17];
    std::snprintf(fingerprint, sizeof(fingerprint), "%016llx", (unsigned long long)layout.fingerprint);

    Json::Object members;
    members.push_back({"fp", Json::string(fingerprint)});
    members.push_back({"gd", durations(layout.groupDurations)});
    members.push_back({"gh", std::move(*groupHeaders)});
    members.push_back({"gs", indexes(layout.groupStarts)});
    members.push_back({"n", Json::integer((std::int64_t)layout.itemCount)});
    members.push_back({"sh", std::move(*subgroupHeaders)});
    members.push_back({"spec", Json::string(layout.specKey)});
    members.push_back({"ss", indexes(layout.subgroupStarts)});
    members.push_back({"v", Json::integer(kVersion)});
    JsonWriteOptions options;
    options.escapeSlashes = false;
    return writeJson(Json::object(std::move(members)), options);
}

GroupLayoutPtr decode(std::string_view text) {
    const Result<Json> parsed = parseJson(text);
    if (!parsed) return nullptr;
    const Json &root = parsed.value();

    const Json *version = root.find("v");
    if (!version || version->asDouble() != (double)kVersion) return nullptr;

    const Json *count = root.find("n");
    const Json *spec = root.find("spec");
    const Json *fingerprintText = root.find("fp");
    if (!count || !spec || !spec->asString() || !fingerprintText || !fingerprintText->asString()) return nullptr;
    const std::optional<std::int64_t> itemCount = wholeNumberBelow(*count, kMaxItems);
    const std::optional<std::uint64_t> fingerprint = readFingerprint(*fingerprintText->asString());
    if (!itemCount || *itemCount < 1 || !fingerprint) return nullptr;

    auto listed = [&root](std::string_view key) {
        const Json *value = root.find(key);
        return value ? value->asArray() : nullptr;
    };
    const Json::Array *groupStarts = listed("gs");
    const Json::Array *groupHeaders = listed("gh");
    const Json::Array *groupDurations = listed("gd");
    const Json::Array *subgroupStarts = listed("ss");
    const Json::Array *subgroupHeaders = listed("sh");
    if (!groupStarts || !groupHeaders || !groupDurations || !subgroupStarts || !subgroupHeaders) return nullptr;

    const std::size_t groups = groupStarts->size();
    if (groups == 0 || groupHeaders->size() != groups || groupDurations->size() != groups ||
        subgroupHeaders->size() != subgroupStarts->size()) {
        return nullptr;
    }

    std::vector<std::int64_t> starts, substarts;
    std::vector<std::string> headers, subheaders;
    std::vector<double> seconds;
    const double items = (double)*itemCount;
    if (!readRisingIndexes(*groupStarts, items, starts) || starts[0] != 0 ||
        !readRisingIndexes(*subgroupStarts, items, substarts) || !readTexts(*groupHeaders, headers) ||
        !readTexts(*subgroupHeaders, subheaders) || !readDurations(*groupDurations, seconds)) {
        return nullptr;
    }
    const std::size_t tracks = (std::size_t)*itemCount;
    GroupLayout layout = makeGroupLayout(tracks, tracks, std::move(starts), std::move(headers), std::move(substarts),
                                         std::move(subheaders));
    layout.groupDurations = std::move(seconds);
    layout.specKey = *spec->asString();
    layout.fingerprint = *fingerprint;
    return std::make_shared<const GroupLayout>(std::move(layout));
}

}  // namespace layoutfile
JL_COMPONENT_END
