//
//  LookupCacheArchive.mm
//  foo_jl_tidal_mac
//

#import "LookupCacheArchive.h"
#import "../Core/TidalConvert.h"
#include "tidal/fb2k/TidalHost.h"

using jl::ns;
using jl::str;

namespace tidal {

// The numbers' types are those the file has always had.
static NSDictionary *recordFrom(const jl::Json &json) {
    NSMutableDictionary *record = [NSMutableDictionary dictionary];
    for (const auto &member : *json.asObject()) {
        const std::optional<double> number = member.value.asDouble();
        if (!number) record[ns(member.key)] = foundationFrom(member.value);
        else if (member.key == "b") record[ns(member.key)] = @(static_cast<float>(*number));
        else if (member.key == "t") record[ns(member.key)] = @(*number);
        else record[ns(member.key)] = @(static_cast<unsigned int>(*number));
    }
    return record;
}

static std::optional<jl::Json> readRecords(const std::string &path) {
    @autoreleasepool {
        NSData *data = [NSData dataWithContentsOfFile:ns(path)];
        id records = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil] : nil;
        return [records isKindOfClass:[NSDictionary class]] ? std::optional(jsonFrom(records)) : std::nullopt;
    }
}

static jl::Status writeRecords(const std::string &path, const jl::Json &records) {
    @autoreleasepool {
        NSMutableDictionary *all = [NSMutableDictionary dictionary];
        for (const auto &member : *records.asObject()) all[ns(member.key)] = recordFrom(member.value);
        NSError *error = nil;
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:all format:NSPropertyListBinaryFormat_v1_0 options:0 error:&error];
        if (data && [data writeToFile:ns(path) options:NSDataWritingAtomic error:&error]) return std::monostate{};
        return jl::Error{jl::ErrorKind::Failed, static_cast<int>(error.code), str(error.localizedDescription)};
    }
}

LookupCacheFile archivedLookupCacheFile(std::function<jl::Result<std::string>()> path) {
    return {.path = std::move(path), .read = readRecords, .write = writeRecords};
}

LookupCacheFile lookupCacheFile() {
    return archivedLookupCacheFile([] { return pathInProfile("tidal_lookup_cache.plist"); });
}

} // namespace tidal
