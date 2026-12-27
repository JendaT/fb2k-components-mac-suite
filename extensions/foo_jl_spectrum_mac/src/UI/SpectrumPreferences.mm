//
//  SpectrumPreferences.mm
//  foo_jl_spectrum_mac
//
//  Preferences page laid out like P31 Spectrum's settings page: Display,
//  Analysis, Motion and Appearance sections of rows, where rows that do not
//  apply to the current settings are hidden (and the page closes up) or
//  disabled with a note saying why. Factory presets sit at the top. What the
//  rows are and do is in core/spectrum/SettingsPage; here are their controls.
//

#import "SpectrumPreferences.h"
#include "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/ThemeColor.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/SpectrumServices.h"
#include "Bridge.h"
#include "spectrum/SettingsPage.h"
#include "spectrum/SpectrumSettings.h"
#include "spectrum/fb2k/SpectrumIds.h"
#include <cmath>
#include <map>
#include <string>
#include <vector>

// Uniquely-named flipped view (avoids ObjC runtime clashes across components)
@interface SpectrumFlippedView : NSView
@end
@implementation SpectrumFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {

using jl::SettingRow;
using Kind = jl::SettingRow::Kind;

jl::SettingsStore &store() { return *spectrumServices().settings; }

constexpr CGFloat kPageWidth = 500;   // fits the preferences pane, with room for the longest note
constexpr CGFloat kLabelX = 30;
constexpr CGFloat kControlX = 160;
constexpr CGFloat kTitleY = 20;    // as foobar2000's own pages
constexpr CGFloat kValueX = kControlX + 160;   // slider value / note
constexpr CGFloat kRowHeight = 30;
constexpr CGFloat kCheckboxHeight = 26;

// Pop-ups are as wide as their longest title needs.
CGFloat popupWidth(const SettingRow &row) {
    using namespace jl::spectrum;
    static const std::map<std::string, CGFloat> widths = {
        {kKeyDrawMode, 130}, {kKeyCurveStyle, 170}, {kKeyCurveOctaveFraction, 130}, {kKeyBarCount, 100}, {kKeyBarStyle, 130},
        {kKeyOrientation, 130}, {kKeyRangeDb, 100}, {kKeyLedGlowMs, 100}, {kKeyAnalysis, 130}, {kKeyFilterBankFraction, 120}, {kKeyFftSize, 100},
        {kKeyWindow, 150}, {kKeyStereoMode, 150}, {kKeyFreqScale, 210}, {kKeySmoothingMode, 150}, {kKeyTheme, 160}, {kKeyColorMode, 130},
    };
    const auto it = widths.find(row.id);
    return it == widths.end() ? 150 : it->second;
}

struct JL_HIDDEN Row {
    SettingRow row;
    NSTextField *label = nil;       // section title, or what the control sets
    NSControl *control = nil;       // popup, slider, checkbox, number field or color well
    NSTextField *value = nil;       // slider value, number unit, color caption or note
};

} // namespace

@interface SpectrumPreferences () {
    SpectrumFlippedView *_page;
    NSPopUpButton *_presetPopup;
    SettingRow _presets;
    std::vector<Row> _rows;
}
@end

@implementation SpectrumPreferences

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (NSString *)preferencesTitle { return @"Spectrum Analyzer"; }

- (void)loadView {
    // The rows live in a flipped page inside a scroll view, so a preferences
    // window shorter than the page can scroll.
    _page = [[SpectrumFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 1000)];
    _page.autoresizingMask = 0;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 600)];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.borderType = NSNoBorder;
    scroll.drawsBackground = NO;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.documentView = _page;
    self.view = scroll;

    [NSColor setIgnoresAlpha:NO];
    [NSColorPanel sharedColorPanel].showsAlpha = YES;
    [self buildHeader];
    for (SettingRow &row : jl::spectrum::settingsRows()) [self addRow:std::move(row)];
    [self loadValues];
    [self refresh];
}

#pragma mark - Controls

- (NSTextField *)labelWithText:(NSString *)text {
    NSTextField *l = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 200, 17)];
    l.stringValue = text; l.editable = NO; l.bordered = NO; l.selectable = NO;
    l.backgroundColor = [NSColor clearColor];
    l.font = [NSFont systemFontOfSize:11];
    return l;
}

