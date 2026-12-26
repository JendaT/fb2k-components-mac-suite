//
//  PlorgNameCellView.mm
//  foo_plorg_mac
//

#import "PlorgNameCellView.h"

#include "Bridge.h"

using jl::plorg::NameBadge;
using jl::plorg::tree_view::kBadgeGap;
using jl::plorg::tree_view::kBadgeSize;

static NSString *symbolOf(NameBadge::Icon icon) {
    switch (icon) {
        case NameBadge::Icon::Browser: return @"books.vertical";
        case NameBadge::Icon::NowPlaying: return @"speaker.wave.2";
        case NameBadge::Icon::Link: return @"link";
        case NameBadge::Icon::Suggested: return @"arrow.triangle.2.circlepath";
        case NameBadge::Icon::Broken: return @"exclamationmark.triangle.fill";
    }
}

static NSColor *colorOf(NameBadge::Tint tint) {
    switch (tint) {
        case NameBadge::Tint::Secondary: return [NSColor secondaryLabelColor];
        case NameBadge::Tint::Accent: return [NSColor controlAccentColor];
        case NameBadge::Tint::Warning: return [NSColor systemOrangeColor];
    }
}

@implementation PlorgNameCellView {
    NSImageView *_badge;
    std::optional<NameBadge> _shown;
}

- (void)showBadge:(const std::optional<NameBadge> &)badge {
    _shown = badge;
    if (!badge && !_badge) return;
    if (!_badge) [self addBadge];
    _badge.hidden = !badge;
    self.textTrailing.constant = badge ? -(kBadgeSize + kBadgeGap) : 0;
    if (!badge) return;
    _badge.image = [NSImage imageWithSystemSymbolName:symbolOf(badge->icon) accessibilityDescription:nil];
    _badge.toolTip = jl::ns(badge->toolTip);
    _badge.accessibilityLabel = jl::ns(badge->label);
    [self tintBadge];
}

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
    [super setBackgroundStyle:backgroundStyle];
    if (_shown) [self tintBadge];
}

- (void)tintBadge {
    const BOOL selected = self.backgroundStyle == NSBackgroundStyleEmphasized;
    _badge.contentTintColor = selected ? [NSColor alternateSelectedControlTextColor] : colorOf(_shown->tint);
}

- (void)addBadge {
    _badge = [[NSImageView alloc] initWithFrame:NSZeroRect];
    _badge.translatesAutoresizingMaskIntoConstraints = NO;
    _badge.imageScaling = NSImageScaleNone;
    _badge.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:10
                                                                                 weight:NSFontWeightMedium];
    [self addSubview:_badge];
    [NSLayoutConstraint activateConstraints:@[
        [_badge.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_badge.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [_badge.widthAnchor constraintEqualToConstant:kBadgeSize],
        [_badge.heightAnchor constraintEqualToConstant:kBadgeSize],
    ]];
}

@end
