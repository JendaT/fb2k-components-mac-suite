//
//  JLShellPreferences.mm
//  foo_jl_shell
//

#import "JLShellPreferences.h"
#import "Bridge.h"
#import "JLShellHost.h"
#import "JLShellTheme.h"

#include "shell/ShellPrefs.h"
#include "../Integration/ComponentInfo.h"
#include "shell/fb2k/ShellContext.h"
#include "shell/fb2k/ShellGuids.h"
#import "../../../../shared/PreferencesCommon.h"

#include <algorithm>
#include <memory>
#include <vector>

// Uniquely named flipped view (avoids ObjC runtime clashes across components).
@interface JLShellPrefsFlippedView : NSView
@end
@implementation JLShellPrefsFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {

using jl::SettingRow;
using jl::shell::PrefsRow;

constexpr CGFloat kPageWidth = 500;
constexpr CGFloat kTitleY = 20;       // as foobar2000's own pages (D340)
constexpr CGFloat kControlX = 144;    // left margin + label width + 4
constexpr CGFloat kHeaderToRow = 24;
constexpr CGFloat kHelperGap = 4;     // control bottom to its helper
constexpr CGFloat kHelperLine = 13;
constexpr CGFloat kBottomMargin = 20;
constexpr CGFloat kPopupWidth = 260;
// The second radio of the Style, Glass and Corners rows (Glass, Clear, Large):
// "Standard" needs all of its 78 pt, so this leaves it a 14 pt gap.
constexpr CGFloat kSecondRadioX = 236;
constexpr CGFloat kRadioWidth = 80;
constexpr CGFloat kVariantRadioWidth = 78;  // Frosted, Clear, Standard, Large
constexpr CGFloat kSliderWidth = 200;
constexpr CGFloat kTabPopupWidth = 106;
constexpr CGFloat kTabPopupGap = 9;   // three pop-ups end at the page's right margin (480)
constexpr CGFloat kPopupRowGap = 4;   // between stacked pop-up rows
const CGFloat kWideHelperWidth = kPageWidth - 2 * JLPrefsLeftMargin;              // 460
const CGFloat kControlHelperWidth = kPageWidth - kControlX - JLPrefsLeftMargin;   // under a control

class PrefsPlatform final : public jl::shell::ShellPrefs::Platform {
public:
    jl::shell::ShellPrefs::SystemFacts facts() override {
        return {
            .reduceTransparency = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceTransparency == YES,
            .increaseContrast = JLShellIncreaseContrast() == YES,
            .liquidGlass = JLShellHasLiquidGlass() == YES,
        };
    }
    bool installed(const std::string& element) override { return JLShellElementResolves(jl::ns(element)); }
    std::string displayName(const std::string& element) override { return jl::str(JLShellElementDisplayName(jl::ns(element))); }
};

/// A row's controls: one, or a button per choice for radios. An item's or
/// radio's tag is its choice's number. A slider has its value beside it.
struct RowControls {
    std::vector<NSButton*> buttons;
    NSSlider* slider = nil;
    NSTextField* value = nil;
    NSTextField* helper = nil;
};

bool isPopup(const PrefsRow& row) { return row.setting.kind == SettingRow::Kind::Choice && !row.radios; }

}  // namespace

@implementation JLShellPreferences {
    JLShellPrefsFlippedView* _page;  // the rows, in a scroll view (self.view)
    PrefsPlatform _platform;
    std::unique_ptr<jl::shell::ShellPrefs> _model;
    std::vector<PrefsRow> _rows;
    std::vector<RowControls> _controls;  // one per row
    CGFloat _y;  // layout cursor: the bottom of what is placed so far
}

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (void)loadView {
    // The rows live in a flipped page inside a scroll view, so a Preferences
    // window shorter than the page can scroll (as SimPlaylist's, Spectrum's
    // and Waveform's pages do).
    _page = [[JLShellPrefsFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 400)];
    _page.autoresizingMask = 0;
    NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 600)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.documentView = _page;
    self.view = scroll;
    _model = std::make_unique<jl::shell::ShellPrefs>(jl::shell::config(), _platform);
    _rows = _model->rows();
    [self buildUI];
    [_page setFrameSize:NSMakeSize(kPageWidth, _y + kBottomMargin)];
    [self showRows];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    _model->load();
    [self showRows];
}

