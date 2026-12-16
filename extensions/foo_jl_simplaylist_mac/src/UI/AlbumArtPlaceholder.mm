//
//  AlbumArtPlaceholder.mm
//  foo_simplaylist_mac
//

#import "AlbumArtPlaceholder.h"

static NSImage *_placeholderImage = nil;

@implementation AlbumArtPlaceholder

+ (NSImage *)placeholderImage {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Create a simple placeholder with music note icon
        NSSize size = NSMakeSize(128, 128);
        _placeholderImage = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect dstRect) {
            // Background
            [[NSColor.controlBackgroundColor blendedColorWithFraction:0.13 ofColor:NSColor.labelColor] setFill];
            NSRectFill(dstRect);

            // Draw music note symbol
            NSString *musicNote = @"♫";
            NSDictionary *attrs = @{
                NSFontAttributeName: [NSFont systemFontOfSize:48 weight:NSFontWeightLight],
                NSForegroundColorAttributeName: NSColor.tertiaryLabelColor
            };
            NSSize textSize = [musicNote sizeWithAttributes:attrs];
            NSPoint point = NSMakePoint((dstRect.size.width - textSize.width) / 2,
                                        (dstRect.size.height - textSize.height) / 2);
            [musicNote drawAtPoint:point withAttributes:attrs];
            return YES;
        }];
    });
    return _placeholderImage;
}

@end