- (void)buildHeader {
    NSTextField *title = JLCreatePreferencesTitle(@"Spectrum Analyzer");
    title.frame = NSMakeRect(20, kTitleY, 400, 20);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));

    // A pull-down: its first item is its title.
    _presets = jl::spectrum::presetRow();
    NSTextField *label = [self labelWithText:jl::ns(_presets.label + ":")];
    label.frame = NSMakeRect(kLabelX, kTitleY + 33, 120, 17);
    [_page addSubview:label];
    _presetPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(kControlX, kTitleY + 30, 170, 25) pullsDown:YES];
    [_presetPopup addItemWithTitle:jl::ns(_presets.prompt)];
    for (const auto &choice : _presets.choices) [_presetPopup addItemWithTitle:jl::ns(choice.second)];
    _presetPopup.toolTip = jl::ns(_presets.help);
    _presetPopup.target = self; _presetPopup.action = @selector(presetChosen:);
    [_page addSubview:_presetPopup];
}

- (NSControl *)controlForRow:(const SettingRow &)row {
    switch (row.kind) {
        case Kind::Choice: {
            NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, popupWidth(row), 25)];
            for (const auto &choice : row.choices) {   // item tags hold the stored value
                [p addItemWithTitle:jl::ns(choice.second)];
                p.lastItem.tag = (NSInteger)choice.first;
            }
            return p;
        }
        case Kind::Slider: {
            NSSlider *s = [[NSSlider alloc] initWithFrame:NSMakeRect(0, 0, 150, 22)];
            s.minValue = row.low; s.maxValue = row.high; s.continuous = YES;
            return s;
        }
        case Kind::Toggle: {
            NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(0, 0, 260, 20)];
            b.buttonType = NSButtonTypeSwitch;
            b.title = jl::ns(row.label);
            return b;
        }
        case Kind::Integer: {
            NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 70, 22)];
            NSNumberFormatter *nf = [[NSNumberFormatter alloc] init];
            nf.numberStyle = NSNumberFormatterNoStyle;
            nf.minimum = @((int)row.low); nf.maximum = @((int)row.high);
            nf.allowsFloats = NO;
            f.formatter = nf;
            return f;
        }
        case Kind::Colour: {
            NSColorWell *w = [[NSColorWell alloc] initWithFrame:NSMakeRect(0, 0, 40, 24)];
            if (@available(macOS 13.0, *)) { w.colorWellStyle = NSColorWellStyleMinimal; }
            return w;
        }
        default: return nil;
    }
}

- (void)addRow:(SettingRow)row {
    Row r;
    r.control = [self controlForRow:row];
    if (r.control) {
        if (!row.help.empty()) r.control.toolTip = jl::ns(row.help);
        r.control.tag = (NSInteger)_rows.size();
        r.control.target = self;
        r.control.action = @selector(rowChanged:);
        [_page addSubview:r.control];
    }
    switch (row.kind) {
        case Kind::Heading: r.label = JLCreateSectionHeader(jl::ns(row.label)); break;
        case Kind::Note: r.value = [self labelWithText:jl::ns(row.label)]; break;
        case Kind::Toggle: break;   // its title is in the checkbox
        default:
            if (!row.label.empty()) r.label = [self labelWithText:jl::ns(row.label + ":")];
            break;
    }
    if (row.kind == Kind::Slider) r.value = [self labelWithText:@""];
    if (row.kind == Kind::Integer || row.kind == Kind::Colour) r.value = [self labelWithText:jl::ns(row.unit)];
    if (row.kind == Kind::Note || row.kind == Kind::Colour) r.value.textColor = [NSColor secondaryLabelColor];
    if (r.label) [_page addSubview:r.label];
    if (r.value) [_page addSubview:r.value];
    r.row = std::move(row);
    _rows.push_back(std::move(r));
}

#pragma mark - Values and layout

- (void)loadValueOfRow:(const Row &)r {
    const double v = r.control ? jl::storedSetting(r.row, store()) : 0;
    switch (r.row.kind) {
        case Kind::Choice:
            [(NSPopUpButton *)r.control selectItemWithTag:(NSInteger)jl::settingValue(r.row, store())];
            break;
        case Kind::Slider:   // stops at its ends by itself
        case Kind::Integer:
            r.control.integerValue = (NSInteger)v;
            break;
        case Kind::Toggle:
            ((NSButton *)r.control).state = v != 0 ? NSControlStateValueOn : NSControlStateValueOff;
            break;
        case Kind::Colour:   // stored as Display P3, as the view draws it
            ((NSColorWell *)r.control).color = JLColorFromARGB((uint32_t)jl::settingValue(r.row, store()));
            break;
        default: break;
    }
}

- (void)loadValues {
    for (const Row &r : _rows) [self loadValueOfRow:r];
}

