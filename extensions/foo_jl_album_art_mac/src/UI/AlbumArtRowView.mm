//
//  AlbumArtRowView.mm
//  foo_jl_album_art_mac
//

#import "AlbumArtRowView.h"

@implementation AlbumArtRowView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.drawsBackground = NO;
        self.borderType = NSNoBorder;
        self.automaticallyAdjustsContentInsets = NO;
        self.verticalScrollElasticity = NSScrollElasticityNone;
        self.horizontalScrollElasticity = NSScrollElasticityAutomatic;
    }
    return self;
}

- (void)scrollWheel:(NSEvent *)event {
    const CGFloat dy = event.scrollingDeltaY;
    const BOOL wheel = event.phase == NSEventPhaseNone && event.momentumPhase == NSEventPhaseNone;
    NSClipView *clip = self.contentView;
    if (!wheel || dy == 0 || event.scrollingDeltaX != 0 || NSWidth(self.documentView.frame) <= NSWidth(clip.bounds)) {
        [super scrollWheel:event];
        return;
    }
    NSRect to = clip.bounds;
    to.origin.x -= dy * (event.hasPreciseScrollingDeltas ? 1 : 16);  // else it counts in lines
    [clip scrollToPoint:[clip constrainBoundsRect:to].origin];
    [self reflectScrolledClipView:clip];
}

@end
