//
//  PlaylistSelectionModel.mm
//  foo_simplaylist_mac
//
//  Pure selection state machine — see PlaylistSelectionModel.h.
//  Algorithms moved verbatim from SimPlaylistView; behavior is unchanged.
//

#import "PlaylistSelectionModel.h"

#import "Bridge.h"
#import "GroupLists.h"
#import "PlaylistLayoutModel.h"
#include "simplaylist/SelectionModel.h"
#include "CoreNames.h"

#include <memory>
#include <optional>

namespace {

struct ObjectTrack final : simplaylist::PressedTrack {
    explicit ObjectTrack(id o) : object(o) {}
    bool same(const simplaylist::PressedTrack &other) const override {
        return [object isEqual:static_cast<const ObjectTrack &>(other).object];
    }
    id object;
};

}  // namespace

simplaylist::PressedTrackPtr simplaylist::pressedTrack(id track) {
    return track ? std::make_shared<ObjectTrack>(track) : nullptr;
}

@implementation PlaylistSelectionModel {
    std::unique_ptr<simplaylist::SelectionModel> _model;
    // The model's selection as the one set handed out: rewritten in place after each change (-mirrorSelection).
    NSMutableIndexSet *_selectedIndices;
}

- (instancetype)initWithLayout:(PlaylistLayoutModel *)layout {
    self = [super init];
    if (self) {
        _layout = layout;
        _model = std::make_unique<simplaylist::SelectionModel>(layout.model);
        _selectedIndices = [NSMutableIndexSet indexSet];
    }
    return self;
}

- (void)mirrorSelection {
    [_selectedIndices removeAllIndexes];
    for (const auto &range : _model->selected().ranges()) {
        [_selectedIndices addIndexesInRange:NSMakeRange((NSUInteger)range.begin, (NSUInteger)(range.end - range.begin))];
    }
}

- (NSIndexSet *)selectedIndices { return _selectedIndices; }
- (NSInteger)focusIndex { return _model->focus; }
- (void)setFocusIndex:(NSInteger)focusIndex { _model->focus = focusIndex; }
- (NSInteger)anchorIndex { return _model->anchor; }
- (void)setAnchorIndex:(NSInteger)anchorIndex { _model->anchor = anchorIndex; }

- (void)selectPlaylistIndex:(NSInteger)playlistIndex extendFromAnchor:(BOOL)extend {
    _model->select(playlistIndex, extend);
    [self mirrorSelection];
}

- (void)togglePlaylistIndex:(NSInteger)playlistIndex {
    _model->toggle(playlistIndex);
    [self mirrorSelection];
}

- (void)addIndexesInRange:(NSRange)range {
    _model->add(simplaylist::indexRange(range));
    [self mirrorSelection];
}

- (void)replaceSelection:(NSIndexSet *)indices {
    _model->replace(jl::indexSet(indices));
    [self mirrorSelection];
}

- (void)selectAll {
    _model->selectAll();
    [self mirrorSelection];
}

- (void)deselectAll {
    _model->deselectAll();
    [self mirrorSelection];
}

- (void)clickGroupRange:(NSRange)range commandKey:(BOOL)hasCmd shiftKey:(BOOL)hasShift {
    if (range.location == NSNotFound) return;
    _model->clickGroup(simplaylist::indexRange(range), hasCmd, hasShift);
    [self mirrorSelection];
}

- (void)pressPlaylistIndex:(NSInteger)playlistIndex track:(id)track { _model->press(playlistIndex, simplaylist::pressedTrack(track)); }
- (void)holdClickOnPress { _model->holdClickOnPress(); }
- (void)keepPressIfTrackIsAt:(id (^)(NSInteger))trackAt {
    _model->keepPressIfTrackIsAt([trackAt](int64_t index) { return simplaylist::pressedTrack(trackAt(index)); });
}
- (void)dropHeldClick { _model->dropHeldClick(); }
- (void)dropPress { _model->dropPress(); }
- (NSInteger)pressedPlaylistIndex { return _model->pressed(); }

- (BOOL)commitHeldClick {
    const BOOL selected = _model->commitHeldClick();
    if (selected) [self mirrorSelection];
    return selected;
}

- (NSInteger)moveFocusBy:(NSInteger)delta extendSelection:(BOOL)extend {
    const NSInteger row = _model->moveFocusBy(delta, extend);
    if (row >= 0) [self mirrorSelection];
    return row;
}

- (const simplaylist::SelectionModel &)model { return *_model; }

- (void)change:(const std::function<void(simplaylist::SelectionModel &)> &)change {
    change(*_model);
    [self mirrorSelection];
}

@end
