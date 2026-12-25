//
//  DecorationCoordinator.mm
//  foo_simplaylist_mac
//
//  See DecorationCoordinator.h.
//

#import "DecorationCoordinator.h"

#include "simplaylist/fb2k/RowDecorators.h"
#include "../Core/CoreNames.h"
#include "../Core/ShutdownGate.h"
#include "HostServices.h"

#include <memory>
#include <vector>

namespace {

RowDecoration *rowDecorationOf(const RowDecorationData &row) {
    RowDecoration *decoration = [[RowDecoration alloc] init];
    decoration.tintRGBA = row.tintRGBA;
    decoration.iconId = row.iconId;
    decoration.iconRGBA = row.iconRGBA;
    decoration.strikethrough = row.strikethrough;
    if (!row.tooltip.empty()) decoration.tooltip = [NSString stringWithUTF8String:row.tooltip.c_str()];
    return decoration;
}

GroupDecoration *groupDecorationOf(const GroupDecorationData &group) {
    GroupDecoration *decoration = [[GroupDecoration alloc] init];
    if (!group.badgeText.empty()) decoration.badgeText = [NSString stringWithUTF8String:group.badgeText.c_str()];
    decoration.badgeRGBA = group.badgeRGBA;
    decoration.iconId = group.iconId;
    return decoration;
}

// The answers as the objects the views draw.
class StoredAnswers final : public DecorationAnswers {
public:
    DecorationStore *const store = [[DecorationStore alloc] init];

    size_t entryCount() const override { return store.handleEntryCount; }
    bool hasEntry(uintptr_t handle) const override { return [store hasEntryForHandleKey:handle]; }
    std::optional<uintptr_t> handle(int64_t index) const override {
        uintptr_t key = 0;
        return [store getHandleKey:&key forIndex:(NSInteger)index] ? std::optional<uintptr_t>(key) : std::nullopt;
    }
    void bind(int64_t index, uintptr_t handle) override { [store bindIndex:(NSInteger)index toHandleKey:handle]; }
    void set(uintptr_t handle, const RowDecorationData &row) override {
        [store setDecoration:rowDecorationOf(row) forHandleKey:handle];
    }
    bool isGroupResolved(int64_t group) const override { return [store isGroupResolved:(NSInteger)group]; }
    void setGroup(int64_t group, const std::optional<GroupDecorationData> &decoration) override {
        [store setGroupDecoration:decoration ? groupDecorationOf(*decoration) : nil forGroupIndex:(NSInteger)group];
    }
    void clearBindings() override { [store clearIndexBindings]; }
    void clearGroups() override { [store clearGroupDecorations]; }
    void invalidate(const uintptr_t *handles, size_t count) override { [store invalidateHandleKeys:handles count:count]; }
    void invalidateAll() override { [store invalidateAllHandles]; }
};

}  // namespace

@implementation DecorationCoordinator {
    StoredAnswers _answers;
    std::unique_ptr<RowDecorators> _decorators;
}

+ (instancetype)coordinatorWithInvalidationHandler:(void (^)(void))invalidationHandler {
    DecorationCoordinator *coordinator = [[DecorationCoordinator alloc] init];
    void (^handler)(void) = [invalidationHandler copy];
    coordinator->_decorators = RowDecorators::make({simplaylist::hostExecutor(), simplaylist::hostQuitGate(),
                                                    coordinator->_answers, [handler] { handler(); }});
    return coordinator->_decorators ? coordinator : nil;
}

- (DecorationStore *)store {
    return _answers.store;
}

- (void)shutdown {
    if (_decorators) _decorators->shutdown();
}

- (void)prepareTrackIndices:(NSIndexSet *)indices inPlaylist:(t_size)playlist {
    __block std::vector<IndexRange> places;
    [indices enumerateRangesUsingBlock:^(NSRange range, BOOL *) {
        places.push_back({range.location, NSMaxRange(range)});
    }];
    _decorators->prepareTracks(places, playlist);
}

- (void)prepareGroup:(NSInteger)groupIndex
              header:(NSString *)header
          indexRange:(NSRange)indexRange
          inPlaylist:(t_size)playlist {
    _decorators->prepareGroup(groupIndex, header.UTF8String ?: "", {indexRange.location, NSMaxRange(indexRange)}, playlist);
}

- (void)noteIndexMappingChanged {
    _decorators->mappingChanged();
}

- (void)noteGroupsChanged {
    _decorators->groupsChanged();
}

- (void)handleMetadbChanged:(metadb_handle_list_cref)changed {
    _decorators->tagsChanged(changed);
}

#pragma mark - Context actions

- (BOOL)appendContextActionsToMenu:(NSMenu *)menu forHandles:(metadb_handle_list_cref)handles {
    const std::vector<DecoratorAction> actions = _decorators->actions(handles);
    if (actions.empty()) return NO;
    [menu addItem:[NSMenuItem separatorItem]];
    for (const DecoratorAction &action : actions) {
        NSMenuItem *item = [[NSMenuItem alloc]
            initWithTitle:[NSString stringWithUTF8String:action.title.c_str()] ?: @""
                   action:@selector(decorationActionInvoked:)
            keyEquivalent:@""];
        item.target = self;
        item.enabled = action.enabled;  // Host menus disable auto-enablement
        item.representedObject = @[@(action.provider), @(action.id), @(action.enabled)];
        [menu addItem:item];
    }
    return YES;
}

// NSMenu auto-enablement path: honor the provider's enabled flag.
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(decorationActionInvoked:)) {
        NSArray *context = item.representedObject;
        if (![context isKindOfClass:[NSArray class]]) return YES;
        return context.count < 3 || [context[2] boolValue];
    }
    return YES;
}

- (void)decorationActionInvoked:(NSMenuItem *)item {
    NSArray *context = item.representedObject;
    if (![context isKindOfClass:[NSArray class]] || context.count != 3) return;
    _decorators->run([context[0] unsignedLongValue], [context[1] unsignedIntValue]);
}

@end
