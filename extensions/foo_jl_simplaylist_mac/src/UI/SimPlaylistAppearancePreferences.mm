//
//  SimPlaylistAppearancePreferences.mm
//  foo_simplaylist_mac
//
//  Appearance preferences page (child of SimPlaylist preferences). Colours work as the Vectorscope's do: one colour per
//  role for light and one for dark appearance, and a Use setting for which pair draws. A role left alone keeps the
//  system colour, so each row has a Reset that goes back to it. Font sizes are in points, Automatic being the size the
//  Display Size and Column Header Size settings give. Every change is stored and posted at once, as the other pages do.
//

#import "SimPlaylistAppearancePreferences.h"
#import "SimPlaylistAppearance.h"
#import "../Core/AppearanceOverrides.h"
#import "../Core/ConfigHelper.h"
#import "../Core/PrefsText.h"
#import "../Core/SimPlaylistNotifications.h"
#import "../Integration/SimPlaylistSettingsLoader.h"
#import "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/ThemeColor.h"
#include "../Integration/ComponentInfo.h"

// Uniquely-named flipped view (avoids ObjC runtime clashes across components)
@interface SimPlaylistAppearanceFlippedView : NSView
@end
@implementation SimPlaylistAppearanceFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {

using simplaylist::ColorRole;
using simplaylist::FontRole;

// Row labels, in ColorRole order.
NSString *const kColorRoleNames[simplaylist::kColorRoleCount] = {
    @"Background", @"Text", @"Dimmed text", @"Selection", @"Selected text",
    @"Playing row", @"Album header text", @"Column header", @"Column header text"};

NSString *const kColorRoleTips[simplaylist::kColorRoleCount] = {
    @"The list's background",
    @"Track text",
    @"Secondary text: text in parentheses, durations, disc headers, artist lines",
    @"The fill of a selected row",
    @"Text on a selected row",
    @"The fill of the playing row; its transparency is the fill's",
    @"The title of an album header, with its duration and badge",
    @"The column header bar's background",
    @"The column header bar's text"};

// In FontRole order.
NSString *const kFontRoleNames[simplaylist::kFontRoleCount] = {
    @"Track text:", @"Album headers:", @"Disc headers:", @"Column headers:", @"Other columns:"};

NSString *const kFontRoleTips[simplaylist::kFontRoleCount] = {
    @"Size of the track's own text: List's Title column (and the Playing column's mark) and the title line in Rows. Rows grow to fit a size larger "
     "than the Display Size's",
    @"Size of an album header's title; its duration and badge follow it. Header rows grow to fit",
    @"Size of a subgroup header row, such as Disc 2. Rows grow to fit",
    @"Size of the column header bar's text. The bar's height is the Column Header Size's",
    @"Size of List's other columns, all but the Title and Playing ones, and of the right side of Rows (the length)"};

// The order the rows are shown in: the track's text and its details together, then the headers.
constexpr FontRole kFontDisplayOrder[simplaylist::kFontRoleCount] = {
    FontRole::TrackText, FontRole::Details, FontRole::AlbumHeader, FontRole::SubgroupHeader, FontRole::ColumnHeader};

}  // namespace

@interface SimPlaylistAppearanceController () {
    NSColorWell *_wells[2][simplaylist::kColorRoleCount];  // [dark][role]
    NSButton *_resetButtons[simplaylist::kColorRoleCount];
    NSPopUpButton *_fontPopups[simplaylist::kFontRoleCount];
    NSPopUpButton *_colorModePopup;
    NSPopUpButton *_accentPopup;
    NSButton *_glassBackgroundCheckbox;
    NSButton *_albumColorsCheckbox;
}
@end

@implementation SimPlaylistAppearanceController

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (NSString *)preferencesTitle { return @"Appearance"; }

- (void)loadView {
    SimPlaylistAppearanceFlippedView *view =
        [[SimPlaylistAppearanceFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 440, 640)];
    self.view = view;
    [NSColor setIgnoresAlpha:NO];
    [NSColorPanel sharedColorPanel].showsAlpha = YES;
    [self buildUI];
    [self loadSettings];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    // Another page or panel may have written these since the page was built.
    [self loadSettings];
}