// Show, hide, enable and position every row for the current settings; hidden
// rows take no space.
- (void)refresh {
    CGFloat y = kTitleY + 66;
    CGFloat lineY = y, lineX = kControlX;   // of the line above, and where something beside it goes
    for (const Row &r : _rows) {
        const bool shown = !r.row.visible || r.row.visible(store());
        r.label.hidden = r.control.hidden = r.value.hidden = !shown;
        if (!shown) continue;

        const bool enabled = !r.row.enabled || r.row.enabled(store());
        if (!r.row.sameLine) {
            if (r.row.kind == Kind::Heading && &r != &_rows.front()) y += 12;
            lineY = y;
            lineX = kControlX;
        }
        const CGFloat labelWidth = kControlX - kLabelX - 6;
        switch (r.row.kind) {
            case Kind::Heading:
                r.label.frame = NSMakeRect(20, y, 300, 17);
                y += 24;
                break;
            case Kind::Choice: {
                const CGFloat width = popupWidth(r.row);
                r.label.frame = NSMakeRect(kLabelX, y + 4, labelWidth, 17);
                r.control.frame = NSMakeRect(kControlX, y, width, 25);
                lineX = kControlX + width + 8;
                y += kRowHeight;
                break;
            }
            case Kind::Note:
                r.value.frame = NSMakeRect(lineX, lineY + 4, kPageWidth - lineX - 6, 17);
                break;
            case Kind::Slider: {
                r.label.frame = NSMakeRect(kLabelX, y + 3, labelWidth, 17);
                r.control.frame = NSMakeRect(kControlX, y, 150, 22);
                r.value.frame = NSMakeRect(kValueX, y + 3, kPageWidth - kValueX - 6, 17);
                // While disabled the value gives way to a note saying why.
                r.value.stringValue = jl::ns(jl::storedSettingText(r.row, store()));
                r.value.textColor = !enabled && r.row.note ? [NSColor secondaryLabelColor] : [NSColor labelColor];
                y += kRowHeight;
                break;
            }
            case Kind::Toggle:
                r.control.frame = NSMakeRect(kLabelX, y, kPageWidth - kLabelX - 10, 20);
                y += kCheckboxHeight;
                break;
            case Kind::Integer:
                r.label.frame = NSMakeRect(kLabelX, y + 3, labelWidth, 17);
                r.control.frame = NSMakeRect(kControlX, y, 70, 22);
                r.value.frame = NSMakeRect(kControlX + 76, y + 3, 40, 17);
                y += kRowHeight;
                break;
            case Kind::Colour:
                r.label.frame = NSMakeRect(kLabelX, lineY + 4, labelWidth, 17);
                r.control.frame = NSMakeRect(lineX, lineY, 40, 24);
                r.value.frame = NSMakeRect(lineX + 46, lineY + 4, 40, 17);
                lineX += 100;
                if (!r.row.sameLine) y += kRowHeight + 2;
                break;
            default: break;
        }
        r.control.enabled = enabled;
    }
    [_page setFrameSize:NSMakeSize(kPageWidth, y + 20)];
}

- (void)notifyChanged {
    spectrumServices().settingsChanged.notify({(__bridge const void *)self, {}});
}

#pragma mark - Actions

- (double)valueOfControl:(NSControl *)control kind:(Kind)kind {
    switch (kind) {
        case Kind::Choice: return ((NSPopUpButton *)control).selectedItem.tag;
        case Kind::Toggle: return ((NSButton *)control).state == NSControlStateValueOn ? 1 : 0;
        case Kind::Integer: return control.intValue;
        case Kind::Colour: return JLARGBFromColor(((NSColorWell *)control).color);
        default: return control.doubleValue;
    }
}

- (void)rowChanged:(NSControl *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)_rows.size()) return;
    const size_t changed = (size_t)sender.tag;
    const Kind kind = _rows[changed].row.kind;
    jl::changeSetting(_rows[changed].row, store(), [self valueOfControl:sender kind:kind]);
    // A setting can change others (theme colors, frequency limits) and which
    // rows apply, so reload everything except the line being dragged.
    size_t first = changed, last = changed;
    while (_rows[first].row.sameLine) --first;
    while (last + 1 < _rows.size() && _rows[last + 1].row.sameLine) ++last;
    for (size_t i = 0; i < _rows.size(); ++i) {
        if (i < first || i > last || kind == Kind::Integer) [self loadValueOfRow:_rows[i]];
    }
    [self refresh];
    [self notifyChanged];
}

- (void)presetChosen:(id)sender {
    // Item 0 is the title.
    if (!jl::changeSetting(_presets, store(), (double)(_presetPopup.indexOfSelectedItem - 1))) return;
    [self loadValues];
    [self refresh];
    [self notifyChanged];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

// --- Preferences page registration ---
namespace {
    class spectrum_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[SpectrumPreferences alloc] init]);
        }
        const char* get_name() override { return "Spectrum Analyzer"; }
        GUID get_guid() override { return jl::spectrum::guid_preferences_page; }
        GUID get_parent_guid() override { return preferences_page::guid_display; }
    };
    FB2K_SERVICE_FACTORY(spectrum_preferences_page);
}
