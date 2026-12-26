//
//  SimPlaylistPasteboardReader.h
//  foo_simplaylist_mac
//
//  The pasteboard's side of a drop. What is taken from it, and in which order: core/simplaylist/DropPlan.h.
//

#pragma once

#import "SimPlaylistDropPayload.h"
#include "../../../../shared/jl_pasteboard.h"
#include "../../../../shared/mac/Bridge.h"
#include "simplaylist/DropPlan.h"

#include <optional>
#include <string>
#include <vector>

NS_ASSUME_NONNULL_BEGIN

namespace simplaylist {

// What a pasteboard holds, for core's planDrop. Base: DropReader, or one that adds to it.
template <class Base = jl::simplaylist::DropReader>
class PasteboardReader : public Base {
public:
    PasteboardReader(NSPasteboard *pasteboard, NSDictionary *_Nullable localDragData) : _pb(pasteboard), _localDragData(localDragData) {}

    // The plan's urls as the system made them: a file's may name it by reference, and not every URL's text reads again.
    NSMutableArray<NSURL *> *urls = [NSMutableArray array];

    std::optional<jl::drag::OrderedDrop> entities() override {
        const std::optional<jl_pb::OrderedDrop> read = jl_pb::readEntities(_pb);
        if (!read) return std::nullopt;
        jl::drag::OrderedDrop out;
        out.locations = jl::strs(read->locations);
        for (NSNumber *subsong in read->subsongs) out.subsongs.push_back(subsong.unsignedIntValue);
        out.allLocal = read->allLocal;
        out.rejected = read->rejected;
        return out;
    }

    // The source view's, else the archived one.
    std::optional<typename Base::Payload> payload() override {
        if (_localDragData) return typename Base::Payload{.paths = jl::strs(_localDragData[@"paths"])};
        NSData *data = offers(SimPlaylistPasteboardType) ? [_pb dataForType:SimPlaylistPasteboardType] : nil;
        if (!data) return std::nullopt;
        NSError *error = nil;
        id unarchived = [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSArray class],
                                                                                           [NSNumber class], [NSString class], nil]
                                                            fromData:data
                                                               error:&error];
        if (!unarchived) return typename Base::Payload{.state = Base::Payload::State::Unreadable, .error = jl::str(error.localizedDescription ?: @"unknown")};
        NSDictionary *valid = [SimPlaylistDropPayload validatedInternalData:unarchived];
        if (!valid) return typename Base::Payload{.state = Base::Payload::State::WrongShape};
        return typename Base::Payload{.paths = jl::strs(valid[@"paths"])};
    }

    std::optional<std::vector<std::string>> tidalRows() override {
        if (!offers(TidalBrowserPasteboardType)) return std::nullopt;
        return jl::strs(jl_pb::readLegacyTidal(_pb));
    }

    std::optional<typename Base::Locations> locations() override {
        const bool multiple = offers(Fb2kLocationsPasteboardType);
        if (!multiple && !offers(Fb2kLocationPasteboardType)) return std::nullopt;
        NSData *data = [_pb dataForType:multiple ? Fb2kLocationsPasteboardType : Fb2kLocationPasteboardType];
        id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil]
                        : nil;
        typename Base::Locations out;
        if (!multiple) {
            append(plist, out);
        } else if ([plist isKindOfClass:[NSArray class]]) {
            for (id entry in (NSArray *)plist) append(entry, out);
        }
        return out;
    }

    std::optional<std::vector<std::string>> files() override {
        if (!offers(NSPasteboardTypeFileURL)) return std::nullopt;
        return keep([_pb readObjectsForClasses:@[[NSURL class]] options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}]);
    }

    std::optional<std::vector<std::string>> webUrls() override {
        if (!offers(NSPasteboardTypeURL)) return std::nullopt;
        return keep([_pb readObjectsForClasses:@[[NSURL class]] options:nil]);
    }

    std::optional<std::string> text() override {
        if (!offers(NSPasteboardTypeString)) return std::nullopt;
        return jl::str([_pb stringForType:NSPasteboardTypeString]);
    }

    std::optional<std::string> url(const std::string &address) override {
        NSURL *read = [NSURL URLWithString:jl::ns(address)];
        if (!read) return std::nullopt;
        [urls addObject:read];
        return jl::str(read.absoluteString);
    }

protected:
    bool offers(NSPasteboardType type) const { return [_pb.types containsObject:type]; }

    std::vector<std::string> keep(NSArray<NSURL *> *read) {
        [urls setArray:read ?: @[]];
        std::vector<std::string> out;
        for (NSURL *url in read) out.push_back(jl::str(url.absoluteString));
        return out;
    }

    // One [path, subsong].
    static void append(id entry, typename Base::Locations &out) {
        if (![entry isKindOfClass:[NSArray class]] || [(NSArray *)entry count] < 2) return;
        id path = ((NSArray *)entry)[0];
        id subsong = ((NSArray *)entry)[1];
        if (![path isKindOfClass:[NSString class]] || [(NSString *)path length] == 0 || ![subsong isKindOfClass:[NSNumber class]]) return;
        out.paths.push_back(jl::str(path));
        out.subsongs.push_back([(NSNumber *)subsong unsignedIntValue]);
    }

    NSPasteboard *_pb;
    NSDictionary *_localDragData;
};

}  // namespace simplaylist

NS_ASSUME_NONNULL_END