- (void)buildUI {
    CGFloat y = 20;
    const CGFloat labelX = 20;
    const CGFloat rowX = 30;
    const CGFloat lightX = 190;
    const CGFloat darkX = 240;
    const CGFloat resetX = 300;

    NSTextField *title = JLCreatePreferencesTitle(@"Appearance");
    title.frame = NSMakeRect(labelX, y, 400, 20);
    [self.view addSubview:title];
    JLAddPreferencesInfoButton(self.view, title, self, @selector(showComponentInfo:));
    y += 30;

    // --- Colors ---
    NSTextField *colorsHeader = JLCreateSectionHeader(@"Colors");
    colorsHeader.frame = NSMakeRect(labelX, y, 200, 17);
    [self.view addSubview:colorsHeader];
    y += 22;

    NSTextField *lightTitle = [self label:@"Light" at:NSMakePoint(lightX + 6, y)];
    NSTextField *darkTitle = [self label:@"Dark" at:NSMakePoint(darkX + 8, y)];
    lightTitle.textColor = [NSColor secondaryLabelColor];
    darkTitle.textColor = [NSColor secondaryLabelColor];
    [self.view addSubview:lightTitle];
    [self.view addSubview:darkTitle];
    y += 20;

    for (int role = 0; role < simplaylist::kColorRoleCount; role++) {
        NSTextField *name = [self label:kColorRoleNames[role] at:NSMakePoint(rowX, y + 3)];
        name.toolTip = kColorRoleTips[role];
        [self.view addSubview:name];
        for (int dark = 0; dark < 2; dark++) {
            NSColorWell *well = [self colorWellAt:NSMakePoint(dark ? darkX : lightX, y)];
            well.tag = role * 2 + dark;
            well.toolTip = kColorRoleTips[role];
            _wells[dark][role] = well;
            [self.view addSubview:well];
        }
        NSButton *reset = [NSButton buttonWithTitle:@"Reset" target:self action:@selector(resetRoleClicked:)];
        reset.frame = NSMakeRect(resetX, y, 60, 24);
        reset.controlSize = NSControlSizeSmall;
        reset.font = [NSFont systemFontOfSize:11];
        reset.tag = role;
        reset.toolTip = @"Go back to the system color in light and dark";
        _resetButtons[role] = reset;
        [self.view addSubview:reset];
        y += 30;
    }

    y += 4;
    [self.view addSubview:[self label:@"Use:" at:NSMakePoint(rowX, y + 3)]];
    _colorModePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(lightX, y, 170, 25)];
    // Items in simplaylist::ColorMode order.
    [_colorModePopup addItemWithTitle:@"System"];
    [_colorModePopup addItemWithTitle:@"Light mode"];
    [_colorModePopup addItemWithTitle:@"Dark mode"];
    _colorModePopup.toolTip = @"Light mode or Dark mode keeps the panel in that appearance and draws its colors, "
                               "whatever the system's; System follows foobar2000's light or dark appearance";
    _colorModePopup.target = self;
    _colorModePopup.action = @selector(colorModeChanged:);
    [self.view addSubview:_colorModePopup];
    y += 34;

    // The column header's accent: a tint of the system accent colour over its background
    [self.view addSubview:[self label:@"Header accent:" at:NSMakePoint(rowX, y + 3)]];
    _accentPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(lightX, y, 170, 25)];
    for (const char *item : simplaylist::prefs_text::kAccentItems) {
        [_accentPopup addItemWithTitle:[NSString stringWithUTF8String:item]];
    }
    _accentPopup.toolTip = @"Tinted lays the system accent color over the column header's background";
    _accentPopup.target = self;
    _accentPopup.action = @selector(accentChanged:);
    [self.view addSubview:_accentPopup];
    y += 40;

    // --- Panel ---
    NSTextField *panelHeader = JLCreateSectionHeader(@"Panel");
    panelHeader.frame = NSMakeRect(labelX, y, 200, 17);
    [self.view addSubview:panelHeader];
    y += 24;

    _glassBackgroundCheckbox = [NSButton checkboxWithTitle:[NSString stringWithUTF8String:simplaylist::prefs_text::kGlassBackgroundCheckbox]
                                                    target:self
                                                    action:@selector(glassBackgroundChanged:)];
    _glassBackgroundCheckbox.frame = NSMakeRect(rowX, y, 360, 20);
    [self.view addSubview:_glassBackgroundCheckbox];
    y += 22;
    [self addHint:[NSString stringWithUTF8String:simplaylist::prefs_text::kGlassBackgroundHint] x:rowX + 18 y:&y lines:1];
    y += 8;

    _albumColorsCheckbox = [NSButton checkboxWithTitle:[NSString stringWithUTF8String:simplaylist::prefs_text::kAlbumColorsCheckbox]
                                                target:self
                                                action:@selector(albumColorsChanged:)];
    _albumColorsCheckbox.frame = NSMakeRect(rowX, y, 360, 20);
    [self.view addSubview:_albumColorsCheckbox];
    y += 22;
    [self addHint:[NSString stringWithUTF8String:simplaylist::prefs_text::kAlbumColorsHint] x:rowX + 18 y:&y lines:2];
    y += 14;

    // --- Fonts ---
    NSTextField *fontsHeader = JLCreateSectionHeader(@"Font sizes");
    fontsHeader.frame = NSMakeRect(labelX, y, 200, 17);
    [self.view addSubview:fontsHeader];
    y += 22;

    for (int row = 0; row < simplaylist::kFontRoleCount; row++) {
        const int role = (int)kFontDisplayOrder[row];
        NSTextField *name = [self label:kFontRoleNames[role] at:NSMakePoint(rowX, y + 3)];
        name.toolTip = kFontRoleTips[role];
        [self.view addSubview:name];
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(lightX, y, 110, 25)];
        [popup addItemWithTitle:@"Automatic"];
        const int maxSize = simplaylist::kMaxFontSizeFor((FontRole)role);
        for (int size = simplaylist::kMinFontSize; size <= maxSize; size++) {
            [popup addItemWithTitle:[NSString stringWithFormat:@"%d pt", size]];
        }
        popup.tag = role;
        popup.toolTip = kFontRoleTips[role];
        popup.target = self;
        popup.action = @selector(fontSizeChanged:);
        _fontPopups[role] = popup;
        [self.view addSubview:popup];
        y += 30;
    }

    [self addHint:@"Automatic follows Display Size and Column Header Size. Grid captions keep the Display Size's font."
                x:rowX
                y:&y
            lines:2];
    y += 14;

    NSButton *resetAll = [NSButton buttonWithTitle:@"Reset All" target:self action:@selector(resetAllClicked:)];
    resetAll.frame = NSMakeRect(rowX, y, 90, 28);
    resetAll.toolTip = @"Clear every color and font size above: the panel draws as it did before this page";
    [self.view addSubview:resetAll];
    y += 28 + 20;

    // The page is as tall as what is on it
    NSRect frame = self.view.frame;
    frame.size.height = y;
    self.view.frame = frame;
}

