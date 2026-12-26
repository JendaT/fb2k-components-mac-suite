//
//  BiographyEmptyView.mm
//  foo_jl_biography_mac
//
//  Empty state view when no track is playing
//  Uses manual layout to avoid Auto Layout interfering with parent sizing
//

#import "BiographyEmptyView.h"
#import "Bridge.h"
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
    self.messageLabel.stringValue = jl::ns(jl::biography::emptyMessage({}));
    self.messageLabel.font = [NSFont systemFontOfSize:13];
    self.messageLabel.textColor = [NSColor secondaryLabelColor];
    self.messageLabel.alignment = NSTextAlignmentCenter;
    self.messageLabel.bordered = NO;
    self.messageLabel.editable = NO;
    self.messageLabel.selectable = NO;
    self.messageLabel.backgroundColor = [NSColor clearColor];
    self.messageLabel.lineBreakMode = NSLineBreakByWordWrapping;

    [self addSubview:self.iconView];
    [self addSubview:self.messageLabel];
}

- (void)layout {
    [super layout];

    const NSRect lines = NSMakeRect(0, 0, jl::biography::messageWidth(self.bounds.size.width), CGFLOAT_MAX);
    [self.messageLabel setFrameSize:[self.messageLabel.cell cellSizeForBounds:lines]];

    const auto layout = jl::biography::pictureAndText(jl::size(self.bounds.size), jl::biography::kEmptyIconSide,
                                                      jl::size(self.messageLabel.frame.size));
    self.iconView.frame = jl::cg(layout.picture);
    self.messageLabel.frame = jl::cg(layout.text);
}

- (void)setMessage:(NSString *)message {
    self.messageLabel.stringValue = message ?: jl::ns(jl::biography::emptyMessage({}));
    [self setNeedsLayout:YES];
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(-1, -1);
}

@end
