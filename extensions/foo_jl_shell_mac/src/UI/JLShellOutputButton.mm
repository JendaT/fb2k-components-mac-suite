//
//  JLShellOutputButton.mm
//  foo_jl_shell
//

#import "JLShellOutputButton.h"
#import "JLShellMenu.h"
#import "JLShellTheme.h"

#include "Bridge.h"
#include "shell/AudioMenu.h"
#include "shell/ShellGeometry.h"
#include "shell/fb2k/SdkAudio.h"
#include "shell/fb2k/ShellContext.h"

#include <memory>

@interface JLShellOutputButton () <NSMenuDelegate>
@end

@implementation JLShellOutputButton {
    NSMenu* _menu;
    NSLayoutConstraint* _height;
    std::unique_ptr<jl::shell::AudioMenu> _audio;
}

- (instancetype)init {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, jl::shell::kCompactButtonWidth, jl::shell::kCompactButtonHeight)])) {
        self.bordered = NO;
        [self setButtonType:NSButtonTypeMomentaryChange];
        self.title = @"";
        self.contentTintColor = NSColor.secondaryLabelColor;
        self.toolTip = jl::ns(jl::shell::AudioMenu::kTip);
        self.accessibilityLabel = self.toolTip;
        self.target = self;
        self.action = @selector(showMenu:);  // keyboard and VoiceOver; a click opens on mouse-down

        _menu = [[NSMenu alloc] initWithTitle:@"Audio"];
        _menu.autoenablesItems = NO;  // "Not available" stays disabled
        _menu.delegate = self;

        self.translatesAutoresizingMaskIntoConstraints = NO;
        _height = [self.heightAnchor constraintEqualToConstant:jl::shell::kCompactButtonHeight];
        [NSLayoutConstraint activateConstraints:@[
            [self.widthAnchor constraintEqualToConstant:jl::shell::kCompactButtonWidth],
            _height,
        ]];
        _buttonHeight = jl::shell::kCompactButtonHeight;

        __weak JLShellOutputButton* weakSelf = self;
        _audio = std::make_unique<jl::shell::AudioMenu>(jl::shell::audioChoices(), jl::shell::quitState(), jl::shell::shellLog(),
                                                        [weakSelf] { [weakSelf rebuildOpenMenu]; });
    }
    return self;
}

- (void)dealloc {
    [self tearDown];
}

/// An SF Symbol's alignment insets would grow the frame past its size (as
/// the fold toggle found); the frame is the alignment rect here.
- (NSEdgeInsets)alignmentRectInsets {
    return NSEdgeInsetsZero;
}

- (void)drawRect:(NSRect)dirtyRect {
    const NSRect b = self.bounds;
    // Open while its menu shows: mouseDown opens the menu without tracking,
    // so highlighted alone never says so.
    JLShellDrawButtonWell(b, NSColor.labelColor, NSHeight(b) / 2, _audio->open() || self.highlighted);
    NSColor* tint = self.contentTintColor ?: NSColor.secondaryLabelColor;
    JLShellDrawSymbol(@"hifispeaker", NSMakeRect(6, NSMidY(b) - 8, 16, 16), tint);
    JLShellDrawSymbol(@"chevron.down", NSMakeRect(24, NSMidY(b) - 4.5, 9, 9), tint);
}

- (void)setButtonHeight:(CGFloat)buttonHeight {
    _buttonHeight = buttonHeight;
    _height.constant = buttonHeight;
}

- (void)tearDown {
    _audio->tearDown();
}

/// A device or DSP change: the open menu shows it at once.
- (void)rebuildOpenMenu {
    [self rebuildMenu:_menu];
}

#pragma mark - Menu

- (void)mouseDown:(NSEvent*)event {
    if (!self.enabled) return;
    [self showMenu:self];
}

- (BOOL)accessibilityPerformPress {
    [self showMenu:self];
    return YES;
}

- (void)showMenu:(id)sender {
    // Below the button, its leading edge aligned (as a pop-up's menu).
    const NSPoint below = NSMakePoint(0, self.isFlipped ? NSHeight(self.bounds) + 4 : -4);
    [_menu popUpMenuPositioningItem:nil atLocation:below inView:self];
}

- (NSMenu*)builtMenu {
    [self rebuildMenu:_menu];
    return _menu;
}

- (void)menuNeedsUpdate:(NSMenu*)menu {
    [self rebuildMenu:menu];
}

- (void)menuWillOpen:(NSMenu*)menu {
    _audio->setOpen(true);
    self.contentTintColor = NSColor.labelColor;
    self.needsDisplay = YES;
}

- (void)menuDidClose:(NSMenu*)menu {
    _audio->setOpen(false);
    self.contentTintColor = NSColor.secondaryLabelColor;
    self.needsDisplay = YES;
}

- (void)rebuildMenu:(NSMenu*)menu {
    const jl::shell::AudioMenu::Menu content = _audio->build();
    JLShellFillMenu(menu, content.items, content.choose);
}

@end