// A wrapping helper line under a control, `lines` tall, advancing *y past it.
- (void)addHint:(NSString *)text x:(CGFloat)x y:(CGFloat *)y lines:(int)lines {
    NSTextField *hint = JLCreateHelperText(text);
    hint.lineBreakMode = NSLineBreakByWordWrapping;
    hint.usesSingleLineMode = NO;
    hint.maximumNumberOfLines = lines;
    const CGFloat width = 440 - x - 10;
    hint.preferredMaxLayoutWidth = width;
    hint.frame = NSMakeRect(x, *y, width, 14.0 * lines);
    [self.view addSubview:hint];
    *y += 14.0 * lines;
}

#pragma mark - Control factory helpers

- (NSTextField *)label:(NSString *)text at:(NSPoint)p {
    NSTextField *l = [[NSTextField alloc] initWithFrame:NSMakeRect(p.x, p.y, 200, 17)];
    l.stringValue = text; l.editable = NO; l.bordered = NO;
    l.backgroundColor = [NSColor clearColor];
    l.font = [NSFont systemFontOfSize:11];
    [l sizeToFit];
    return l;
}

- (NSColorWell *)colorWellAt:(NSPoint)p {
    NSColorWell *w = [[NSColorWell alloc] initWithFrame:NSMakeRect(p.x, p.y, 40, 24)];
    w.target = self;
    w.action = @selector(colorChanged:);
    if (@available(macOS 13.0, *)) { w.colorWellStyle = NSColorWellStyleMinimal; }
    return w;
}