#pragma mark - Building

- (void)buildUI {
    NSTextField* title = JLCreatePreferencesTitle(jl::ns(jl::shell::ShellPrefs::kTitle));
    title.frame = NSMakeRect(JLPrefsLeftMargin, kTitleY, 400, 20);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));
    _y = NSMaxY(title.frame);

    _controls.resize(_rows.size());
    for (size_t i = 0; i < _rows.size();) {
        size_t end = i + 1;  // of the rows on this line
        while (end < _rows.size() && _rows[end].setting.sameLine) ++end;
        if (_rows[i].setting.kind == SettingRow::Kind::Heading) [self addSectionHeader:jl::ns(_rows[i].setting.label)];
        else [self addLineFrom:i to:end];
        i = end;
    }
}

- (void)addSectionHeader:(NSString*)text {
    _y += JLPrefsSectionGap;
    NSTextField* header = JLCreateSectionHeader(text);
    header.frame = NSMakeRect(JLPrefsLeftMargin, _y, 300, 17);
    [_page addSubview:header];
    _y += kHeaderToRow;
}

/// The controls of the rows on one line, their label and the last one's helper.
- (void)addLineFrom:(size_t)first to:(size_t)end {
    const PrefsRow& row = _rows[first];
    // Pop-ups are taller than the row: a gap below each, and above one that
    // follows a helper or radios. Above a slider too.
    const PrefsRow& before = _rows[first - 1];  // a heading comes first
    if ((isPopup(row) || row.setting.kind == SettingRow::Kind::Slider) && before.setting.kind != SettingRow::Kind::Heading && (!isPopup(before) || !before.helps.empty())) _y += kPopupRowGap;
    const CGFloat top = _y;
    _y += JLPrefsRowHeight;

    for (size_t i = first; i < end; ++i) [self addControlsOfRow:i place:i - first of:end - first top:top];
    const RowControls& controls = _controls[first];
    NSView* control = controls.slider ? (NSView*)controls.value : controls.buttons.front();
    if (row.setting.kind != SettingRow::Kind::Toggle) [self addLabel:jl::ns(row.setting.label + ":") beside:control];
    if (isPopup(row)) _y += kPopupRowGap;

    const PrefsRow& last = _rows[end - 1];
    if (last.helps.empty()) return;
    const BOOL wide = isPopup(last);
    _controls[end - 1].helper = [self addHelperBelow:control
                                                   x:wide ? JLPrefsLeftMargin : kControlX
                                               width:wide ? kWideHelperWidth : kControlHelperWidth
                                               texts:jl::ns(last.helps)
                                            maxLines:last.helpLines];
}

