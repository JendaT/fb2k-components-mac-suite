//
//  AlbumArtPreferences.mm
//  foo_jl_album_art_mac
//

#import "AlbumArtPreferences.h"
#import "SaveDialogs.h"
#import "../Integration/OnlineSearch.h"
#include "../Integration/ComponentInfo.h"
#import "../../../../shared/PreferencesCommon.h"
#include "Bridge.h"
#include "album_art/ArtPreferences.h"
#include "album_art/fb2k/HostPanel.h"

using jl::SettingRow;
using Kind = jl::SettingRow::Kind;

static const CGFloat kWidth = 460, kTop = 20, kControlLeft = 200, kGap = 8;

@interface AlbumArtFlippedView : NSView
@end
@implementation AlbumArtFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {
struct ShownRow {
    SettingRow row;
    NSControl *control = nil;                                      // nil for a heading or a text that never changes
};
}

@implementation AlbumArtPreferences {
    AlbumArtFlippedView *_page;
    std::vector<ShownRow> _rows;                                   // a control's tag is its index here
    std::shared_ptr<jl::SettingsStore> _settings;
    jl::ObserverList<>::Token _changes;
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _settings = AlbumArtSettings();
        __weak AlbumArtPreferences *weakSelf = self;
        _changes = jl::album_art::artSettingsChanged().add([weakSelf] { [weakSelf showValues]; });
        // The choice remembered by a save, and a sign-in to TIDAL, come from elsewhere without a word.
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(windowIsKey:) name:NSWindowDidBecomeKeyNotification object:nil];
    }
    return self;
}

- (void)loadView {
    _page = [[AlbumArtFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kWidth, 0)];
    [self buildUI];
    // The page scrolls when the preferences window is shorter than it.
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:_page.frame];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.documentView = _page;
    self.view = scroll;
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self showValues];
}

- (void)windowIsKey:(NSNotification *)notification {
    if (self.viewLoaded && notification.object == self.view.window) [self showValues];
}

#pragma mark - Building the page

- (void)buildUI {
    CGFloat y = kTop;
    NSTextField *title = JLCreatePreferencesTitle(@JL_PREFERENCES_TITLE);
    [self add:title at:NSMakePoint(JLPrefsLeftMargin, y)];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));
    y += 30;

    const std::vector<SettingRow> rows = jl::album_art::artPage({.tidal = AlbumArtTidalState});
    for (std::size_t i = 0; i < rows.size(); ++i) {
        const BOOL goesOn = i + 1 < rows.size() && rows[i + 1].sameLine;
        const CGFloat height = [self addRow:rows[i] at:y goesOn:goesOn];
        if (!goesOn) y += height;
    }
    [_page setFrameSize:NSMakeSize(kWidth, y + kTop)];
    [self showValues];
}

/// Gives the height of its line.
- (CGFloat)addRow:(const SettingRow &)row at:(CGFloat)y goesOn:(BOOL)goesOn {
    NSString *label = jl::ns(row.label);
    NSControl *control = nil;
    CGFloat height = JLPrefsRowHeight;
    switch (row.kind) {
        case Kind::Heading:
            [self add:JLCreateSectionHeader(label) at:NSMakePoint(JLPrefsLeftMargin, y + kGap)];
            height = 22 + kGap;
            break;
        case Kind::Note:
            if (row.format) {                                      // beside the control before it, up to the margin
                const CGFloat left = NSMaxX(_rows.back().control.frame) + kGap;
                control = JLCreateHelperText(@"");
                control.frame = NSMakeRect(left, y + 3, kWidth - JLPrefsLeftMargin - left, 14);
                [_page addSubview:control];
            } else if (goesOn) {
                [self addLabel:label at:y];
            } else {
                NSTextField *text = [NSTextField wrappingLabelWithString:label];
                text.font = [NSFont systemFontOfSize:10];
                text.textColor = NSColor.tertiaryLabelColor;
                text.selectable = NO;
                const CGFloat width = kWidth - 2 * JLPrefsLeftMargin - JLPrefsIndent;
                text.frame = NSMakeRect(JLPrefsLeftMargin + JLPrefsIndent, y + 2, width, ceil([text.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height));
                [_page addSubview:text];
                height = text.frame.size.height + kGap;
            }
            break;
        case Kind::Toggle:
            control = [NSButton checkboxWithTitle:label target:nil action:nil];
            control.controlSize = NSControlSizeSmall;
            control.font = [NSFont systemFontOfSize:11];
            [self add:control at:NSMakePoint(kControlLeft, y + 2)];
            break;
        case Kind::Choice: {
            [self addLabel:label at:y];
            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(kControlLeft - 3, y - 2, 166, 25)];
            for (const auto &[number, name] : row.choices) {
                [popup addItemWithTitle:jl::ns(name)];
                popup.lastItem.tag = static_cast<NSInteger>(number);
            }
            [_page addSubview:popup];
            control = popup;
            height = 28;
            break;
        }
        default:
            break;
    }
    if (control && row.kind != Kind::Note) {
        if (!row.help.empty()) control.toolTip = jl::ns(row.help);
        control.accessibilityLabel = jl::ns(row.spokenName.empty() ? row.label : row.spokenName);
        control.tag = static_cast<NSInteger>(_rows.size());
        control.target = self;
        control.action = @selector(controlChanged:);
    }
    _rows.push_back({row, control});
    return height;
}

- (void)add:(NSControl *)control at:(NSPoint)at {
    [control sizeToFit];
    [control setFrameOrigin:at];
    [_page addSubview:control];
}

- (void)addLabel:(NSString *)text at:(CGFloat)y {
    [self add:JLCreateLabel(text) at:NSMakePoint(JLPrefsLeftMargin + JLPrefsIndent, y + 3)];
}

#pragma mark - Values

- (void)showValues {
    for (const ShownRow &shown : _rows) {
        if (!shown.control) continue;
        if (shown.row.kind == Kind::Note) {
            shown.control.stringValue = jl::ns(jl::settingText(shown.row, *_settings));
            continue;
        }
        const double value = jl::settingValue(shown.row, *_settings);
        if (shown.row.kind == Kind::Toggle) static_cast<NSButton *>(shown.control).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff;
        else [static_cast<NSPopUpButton *>(shown.control) selectItemWithTag:static_cast<NSInteger>(value)];
        shown.control.enabled = !shown.row.enabled || shown.row.enabled(*_settings);
    }
}

- (void)controlChanged:(NSControl *)sender {
    const SettingRow &row = _rows[static_cast<std::size_t>(sender.tag)].row;
    const double value = row.kind == Kind::Toggle ? static_cast<NSButton *>(sender).state == NSControlStateValueOn
                                                  : static_cast<double>(static_cast<NSPopUpButton *>(sender).selectedTag);
    jl::changeSetting(row, *_settings, value);
    jl::album_art::artSettingsChanged().notify();                  // this page too
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
