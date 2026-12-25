//
//  TidalConvert.h
//  foo_jl_tidal_mac
//
//  What shared/mac/Bridge.h doesn't have between Foundation and core/tidal
//

#pragma once

#import "../../../../shared/mac/Bridge.h"
#include "TidalNamespace.h"
#include "common/DateTime.h"
#include "common/Json.h"
#include "tidal/SyncMap.h"
#include <stdexcept>

JL_COMPONENT_BEGIN(tidal)

inline WallTime wallTime(NSDate *_Nonnull date) { return fromUnixSeconds(date.timeIntervalSince1970); }

inline std::optional<WallTime> optWallTime(NSDate *_Nullable date) {
    return date ? std::optional(wallTime(date)) : std::nullopt;
}

inline NSDate *_Nullable nsDate(std::optional<WallTime> time) {
    return time ? [NSDate dateWithTimeIntervalSince1970:unixSeconds(*time)] : nil;
}

inline NSString *_Nullable nsOrNil(const std::optional<std::string> &s) { return s ? ns(*s) : nil; }

inline std::optional<std::vector<std::string>> optStrs(NSArray<NSString *> *_Nullable a) {
    return a ? std::optional(strs(a)) : std::nullopt;
}

inline NSDictionary<NSString *, NSString *> *_Nonnull dictionary(const TextMap &map) {
    NSMutableDictionary<NSString *, NSString *> *result = [NSMutableDictionary dictionaryWithCapacity:map.size()];
    for (const auto &[key, text] : map) result[ns(key)] = ns(text);
    return [result copy];
}

inline TextMap textMap(NSDictionary<NSString *, NSString *> *_Nullable dictionary) {
    TextMap result;
    for (NSString *key in dictionary) result[str(key)] = str(dictionary[key]);
    return result;
}

inline TextSet textSet(NSSet<NSString *> *_Nullable set) {
    TextSet result;
    for (NSString *text in set) result.insert(str(text));
    return result;
}

inline WallTime wallNow() { return wallTime([NSDate date]); }

/// An answer read by NSJSONSerialization. What JSON doesn't have is null.
inline Json jsonFrom(id _Nullable value) {
    if ([value isKindOfClass:[NSString class]]) return Json::string(str(value));
    if ([value isKindOfClass:[NSNumber class]]) {
        if (CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return Json::boolean([value boolValue]);
        const bool isDecimal = [value isKindOfClass:[NSDecimalNumber class]];
        if (!isDecimal && CFNumberIsFloatType((__bridge CFNumberRef)value)) return Json::number([value doubleValue]);
        auto number = parseJson(str([value stringValue]), {.allowFragment = true});
        return number ? std::move(number.value()) : Json::number([value doubleValue]);
    }
    if ([value isKindOfClass:[NSArray class]]) {
        Json::Array items;
        for (id item in (NSArray *)value) items.push_back(jsonFrom(item));
        return Json::array(std::move(items));
    }
    if ([value isKindOfClass:[NSDictionary class]]) {
        Json::Object members;
        for (id key in (NSDictionary *)value) {
            if ([key isKindOfClass:[NSString class]]) members.push_back({str(key), jsonFrom(((NSDictionary *)value)[key])});
        }
        return Json::object(std::move(members));
    }
    return Json();
}

/// The same value as NSJSONSerialization gives it.
inline id _Nonnull foundationFrom(const Json &value) {
    switch (value.type()) {
        case Json::Type::Null: return NSNull.null;
        case Json::Type::Bool: return @(*value.asBool());
        case Json::Type::Int: return @(*value.numberAsInt());
        case Json::Type::UInt: return @(static_cast<std::uint64_t>(*value.numberAsInt()));
        case Json::Type::Double: return @(*value.numberAsDouble());
        case Json::Type::String: return ns(*value.asString());
        case Json::Type::Array: {
            NSMutableArray *items = [NSMutableArray array];
            for (const Json &item : *value.asArray()) [items addObject:foundationFrom(item)];
            return [items copy];
        }
        case Json::Type::Object: {
            NSMutableDictionary *members = [NSMutableDictionary dictionary];
            for (const auto &member : *value.asObject()) members[ns(member.key)] = foundationFrom(member.value);
            return [members copy];
        }
    }
    return NSNull.null;
}

/// Calls `read`; a value it refuses raises, as a message the value doesn't
/// understand does.
template <class Read> auto raising(Read read) {
    std::string refused;
    try {
        return read();
    } catch (const std::invalid_argument &e) {
        refused = e.what();
    }
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:ns(refused) userInfo:nil];
}

/// The order of names in the user's language.
inline bool comesBefore(const std::string &a, const std::string &b) {
    return [ns(a) localizedCaseInsensitiveCompare:ns(b)] == NSOrderedAscending;
}

JL_COMPONENT_END
