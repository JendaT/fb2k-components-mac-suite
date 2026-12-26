//
//  ColumnFitter.mm
//  foo_simplaylist_mac
//
//  See ColumnFitter.h.
//

#import "ColumnFitter.h"
#import "../src/Core/ColumnDefinition.h"

#include "simplaylist/ColumnWidths.h"

#include <optional>

@implementation ColumnFitter {
    std::optional<columns::Fitter> _core;
}

- (instancetype)initWithForceFill:(BOOL)forceFill {
    self = [super init];
    if (self) {
        _core.emplace((bool)forceFill);
        _displayColumns = @[];
    }
    return self;
}

- (BOOL)forceFill { return _core->forceFill(); }
- (NSInteger)fillIndex { return _core->fillIndex() ? (NSInteger)*_core->fillIndex() : -1; }

- (void)setColumns:(NSArray<ColumnDefinition *> *)stored {
    _core->setColumns(coreColumns(stored));
    _displayColumns = _core->fillIndex() ? columnDefinitions(_core->display(), stored) : stored;
}

- (BOOL)fitToWidth:(CGFloat)available scale:(CGFloat)scale { return _core->fit(available, scale); }
- (void)refillToWidth:(CGFloat)available scale:(CGFloat)scale { _core->refill(available, scale); }
- (void)holdWidthsAtRoom:(CGFloat)room { _core->hold(room); }
- (BOOL)restoreHeldWidthsAtRoom:(CGFloat)room { return _core->restoreHeld(room); }
- (void)releaseHeldWidths { _core->release(); }
- (void)noteHeldStepAtRoom:(CGFloat)room { _core->noteHeldStep(room); }
- (BOOL)holdAgainIfMovedAtRoom:(CGFloat)room { return _core->holdAgainIfMoved(room); }

@end
