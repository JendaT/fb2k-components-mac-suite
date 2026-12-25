//
//  StoredJson.cpp
//  foo_simplaylist_mac
//
//  See StoredJson.h.
//

#include "StoredJson.h"

#include <algorithm>
#include <cstdlib>

JL_COMPONENT_BEGIN(simplaylist)
namespace {

const std::size_t kDoubleDigits = 17;
const std::size_t kMostDigits = 38;  // of an NSDecimalNumber

Json numberAsWritten(const Json &number) {
    const std::string text = writeJson(number);
    if (text == "-0") return Json::integer(0);
    if (text.find_first_of(".eE") == std::string::npos) return number;

    // The digits, and how many of them are before the point.
    std::string digits;
    long long whole = 0;
    bool fraction = false;
    std::size_t at = text[0] == '-' ? 1 : 0;
    for (; at < text.size() && text[at] != 'e' && text[at] != 'E'; at++) {
        if (text[at] == '.') {
            fraction = true;
            continue;
        }
        digits += text[at];
        if (!fraction) whole++;
    }
    if (at < text.size()) whole += std::strtoll(text.c_str() + at + 1, nullptr, 10);
    const std::size_t zeros = std::min(digits.find_first_not_of('0'), digits.size());
    digits.erase(0, zeros);
    whole -= (long long)zeros;
    if (digits.size() <= kDoubleDigits || whole < -100 || whole > 100) {
        return Json::number(*number.asDouble());
    }

    // Cut off, not rounded.
    if (digits.size() > kMostDigits) digits.resize(kMostDigits);
    while (!digits.empty() && digits.back() == '0') digits.pop_back();
    std::string plain = text[0] == '-' ? "-" : "";
    const long long count = (long long)digits.size();
    if (whole <= 0) {
        plain += "0." + std::string((std::size_t)-whole, '0') + digits;
    } else if (whole >= count) {
        plain += digits + std::string((std::size_t)(whole - count), '0');
    } else {
        plain += digits.substr(0, (std::size_t)whole) + "." + digits.substr((std::size_t)whole);
    }
    JsonReadOptions options;
    options.allowFragment = true;
    const Result<Json> read = parseJson(plain, options);
    return read ? read.value() : number;
}

}  // namespace

Json overStored(const Json *stored, Json::Object known) {
    Json merged = stored && stored->asObject() ? *stored : Json::object();
    for (Json::Member &member : known) merged.set(std::move(member.key), std::move(member.value));
    return merged;
}

Json numbersAsWritten(const Json &value) {
    if (value.isNumber()) return numberAsWritten(value);
    if (const Json::Array *values = value.asArray()) {
        Json::Array out;
        out.reserve(values->size());
        for (const Json &each : *values) out.push_back(numbersAsWritten(each));
        return Json::array(std::move(out));
    }
    if (const Json::Object *members = value.asObject()) {
        Json::Object out;
        out.reserve(members->size());
        for (const Json::Member &member : *members) out.push_back({member.key, numbersAsWritten(member.value)});
        return Json::object(std::move(out));
    }
    return value;
}

JL_COMPONENT_END
