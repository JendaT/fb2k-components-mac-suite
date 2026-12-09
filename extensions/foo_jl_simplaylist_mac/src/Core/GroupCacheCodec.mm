//
//  GroupCacheCodec.mm
//  foo_simplaylist_mac
//
//  See GroupCacheCodec.h.
//

#import "GroupCacheCodec.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>

namespace simplaylist {

namespace {

const NSInteger kVersion = 2;

// A list with more tracks than this isn't a list. Well inside what a double holds exactly.
const double kMaxItems = 9007199254740992.0;  // 2^53

bool isPlainNumber(id value) {
    return [value isKindOfClass:[NSNumber class]] &&
           CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID();
}

bool isWholeNumberBelow(id value, double limit) {
    if (!isPlainNumber(value)) return false;
    const double number = [(NSNumber *)value doubleValue];
    return number >= 0 && number < limit && number == std::floor(number);
}

bool isRisingIndexArray(NSArray *values, double limit) {
    double previous = -1;
    for (id value in values) {
        if (!isWholeNumberBelow(value, limit)) return false;
        const double number = [(NSNumber *)value doubleValue];
        if (number <= previous) return false;
        previous = number;
    }
    return true;
}

bool isStringArray(NSArray *values) {
    for (id value in values) {
        if (![value isKindOfClass:[NSString class]]) return false;
    }
    return true;
}

bool isDurationArray(NSArray *values) {
    for (id value in values) {
        if (!isPlainNumber(value)) return false;
        const double seconds = [(NSNumber *)value doubleValue];
        if (!std::isfinite(seconds) || seconds < 0) return false;
    }
    return true;
}

// Exactly what the encoder writes: 16 lower-case hex digits.
bool parseFingerprint(NSString *text, uint64_t *out) {
    if (text.length != 16) return false;
    uint64_t value = 0;
    for (NSUInteger i = 0; i < 16; i++) {
        const unichar c = [text characterAtIndex:i];
        int digit;
        if (c >= '0' && c <= '9') digit = c - '0';
        else if (c >= 'a' && c <= 'f') digit = c - 'a' + 10;
        else return false;
        value = (value << 4) | (uint64_t)digit;
    }
    *out = value;
    return true;
}

// NSJSONSerialization writes a double with 17 digits, 2412.3000000000002 for 2412.3, so a duration
// goes in as the decimal it is.
NSArray *writableDurations(NSArray<NSNumber *> *durations) {
    NSMutableArray *written = [NSMutableArray arrayWithCapacity:durations.count];
    for (NSNumber *duration in durations) {
        const long long tenths = std::llround(duration.doubleValue * 10);
        if (tenths % 10 == 0) {
            [written addObject:@(tenths / 10)];
        } else {
            [written addObject:[NSDecimalNumber decimalNumberWithMantissa:(unsigned long long)std::llabs(tenths)
                                                                 exponent:-1
                                                               isNegative:tenths < 0]];
        }
    }
    return written;
}

// The same double keptGroupDuration makes, whatever the parser made of the text, so a file's
// durations compare equal to newly detected ones.
NSArray<NSNumber *> *readDurations(NSArray *durations) {
    NSMutableArray<NSNumber *> *read = [NSMutableArray arrayWithCapacity:durations.count];
    for (NSNumber *duration in durations) {
        [read addObject:@(std::round(duration.doubleValue * 10) / 10)];
    }
    return [read copy];
}

// Holds NUL characters, so not through a C string.
std::string stdString(NSString *text) {
    NSData *bytes = [text dataUsingEncoding:NSUTF8StringEncoding];
    return bytes ? std::string((const char *)bytes.bytes, bytes.length) : std::string();
}

}  // namespace

NSData *encodeGroupCache(const GroupLayout &layout) {
    if (!layout.isFull()) return nil;
    const NSUInteger groups = layout.groupStarts.count;
    if (layout.groupHeaders.count != groups || layout.groupDurations.count != groups ||
        layout.subgroupHeaders.count != layout.subgroupStarts.count) {
        return nil;
    }
    @autoreleasepool {
        NSString *spec = [[NSString alloc] initWithBytes:layout.specKey.data()
                                                  length:layout.specKey.size()
                                                encoding:NSUTF8StringEncoding];
        if (!spec) return nil;

        char fingerprint[17];
        std::snprintf(fingerprint, sizeof(fingerprint), "%016llx", (unsigned long long)layout.fingerprint);

        NSDictionary *document = @{
            @"v": @(kVersion),
            @"spec": spec,
            @"n": @(layout.itemCount),
            @"fp": @(fingerprint),
            @"gs": layout.groupStarts,
            @"gh": layout.groupHeaders,
            @"gd": writableDurations(layout.groupDurations),
            @"ss": layout.subgroupStarts,
            @"sh": layout.subgroupHeaders,
        };
        if (![NSJSONSerialization isValidJSONObject:document]) return nil;
        return [NSJSONSerialization dataWithJSONObject:document
                                               options:NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                 error:nil];
    }
}

GroupLayoutPtr decodeGroupCache(NSData *data) {
    if (data.length == 0) return nullptr;
    @autoreleasepool {
        id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if (![root isKindOfClass:[NSDictionary class]]) return nullptr;
        NSDictionary *document = root;

        id version = document[@"v"];
        if (!isPlainNumber(version) || [(NSNumber *)version doubleValue] != (double)kVersion) return nullptr;

        NSString *spec = document[@"spec"];
        NSString *fingerprintText = document[@"fp"];
        id count = document[@"n"];
        if (![spec isKindOfClass:[NSString class]] || ![fingerprintText isKindOfClass:[NSString class]]) return nullptr;
        if (!isWholeNumberBelow(count, kMaxItems) || [(NSNumber *)count doubleValue] < 1) return nullptr;

        uint64_t fingerprint = 0;
        if (!parseFingerprint(fingerprintText, &fingerprint)) return nullptr;

        NSArray *groupStarts = document[@"gs"];
        NSArray *groupHeaders = document[@"gh"];
        NSArray *groupDurations = document[@"gd"];
        NSArray *subgroupStarts = document[@"ss"];
        NSArray *subgroupHeaders = document[@"sh"];
        for (id array in @[groupStarts ?: NSNull.null, groupHeaders ?: NSNull.null, groupDurations ?: NSNull.null,
                           subgroupStarts ?: NSNull.null, subgroupHeaders ?: NSNull.null]) {
            if (![array isKindOfClass:[NSArray class]]) return nullptr;
        }

        const NSUInteger groups = groupStarts.count;
        if (groups == 0 || groupHeaders.count != groups || groupDurations.count != groups ||
            subgroupHeaders.count != subgroupStarts.count) {
            return nullptr;
        }

        const double items = [(NSNumber *)count doubleValue];
        if (!isRisingIndexArray(groupStarts, items) || [(NSNumber *)groupStarts[0] doubleValue] != 0 ||
            !isRisingIndexArray(subgroupStarts, items) || !isStringArray(groupHeaders) ||
            !isStringArray(subgroupHeaders) || !isDurationArray(groupDurations)) {
            return nullptr;
        }

        const size_t itemCount = (size_t)items;
        GroupLayout layout = makeGroupLayout(itemCount, itemCount, groupStarts, groupHeaders, subgroupStarts, subgroupHeaders);
        layout.groupDurations = readDurations(groupDurations);
        layout.specKey = stdString(spec);
        layout.fingerprint = fingerprint;
        return std::make_shared<const GroupLayout>(std::move(layout));
    }
}

}  // namespace simplaylist
