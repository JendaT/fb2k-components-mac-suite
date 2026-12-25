//
//  DecorationStore.mm
//  foo_simplaylist_mac
//
//  core/simplaylist/DecorationCache.h, holding the objects the views draw. See DecorationStore.h.
//

#import "DecorationStore.h"

#include "simplaylist/DecorationCache.h"
#include "CoreNames.h"

@implementation RowDecoration

- (BOOL)isEmpty {
    return RowDecorationData::isEmpty(_tintRGBA, _iconId, _strikethrough, _tooltip.length > 0);
}

@end

@implementation GroupDecoration
@end

namespace {

struct IsEmptyObject {
    bool operator()(RowDecoration *row) const { return !row || row.isEmpty; }
};

}  // namespace

@implementation DecorationStore {
    DecorationCache<RowDecoration *, GroupDecoration *, IsEmptyObject> _cache;
}

- (void)setDecoration:(RowDecoration *)decoration forHandleKey:(uintptr_t)key {
    _cache.set(key, decoration);
}

- (BOOL)hasEntryForHandleKey:(uintptr_t)key {
    return _cache.hasEntry(key);
}

- (void)bindIndex:(NSInteger)index toHandleKey:(uintptr_t)key {
    _cache.bind(index, key);
}

- (BOOL)isIndexBound:(NSInteger)index {
    return _cache.isBound(index);
}

- (BOOL)getHandleKey:(uintptr_t *)outKey forIndex:(NSInteger)index {
    const std::optional<uintptr_t> key = _cache.handle(index);
    if (!key) return NO;
    *outKey = *key;
    return YES;
}

- (RowDecoration *)decorationForIndex:(NSInteger)index {
    RowDecoration *const *row = _cache.row(index);
    return row ? *row : nil;
}

- (void)setGroupDecoration:(GroupDecoration *)decoration forGroupIndex:(NSInteger)groupIndex {
    _cache.setGroup(groupIndex, decoration ? std::optional<GroupDecoration *>(decoration) : std::nullopt);
}

- (BOOL)isGroupResolved:(NSInteger)groupIndex {
    return _cache.isGroupResolved(groupIndex);
}

- (GroupDecoration *)groupDecorationForGroupIndex:(NSInteger)groupIndex {
    GroupDecoration *const *group = _cache.group(groupIndex);
    return group ? *group : nil;
}

- (void)clearIndexBindings {
    _cache.clearBindings();
}

- (void)invalidateHandleKeys:(const uintptr_t *)keys count:(NSUInteger)count {
    _cache.invalidate(keys, count);
}

- (void)invalidateAllHandles {
    _cache.invalidateAll();
}

- (void)clearGroupDecorations {
    _cache.clearGroups();
}

- (NSUInteger)handleEntryCount {
    return _cache.entryCount();
}

- (NSUInteger)bindingCount {
    return _cache.bindingCount();
}

@end
