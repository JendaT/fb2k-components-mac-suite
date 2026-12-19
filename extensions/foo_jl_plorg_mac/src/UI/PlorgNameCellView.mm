//
//  PlorgNameCellView.mm
//  foo_plorg_mac
//

#import "PlorgNameCellView.h"

#import "../Integration/LinkTypes.h"

static const CGFloat kBadgeSize = 13;
static const CGFloat kBadgeGap = 4;

@implementation PlorgNameCellView {
    NSImageView *_badge;
}

- (void)setLink:(PlorgLinkInfo *)link {
    _link = link;
    [self updateBadge];
}

- (void)setRole:(PlorgPlaylistRole)role {
    _role = role;
    [self updateBadge];
}

- (void)updateBadge {
    const BOOL show = _link != nil || _role != PlorgPlaylistRoleNone;
    if (!show && !_badge) return;
    if (!_badge) [self addBadge];
    _badge.hidden = !show;
    self.textTrailing.constant = show ? -(kBadgeSize + kBadgeGap) : 0;
    if (!show) return;
    if (_link) {
        [self showLink:_link];
    } else {
        [self showRole:_role];
    }
    [self tintBadge];
}

- (void)showRole:(PlorgPlaylistRole)role {
    const BOOL browser = role == PlorgPlaylistRoleBrowser;
    _badge.image = [NSImage imageWithSystemSymbolName:browser ? @"books.vertical" : @"speaker.wave.2"
                             accessibilityDescription:nil];
    _badge.toolTip = browser
        ? @"SimPlaylist's Browser: what you browse shows here. Playing from it continues in Now Playing."
        : @"SimPlaylist's Now Playing: what you play from the Browser is copied here and plays here.";
    _badge.accessibilityLabel = _badge.toolTip;
}

- (void)showLink:(PlorgLinkInfo *)link {
    NSString *symbol = @"link";
    if (link.state == PlorgLinkStateSuggested) symbol = @"arrow.triangle.2.circlepath";
    if (link.state == PlorgLinkStateBroken) symbol = @"exclamationmark.triangle.fill";
    _badge.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    _badge.toolTip = [NSString stringWithFormat:@"%@: %@\n%@", link.remoteName, link.remotePath, link.sentence];
    _badge.accessibilityLabel = [NSString stringWithFormat:@"Linked to %@: %@. %@", link.remoteName, link.remotePath,
                                 link.sentence];
}

- (void)setBackgroundStyle:(NSBackgroundStyle)backgroundStyle {
    [super setBackgroundStyle:backgroundStyle];
    if (_link || _role != PlorgPlaylistRoleNone) [self tintBadge];
}

- (void)tintBadge {
    NSColor *color = [NSColor secondaryLabelColor];
    if (self.backgroundStyle == NSBackgroundStyleEmphasized) {
        color = [NSColor alternateSelectedControlTextColor];
    } else if (_link.state == PlorgLinkStateSuggested) {
        color = [NSColor controlAccentColor];
    } else if (_link.state == PlorgLinkStateBroken) {
        color = [NSColor systemOrangeColor];
    }
    _badge.contentTintColor = color;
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
