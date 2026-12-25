//
//  GroupCacheCodec.mm
//  foo_simplaylist_mac
//
//  See GroupCacheCodec.h.
//

#import "GroupCacheCodec.h"

#include "simplaylist/LayoutFile.h"

namespace simplaylist {

namespace {

// Without a byte order mark in front, as the files' texts have been read all along: the file has the mark a header has.
SharedList<std::string> texts(std::vector<std::string> &values) {
    for (std::string &value : values) {
        if (value.starts_with("\xEF\xBB\xBF")) value.erase(0, 3);
    }
    return std::move(values);
}

}  // namespace

std::optional<std::string> groupCacheText(const GroupLayout &layout) {
    if (!layout.isFull()) return std::nullopt;
    layoutfile::Document document;
    document.spec = layout.specKey;
    document.itemCount = layout.itemCount;
    document.fingerprint = layout.fingerprint;
    document.groupStarts.assign(layout.groupStarts.begin(), layout.groupStarts.end());
    document.groupHeaders = layout.groupHeaders.values();
    document.groupDurations = layout.groupDurations.values();
    document.subgroupStarts.assign(layout.subgroupStarts.begin(), layout.subgroupStarts.end());
    document.subgroupHeaders = layout.subgroupHeaders.values();
    return layoutfile::encode(document);
}

NSData *encodeGroupCache(const GroupLayout &layout) {
    const std::optional<std::string> text = groupCacheText(layout);
    return text ? [NSData dataWithBytes:text->data() length:text->size()] : nil;
}

GroupLayoutPtr decodeGroupCache(std::string_view text) {
    std::optional<layoutfile::Document> document = layoutfile::decode(text);
    if (!document) return nullptr;
    const size_t itemCount = (size_t)document->itemCount;
    GroupLayout layout =
        makeGroupLayout(itemCount, itemCount, std::vector<int64_t>(document->groupStarts.begin(), document->groupStarts.end()),
                        texts(document->groupHeaders),
                        std::vector<int64_t>(document->subgroupStarts.begin(), document->subgroupStarts.end()),
                        texts(document->subgroupHeaders));
    layout.groupDurations = std::move(document->groupDurations);
    layout.specKey = document->spec;
    layout.fingerprint = document->fingerprint;
    return std::make_shared<const GroupLayout>(std::move(layout));
}

GroupLayoutPtr decodeGroupCache(NSData *data) {
    return decodeGroupCache(std::string_view((const char *)data.bytes, data.length));
}

}  // namespace simplaylist