- (void)addControlsOfRow:(size_t)index place:(size_t)place of:(size_t)count top:(CGFloat)top {
    const PrefsRow& row = _rows[index];
    std::vector<NSButton*>& buttons = _controls[index].buttons;
    if (row.setting.kind == SettingRow::Kind::Slider) {
        NSSlider* slider = [NSSlider sliderWithValue:row.setting.low minValue:row.setting.low maxValue:row.setting.high
                                              target:self action:@selector(sliderChanged:)];
        slider.frame = NSMakeRect(kControlX, top + 1, kSliderWidth, 20);
        slider.accessibilityLabel = jl::ns(row.spokenName);
        NSTextField* value = [NSTextField labelWithString:@""];
        value.font = [NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightRegular];
        value.frame = NSMakeRect(NSMaxX(slider.frame) + 8, top + 3, 80, 17);
        [_page addSubview:slider];
        [_page addSubview:value];
        _controls[index].slider = slider;
        _controls[index].value = value;
    } else if (isPopup(row)) {
        const NSRect frame = count == 1 ? NSMakeRect(kControlX, top, kPopupWidth, 25)
                                        : NSMakeRect(kControlX + place * (kTabPopupWidth + kTabPopupGap), top, kTabPopupWidth, 25);
        NSPopUpButton* popup = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
        popup.autoenablesItems = NO;
        for (const auto& [number, title] : row.setting.choices) {
            [popup addItemWithTitle:jl::ns(title)];
            popup.lastItem.tag = (NSInteger)number;
        }
        popup.target = self;
        popup.action = @selector(popupChanged:);
        if (!row.spokenName.empty()) popup.accessibilityLabel = jl::ns(row.spokenName);
        buttons.push_back(popup);
    } else if (row.radios) {
        // AppKit groups the radios of a view by their action.
        const BOOL style = row.setting.id == jl::shell::keys::kAppearance;
        const SEL action = style                                       ? @selector(styleChanged:)
                           : row.setting.id == jl::shell::keys::kGlass ? @selector(glassChanged:)
                                                                       : @selector(cornersChanged:);
        const CGFloat width = style ? kRadioWidth : kVariantRadioWidth;
        for (size_t i = 0; i < row.setting.choices.size(); ++i) {
            NSButton* radio = [NSButton radioButtonWithTitle:jl::ns(row.setting.choices[i].second) target:self action:action];
            radio.frame = NSMakeRect(i ? kSecondRadioX : kControlX, top + 2, width, 18);
            radio.tag = (NSInteger)row.setting.choices[i].first;
            buttons.push_back(radio);
        }
    } else {
        NSButton* checkbox = [NSButton checkboxWithTitle:jl::ns(row.setting.label) target:self action:@selector(checkboxChanged:)];
        checkbox.frame = NSMakeRect(kControlX, top + 2, kControlHelperWidth, 18);
        buttons.push_back(checkbox);
    }
    for (NSButton* button : buttons) [_page addSubview:button];
}

/// A label in the label column, on `control`'s text baseline.
- (void)addLabel:(NSString*)text beside:(NSView*)control {
    NSTextField* label = JLCreateLabel(text);
    label.frame = NSMakeRect(JLPrefsLeftMargin, 0, JLPrefsLabelWidth, 17);
    const CGFloat baseline = NSMinY(control.frame) + control.firstBaselineOffsetFromTop;
    [label setFrameOrigin:NSMakePoint(JLPrefsLeftMargin, round(baseline - label.firstBaselineOffsetFromTop))];
    [_page addSubview:label];
}

