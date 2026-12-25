//
//  JLShellOutputButton.mm
//  foo_jl_shell
//

#import "JLShellOutputButton.h"
#import "JLShellTheme.h"
#import "JLShellHost.h"

#include "shell/ShellGeometry.h"
#include "shell/fb2k/ShellContext.h"

/// Posted on the main thread when core playback DSP settings change (a
/// preset chosen here or elsewhere); open buttons update their menu.
static NSString* const JLShellDspSettingsChangedNotification = @"JLShellDspSettingsChanged";

static NSString* const kNotAvailable = @"Not available";

namespace {

/// A device item's (output, device) pair.
struct JLShellDevicePair {
    GUID output;
    GUID device;
};

/// Core DSP changes reach open buttons as a notification: the callback is a
/// service for the process's lifetime; buttons observe while they live.
class jl_shell_dsp_config_callback : public dsp_config_callback {
public:
    void on_core_settings_change(const dsp_chain_config&) override {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (jl::shell::quitState().quitting()) return;
            [NSNotificationCenter.defaultCenter postNotificationName:JLShellDspSettingsChangedNotification object:nil];
        });
    }
};

FB2K_SERVICE_FACTORY(jl_shell_dsp_config_callback);

}  // namespace

@interface JLShellOutputButton () <NSMenuDelegate>
@end

@implementation JLShellOutputButton {
    NSMenu* _menu;
    NSLayoutConstraint* _height;
    service_ptr _outputCallback;  // output_manager_v2's callback, released by tearDown
    BOOL _menuOpen;
    BOOL _tornDown;
    jl::ObserverList<>::Token _quitToken;
}

- (instancetype)init {
    if ((self = [super initWithFrame:NSMakeRect(0, 0, jl::shell::kCompactButtonWidth, jl::shell::kCompactButtonHeight)])) {
        self.bordered = NO;
        [self setButtonType:NSButtonTypeMomentaryChange];
        self.title = @"";
        self.contentTintColor = NSColor.secondaryLabelColor;
        self.toolTip = @"Output device and DSP preset";
        self.accessibilityLabel = @"Output device and DSP preset";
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

        [self registerCallbacks];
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
    JLShellDrawButtonWell(b, NSColor.labelColor, NSHeight(b) / 2, _menuOpen || self.highlighted);
    NSColor* tint = self.contentTintColor ?: NSColor.secondaryLabelColor;
    JLShellDrawSymbol(@"hifispeaker", NSMakeRect(6, NSMidY(b) - 8, 16, 16), tint);
    JLShellDrawSymbol(@"chevron.down", NSMakeRect(24, NSMidY(b) - 4.5, 9, 9), tint);
}

- (void)setButtonHeight:(CGFloat)buttonHeight {
    _buttonHeight = buttonHeight;
    _height.constant = buttonHeight;
}

#pragma mark - Callbacks

- (void)registerCallbacks {
    if (jl::shell::quitState().quitting()) return;
    __weak JLShellOutputButton* weakSelf = self;
    try {
        output_manager_v2::ptr manager;
        if (output_manager_v2::tryGet(manager)) {
            _outputCallback = manager->addCallback([weakSelf] {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (jl::shell::quitState().quitting()) return;
                    [weakSelf sourcesChanged];
                });
            });
        }
    } catch (...) {
        JLShellLog(@"shell button: output device callback unavailable");
    }
    NSNotificationCenter* center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(dspChanged:) name:JLShellDspSettingsChangedNotification object:nil];
    _quitToken = jl::shell::quitState().onQuit(jl::shell::QuitStage::Panels, [weakSelf] {
        @autoreleasepool { [weakSelf tearDown]; }
    });
}

- (void)tearDown {
    if (_tornDown) return;
    _tornDown = YES;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    _quitToken.reset();
    // Releasing the token removes the callback (output_manager_v2::addCallback).
    try {
        _outputCallback.release();
    } catch (...) {
    }
}

- (void)dspChanged:(NSNotification*)notification {
    [self sourcesChanged];
}

/// A device or DSP change: an open menu shows it at once.
- (void)sourcesChanged {
    if (_tornDown || !_menuOpen) return;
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
    _menuOpen = YES;
    self.contentTintColor = NSColor.labelColor;
    self.needsDisplay = YES;
}

- (void)menuDidClose:(NSMenu*)menu {
    _menuOpen = NO;
    self.contentTintColor = NSColor.secondaryLabelColor;
    self.needsDisplay = YES;
}

