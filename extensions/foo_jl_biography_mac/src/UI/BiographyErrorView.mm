//
//  BiographyErrorView.mm
//  foo_jl_biography_mac
//
//  A message with a button to try again
//

#import "BiographyErrorView.h"
#import "Bridge.h"
#include "biography/BiographyText.h"
#include "biography/StatusLayout.h"

@interface BiographyErrorView ()

@property (nonatomic, strong) NSTextField *messageLabel;
@property (nonatomic, strong) NSButton *retryButton;

@end

@implementation BiographyErrorView

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self setupViews];
    }
    return self;
}

- (void)setupViews {
    self.messageLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.messageLabel.font = [NSFont systemFontOfSize:13];
    self.messageLabel.textColor = [NSColor secondaryLabelColor];
    self.messageLabel.alignment = NSTextAlignmentCenter;
    self.messageLabel.bordered = NO;
    self.messageLabel.editable = NO;
    self.messageLabel.selectable = NO;
    self.messageLabel.backgroundColor = [NSColor clearColor];
    self.messageLabel.lineBreakMode = NSLineBreakByWordWrapping;

    self.retryButton = [NSButton buttonWithTitle:jl::ns(jl::biography::kTryAgain) target:self action:@selector(retryTapped:)];
    self.retryButton.bezelStyle = NSBezelStyleRounded;

    [self addSubview:self.messageLabel];
    [self addSubview:self.retryButton];
}

- (void)layout {
    [super layout];

    const NSRect lines = NSMakeRect(0, 0, jl::biography::messageWidth(self.bounds.size.width), CGFLOAT_MAX);
    [self.messageLabel setFrameSize:[self.messageLabel.cell cellSizeForBounds:lines]];
    [self.retryButton sizeToFit];

    const auto layout = jl::biography::textAndButton(jl::size(self.bounds.size), jl::size(self.messageLabel.frame.size),
                                                     jl::size(self.retryButton.frame.size));
    self.messageLabel.frame = jl::cg(layout.text);
    self.retryButton.frame = jl::cg(layout.button);
}

- (void)setMessage:(NSString *)message {
    self.messageLabel.stringValue = message;
    [self setNeedsLayout:YES];
}

- (void)retryTapped:(id)sender {
    if ([self.delegate respondsToSelector:@selector(errorViewDidTapRetry:)]) {
        [self.delegate errorViewDidTapRetry:self];
    }
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(-1, -1);
}

@end
