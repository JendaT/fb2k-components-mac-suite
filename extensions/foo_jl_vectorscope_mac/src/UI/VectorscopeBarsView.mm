//
//  VectorscopeBarsView.mm
//  foo_jl_vectorscope_mac
//

#import "VectorscopeBarsView.h"

@implementation VectorscopeBarsView

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) self.wantsLayer = YES;
    return self;
}

- (BOOL)isOpaque { return NO; }
- (NSView *)hitTest:(NSPoint)point { return nil; }   // the mouse is the scope view's

- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];
    if (self.drawHandler) self.drawHandler();
}

@end