#pragma mark - Load

- (void)loadSettings {
    const simplaylist::AppearanceOverrides stored = simplaylist::loadAppearanceOverrides();
    for (int role = 0; role < simplaylist::kColorRoleCount; role++) {
        [self showRole:role stored:stored];
    }
    for (int role = 0; role < simplaylist::kFontRoleCount; role++) {
        const int size = stored.fontSize[role];
        const NSInteger index = size == simplaylist::kFontSizeAutomatic ? 0 : size - simplaylist::kMinFontSize + 1;
        [_fontPopups[role] selectItemAtIndex:MIN(MAX(index, 0), _fontPopups[role].numberOfItems - 1)];
    }
    [_colorModePopup selectItemAtIndex:stored.colorMode];

    const int64_t accent = simplaylist_config::getConfigInt(simplaylist_config::kHeaderAccentColor,
                                                            simplaylist_config::kDefaultHeaderAccentColor);
    [_accentPopup selectItemAtIndex:MIN(MAX(accent, (int64_t)0), (int64_t)_accentPopup.numberOfItems - 1)];
    _glassBackgroundCheckbox.state = simplaylist_config::getConfigBool(simplaylist_config::kGlassBackground,
                                                                      simplaylist_config::kDefaultGlassBackground)
                                         ? NSControlStateValueOn
                                         : NSControlStateValueOff;
    _albumColorsCheckbox.state = simplaylist_config::getConfigBool(simplaylist_config::kAlbumColors,
                                                                  simplaylist_config::kDefaultAlbumColors)
                                     ? NSControlStateValueOn
                                     : NSControlStateValueOff;
}

// A role's wells show its colour, or the system's where it isn't set, and its Reset is there to use when it is.
- (void)showRole:(int)role stored:(const simplaylist::AppearanceOverrides &)stored {
    BOOL anySet = NO;
    for (int dark = 0; dark < 2; dark++) {
        const uint32_t argb = stored.color((ColorRole)role, dark);
        const BOOL set = simplaylist::colorIsSet(argb);
        anySet = anySet || set;
        _wells[dark][role].color = set ? JLColorFromARGB(argb) : simplaylist_ui::systemColorFor((ColorRole)role, dark);
    }
    _resetButtons[role].enabled = anySet;
}

- (void)notifyChanged {
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}

#pragma mark - Actions

- (void)colorChanged:(NSColorWell *)sender {
    const int role = (int)sender.tag / 2;
    const BOOL dark = (sender.tag % 2) == 1;
    if (role < 0 || role >= simplaylist::kColorRoleCount) return;
    const uint32_t argb = JLARGBFromColor(sender.color);
    // A colour with no alpha can't be seen and 0 means "not set": it goes back to the system's.
    const uint32_t stored = simplaylist::colorIsSet(argb) ? argb : 0;
    simplaylist_config::setConfigInt(
        (dark ? simplaylist_config::kAppearanceColorDark : simplaylist_config::kAppearanceColorLight)[role], stored);
    [self showRole:role stored:simplaylist::loadAppearanceOverrides()];
    [self notifyChanged];
}

