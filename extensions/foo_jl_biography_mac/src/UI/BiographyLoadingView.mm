//
//  BiographyLoadingView.mm
//  foo_jl_biography_mac
//
//  Loading state view with spinner
//  Uses manual layout to avoid Auto Layout interfering with parent sizing
//

#import "BiographyLoadingView.h"
#import "Bridge.h"
#include "biography/BiographyText.h"
#include "biography/StatusLayout.h"

@interface BiographyLoadingView ()

@property (nonatomic, strong) NSProgressIndicator *spinner;
@property (nonatomic, strong) NSTextField *messageLabel;

@end

@implementation BiographyLoadingView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self setupViews];
    }
    return self;
}

- (void)setupViews {
    // Create spinner
    self.spinner = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, jl::biography::kSpinnerSide, jl::biography::kSpinnerSide)];
    self.spinner.style = NSProgressIndicatorStyleSpinning;
    self.spinner.controlSize = NSControlSizeRegular;
    self.spinner.displayedWhenStopped = NO;

    // Create message label
    self.messageLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.messageLabel.stringValue = jl::ns(jl::biography::loadingMessage({}));
    self.messageLabel.font = [NSFont systemFontOfSize:13];
    self.messageLabel.textColor = [NSColor secondaryLabelColor];
    self.messageLabel.alignment = NSTextAlignmentCenter;
    self.messageLabel.bordered = NO;
    self.messageLabel.editable = NO;
    self.messageLabel.selectable = NO;
    self.messageLabel.backgroundColor = [NSColor clearColor];
    self.messageLabel.lineBreakMode = NSLineBreakByWordWrapping;

    [self addSubview:self.spinner];
    [self addSubview:self.messageLabel];
}

- (void)layout {
    [super layout];

    const NSRect lines = NSMakeRect(0, 0, jl::biography::messageWidth(self.bounds.size.width), CGFLOAT_MAX);
    [self.messageLabel setFrameSize:[self.messageLabel.cell cellSizeForBounds:lines]];

    const auto layout = jl::biography::pictureAndText(jl::size(self.bounds.size), jl::biography::kSpinnerSide,
                                                      jl::size(self.messageLabel.frame.size));
    self.spinner.frame = jl::cg(layout.picture);
    self.messageLabel.frame = jl::cg(layout.text);
}

- (void)setMessage:(NSString *)message {
    self.messageLabel.stringValue = message;
    [self setNeedsLayout:YES];
}

- (void)startAnimating {
    [self.spinner startAnimation:nil];
}

- (void)stopAnimating {
    [self.spinner stopAnimation:nil];
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(-1, -1);
}

@end
