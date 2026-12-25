//
//  ArtworkSelection.mm
//  foo_jl_album_art_mac
//

#import "ArtworkSelection.h"

@implementation ArtworkSelection {
    NSMutableDictionary<NSNumber *, ArtworkResult *> *_results;
    NSMutableDictionary<NSNumber *, id> *_images;
    NSNumber *_followingType;  // the type whose tick follows the screen
    BOOL _opened;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _results = [NSMutableDictionary dictionary];
        _images = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)showResult:(nullable ArtworkResult *)result {
    _shownResult = result;
    _shownImage = nil;
    if (!result) return;

    NSNumber *type = @(result.artworkType);
    if (!_opened) {
        _opened = YES;
        _followingType = type;
    }
    if ([_followingType isEqual:type] && ![_results[type] isEqual:result]) {
        _results[type] = result;
        [_images removeObjectForKey:type];
    }
}

- (void)setShownImage:(nullable id)image {
    _shownImage = image;
    if (image && self.shownIsTicked) {
        _images[@(_shownResult.artworkType)] = image;
    }
}

- (BOOL)shownIsTicked {
    return _shownResult && [_results[@(_shownResult.artworkType)] isEqual:_shownResult];
}

- (void)tickShown:(BOOL)ticked {
    if (!_shownResult || !_shownImage) return;

    NSNumber *type = @(_shownResult.artworkType);
    if ([_followingType isEqual:type]) _followingType = nil;
    _results[type] = ticked ? _shownResult : nil;
    _images[type] = ticked ? _shownImage : nil;
}

- (NSDictionary<NSNumber *, ArtworkResult *> *)chosenResults {
    NSMutableDictionary<NSNumber *, ArtworkResult *> *chosen = [NSMutableDictionary dictionary];
    for (NSNumber *type in _images) {
        chosen[type] = _results[type];
    }
    return chosen;
}

- (NSDictionary<NSNumber *, id> *)chosenImages {
    return [_images copy];
}

@end