- (void)resetRoleClicked:(NSButton *)sender {
    const int role = (int)sender.tag;
    if (role < 0 || role >= simplaylist::kColorRoleCount) return;
    simplaylist_config::setConfigInt(simplaylist_config::kAppearanceColorLight[role], 0);
    simplaylist_config::setConfigInt(simplaylist_config::kAppearanceColorDark[role], 0);
    [self showRole:role stored:simplaylist::loadAppearanceOverrides()];
    [self notifyChanged];
}

- (void)colorModeChanged:(id)sender {
    simplaylist_config::setConfigInt(simplaylist_config::kAppearanceColorMode,
                                     simplaylist::clampedColorMode(_colorModePopup.indexOfSelectedItem));
    [self notifyChanged];
}

- (void)accentChanged:(id)sender {
    simplaylist_config::setConfigInt(simplaylist_config::kHeaderAccentColor, _accentPopup.indexOfSelectedItem);
    [self notifyChanged];
}

// Applied by every panel's -handleSettingsChanged:, which toggles the background subview in place.
- (void)glassBackgroundChanged:(id)sender {
    simplaylist_config::setConfigBool(simplaylist_config::kGlassBackground,
                                      _glassBackgroundCheckbox.state == NSControlStateValueOn);
    [self notifyChanged];
}

// A redraw in every panel; the art cache hears it too and, on the way on, reloads the covers with their washes.
- (void)albumColorsChanged:(id)sender {
    simplaylist_config::setConfigBool(simplaylist_config::kAlbumColors,
                                      _albumColorsCheckbox.state == NSControlStateValueOn);
    [self notifyChanged];
}

- (void)fontSizeChanged:(NSPopUpButton *)sender {
    const int role = (int)sender.tag;
    if (role < 0 || role >= simplaylist::kFontRoleCount) return;
    const NSInteger index = sender.indexOfSelectedItem;
    const int size = index <= 0 ? simplaylist::kFontSizeAutomatic : (int)index - 1 + simplaylist::kMinFontSize;
    simplaylist_config::setConfigInt(simplaylist_config::kAppearanceFontSize[role], size);
    [self notifyChanged];
}

- (void)resetAllClicked:(id)sender {
    for (int role = 0; role < simplaylist::kColorRoleCount; role++) {
        simplaylist_config::setConfigInt(simplaylist_config::kAppearanceColorLight[role], 0);
        simplaylist_config::setConfigInt(simplaylist_config::kAppearanceColorDark[role], 0);
    }
    for (int role = 0; role < simplaylist::kFontRoleCount; role++) {
        simplaylist_config::setConfigInt(simplaylist_config::kAppearanceFontSize[role], simplaylist::kFontSizeAutomatic);
    }
    simplaylist_config::setConfigInt(simplaylist_config::kAppearanceColorMode, simplaylist::kColorModeSystem);
    [self loadSettings];
    [self notifyChanged];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

// ==================== PREFERENCES PAGE REGISTRATION ====================

namespace {

// GUID for SimPlaylist main preferences (parent)
static const GUID guid_simplaylist_preferences =
    { 0x8a9e2c41, 0x3b7d, 0x4f52, { 0x9e, 0x1a, 0x5c, 0x8b, 0x3d, 0x6f, 0x4e, 0x2a } };

// GUID for the appearance preferences (child)
static const GUID guid_simplaylist_appearance =
    { 0x5d2f7a18, 0x9c34, 0x4b61, { 0xa7, 0x0e, 0x31, 0xc8, 0x6b, 0x94, 0xd2, 0x5f } };

class simplaylist_appearance_page : public preferences_page_v2 {
public:
    const char* get_name() override {
        return "Appearance";
    }

    GUID get_guid() override {
        return guid_simplaylist_appearance;
    }

    GUID get_parent_guid() override {
        return guid_simplaylist_preferences;  // Child of SimPlaylist
    }

    double get_sort_priority() override {
        return 1;  // After Custom Columns
    }

    service_ptr instantiate() override {
        SimPlaylistAppearanceController *vc = [[SimPlaylistAppearanceController alloc] init];
        return fb2k::wrapNSObject(vc);
    }
};

FB2K_SERVICE_FACTORY(simplaylist_appearance_page);

} // namespace