static NSMenuItem* JLShellSectionHeader(NSString* title) {
    if (@available(macOS 14.0, *)) return [NSMenuItem sectionHeaderWithTitle:title];
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
    item.enabled = NO;
    return item;
}

static NSMenuItem* JLShellNotAvailableItem(void) {
    NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:kNotAvailable action:nil keyEquivalent:@""];
    item.enabled = NO;
    return item;
}

/// Output Device, a separator, DSP Preset; nothing else.
- (void)rebuildMenu:(NSMenu*)menu {
    [menu removeAllItems];
    [menu addItem:JLShellSectionHeader(@"Output Device")];
    NSArray<NSMenuItem*>* devices = [self deviceItems];
    for (NSMenuItem* item in devices.count ? devices : @[JLShellNotAvailableItem()]) [menu addItem:item];
    [menu addItem:[NSMenuItem separatorItem]];
    [menu addItem:JLShellSectionHeader(@"DSP Preset")];
    NSArray<NSMenuItem*>* presets = [self presetItems];
    for (NSMenuItem* item in presets.count ? presets : @[JLShellNotAvailableItem()]) [menu addItem:item];
}

/// One radio item per device, the configured one checked; empty when the
/// manager is missing or quitting.
- (NSArray<NSMenuItem*>*)deviceItems {
    NSMutableArray<NSMenuItem*>* items = [NSMutableArray array];
    if (jl::shell::quitState().quitting()) return items;
    try {
        output_manager_v2::ptr manager;
        if (!output_manager_v2::tryGet(manager)) return items;
        const outputCoreConfig_t config = manager->getCoreConfig();
        manager->listDevices([&](const char* fullName, const GUID& output, const GUID& device) {
            NSString* title = fullName ? [NSString stringWithUTF8String:fullName] : nil;
            NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title ?: @"?" action:@selector(chooseDevice:) keyEquivalent:@""];
            item.target = self;
            const JLShellDevicePair pair{output, device};
            item.representedObject = [NSData dataWithBytes:&pair length:sizeof(pair)];
            item.state = (output == config.m_output && device == config.m_device) ? NSControlStateValueOn
                                                                                   : NSControlStateValueOff;
            [items addObject:item];
        });
    } catch (...) {
        [items removeAllObjects];
    }
    return items;
}

/// One radio item per DSP preset, the selected one checked; empty when the
/// manager is missing or quitting.
- (NSArray<NSMenuItem*>*)presetItems {
    NSMutableArray<NSMenuItem*>* items = [NSMutableArray array];
    if (jl::shell::quitState().quitting()) return items;
    try {
        dsp_config_manager_v2::ptr manager;
        if (!dsp_config_manager_v2::tryGet(manager)) return items;
        const size_t count = manager->get_preset_count();
        const size_t selected = manager->get_selected_preset();
        for (size_t i = 0; i < count; ++i) {
            pfc::string8 name;
            manager->get_preset_name(i, name);
            NSString* title = [NSString stringWithUTF8String:name.c_str()];
            NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title.length ? title : @"?"
                                                          action:@selector(choosePreset:)
                                                   keyEquivalent:@""];
            item.target = self;
            item.tag = (NSInteger)i;
            item.state = (i == selected) ? NSControlStateValueOn : NSControlStateValueOff;
            [items addObject:item];
        }
    } catch (...) {
        [items removeAllObjects];
    }
    return items;
}

- (void)chooseDevice:(NSMenuItem*)sender {
    NSData* data = sender.representedObject;
    if (jl::shell::quitState().quitting() || ![data isKindOfClass:[NSData class]] || data.length != sizeof(JLShellDevicePair)) return;
    JLShellDevicePair pair;
    [data getBytes:&pair length:sizeof(pair)];
    try {
        output_manager_v2::ptr manager;
        if (output_manager_v2::tryGet(manager)) manager->setCoreConfigDevice(pair.output, pair.device);
        JLShellLog([NSString stringWithFormat:@"shell button: output device %@", sender.title]);
    } catch (...) {
        JLShellLog(@"shell button: could not set the output device");
    }
}

- (void)choosePreset:(NSMenuItem*)sender {
    if (jl::shell::quitState().quitting() || sender.tag < 0) return;
    try {
        dsp_config_manager_v2::ptr manager;
        if (dsp_config_manager_v2::tryGet(manager) && (size_t)sender.tag < manager->get_preset_count()) {
            manager->select_preset((size_t)sender.tag);
            JLShellLog([NSString stringWithFormat:@"shell button: DSP preset %@", sender.title]);
        }
    } catch (...) {
        JLShellLog(@"shell button: could not select the DSP preset");
    }
}

@end
