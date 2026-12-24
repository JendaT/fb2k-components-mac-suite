//
//  BiographyEmptyView.mm
//  foo_jl_biography_mac
//
//  Empty state view when no track is playing
//  Uses manual layout to avoid Auto Layout interfering with parent sizing
//

#import "BiographyEmptyView.h"
#import "CoreGeometry.h"
#import "../Core/CoreStrings.h"
#include "biography/BiographyText.h"
#include "biography/StatusLayout.h"

@interface BiographyEmptyView ()

@property (nonatomic, strong) NSImageView *iconView;
@property (nonatomic, strong) NSTextField *messageLabel;

@end

@implementation BiographyEmptyView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self setupViews];
    }
    return self;
}

- (void)setupViews {
    // Create icon - will be positioned in layout
    NSImage *musicIcon = [NSImage imageWithSystemSymbolName:@"music.note"
                                   accessibilityDescription:@"No music"];
    self.iconView = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, jl::biography::kEmptyIconSide, jl::biography::kEmptyIconSide)];
    self.iconView.image = musicIcon;
    self.iconView.contentTintColor = [NSColor tertiaryLabelColor];
    self.iconView.imageScaling = NSImageScaleProportionallyUpOrDown;

    // Create message label
    self.messageLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.messageLabel.stringValue = toNSString(jl::biography::emptyMessage({}));
    self.messageLabel.font = [NSFont systemFontOfSize:13];
    self.messageLabel.textColor = [NSColor secondaryLabelColor];
    self.messageLabel.alignment = NSTextAlignmentCenter;
    self.messageLabel.bordered = NO;
    self.messageLabel.editable = NO;
    self.messageLabel.selectable = NO;
    self.messageLabel.backgroundColor = [NSColor clearColor];

    [self addSubview:self.iconView];
    [self addSubview:self.messageLabel];
}

- (void)layout {
    [super layout];

    // Size the label to fit
    [self.messageLabel sizeToFit];

    const auto layout = jl::biography::pictureAndText(toCore(self.bounds.size), jl::biography::kEmptyIconSide,
                                                      toCore(self.messageLabel.frame.size));
    self.iconView.frame = toNSRect(layout.picture);
    self.messageLabel.frame = toNSRect(layout.text);
}

- (void)setMessage:(NSString *)message {
    self.messageLabel.stringValue = message ?: toNSString(jl::biography::emptyMessage({}));
    [self setNeedsLayout:YES];
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(-1, -1);
}

@end