/// A wrapping helper 4 pt below `control`, showing texts[0]. It reserves
/// the lines the longest of `texts` needs at this width (at most
/// `maxLines`), so switching between them never moves the rows below.
/// The cursor moves past it.
- (NSTextField*)addHelperBelow:(NSView*)control
                             x:(CGFloat)x
                         width:(CGFloat)width
                         texts:(NSArray<NSString*>*)texts
                      maxLines:(NSInteger)maxLines {
    NSTextField* helper = JLCreateHelperText(texts.firstObject ?: @"");
    helper.usesSingleLineMode = NO;
    helper.cell.wraps = YES;
    helper.cell.truncatesLastVisibleLine = YES;
    helper.lineBreakMode = NSLineBreakByWordWrapping;
    helper.maximumNumberOfLines = maxLines;
    helper.preferredMaxLayoutWidth = width;

    NSInteger lines = 1;
    for (NSString* text in texts) {
        helper.stringValue = text;
        const CGFloat height = [helper.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height;
        const CGFloat lineHeight = ceil(helper.font.ascender - helper.font.descender + helper.font.leading);
        lines = MAX(lines, (NSInteger)ceil(height / lineHeight - 0.25));
    }
    lines = MIN(lines, maxLines);
    helper.stringValue = texts.firstObject ?: @"";

    const CGFloat y = NSMaxY(control.frame) + kHelperGap;
    helper.frame = NSMakeRect(x, y, width, lines * kHelperLine);
    [_page addSubview:helper];
    _y = MAX(_y, NSMaxY(helper.frame));
    return helper;
}

#pragma mark - Values

/// Brings every control in line with its row.
- (void)showRows {
    _rows = _model->rows();
    for (size_t i = 0; i < _rows.size(); ++i) {
        const PrefsRow& row = _rows[i];
        const RowControls& controls = _controls[i];
        const auto& choices = row.setting.choices;
        const double shown = row.setting.kind == SettingRow::Kind::Heading ? 0 : _model->shown(row);
        for (NSButton* button : controls.buttons) {
            button.enabled = _model->enabled(row);
            if (isPopup(row)) {
                NSPopUpButton* popup = (NSPopUpButton*)button;
                for (size_t c = 0; c < choices.size(); ++c) {
                    NSMenuItem* item = [popup itemAtIndex:(NSInteger)c];
                    item.title = jl::ns(choices[c].second);
                    item.enabled = row.offered[c];
                }
                [popup selectItemWithTag:(NSInteger)shown];
                // 106 pt cuts titles like "Last.fm (not installed)".
                if (NSWidth(popup.frame) == kTabPopupWidth) popup.toolTip = popup.selectedItem.title;
            } else {
                const bool on = row.radios ? (double)button.tag == shown : shown != 0;
                button.state = on ? NSControlStateValueOn : NSControlStateValueOff;
                if (!row.radios) button.title = jl::ns(row.setting.label);
            }
        }
        if (controls.slider) {
            controls.slider.doubleValue = shown;
            controls.slider.enabled = _model->enabled(row);
            controls.slider.accessibilityValueDescription = jl::ns(jl::settingText(row.setting, jl::shell::config().store()));
            controls.value.stringValue = controls.slider.accessibilityValueDescription;
            controls.value.textColor = controls.slider.enabled ? NSColor.labelColor : NSColor.disabledControlTextColor;
        }
        controls.helper.hidden = row.help.empty();
        if (!row.help.empty()) controls.helper.stringValue = jl::ns(row.help);
    }
}

- (void)change:(NSControl*)sender to:(double)value {
    for (size_t i = 0; i < _controls.size(); ++i) {
        const auto& buttons = _controls[i].buttons;
        if (sender != _controls[i].slider && std::find(buttons.begin(), buttons.end(), sender) == buttons.end()) continue;
        const PrefsRow row = _rows[i];
        _model->change(row, value);
        [self showRows];
        return;
    }
}

- (void)popupChanged:(NSPopUpButton*)sender {
    [self change:sender to:sender.selectedTag];
}

- (void)sliderChanged:(NSSlider*)sender {
    [self change:sender to:sender.doubleValue];
}

- (void)checkboxChanged:(NSButton*)sender {
    [self change:sender to:sender.state == NSControlStateValueOn];
}

- (void)styleChanged:(NSButton*)sender {
    [self change:sender to:sender.tag];
}

- (void)glassChanged:(NSButton*)sender {
    [self change:sender to:sender.tag];
}

- (void)cornersChanged:(NSButton*)sender {
    [self change:sender to:sender.tag];
}

- (void)showComponentInfo:(NSButton*)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

#pragma mark - Registration

namespace {

class jl_shell_preferences_page : public preferences_page {
public:
    service_ptr instantiate() override {
        @autoreleasepool {
            return fb2k::wrapNSObject([[JLShellPreferences alloc] init]);
        }
    }
    const char* get_name() override { return "JL Shell"; }
    GUID get_guid() override { return jl::shell::kShellPrefsPageGuid; }
    GUID get_parent_guid() override { return preferences_page::guid_display; }
};

FB2K_SERVICE_FACTORY(jl_shell_preferences_page);

}  // namespace
