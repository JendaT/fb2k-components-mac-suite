//
//  VectorscopePreferences.mm
//  foo_jl_vectorscope_mac
//

#import "VectorscopePreferences.h"
#include "../fb2k_sdk.h"
#include "vectorscope/ScopePage.h"
#include "vectorscope/ScopeSettings.h"
#include "vectorscope/fb2k/ScopeHost.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/ThemeColor.h"
#include "../Integration/ComponentInfo.h"

using namespace jl::vectorscope;
using jl::SettingRow;
using Kind = SettingRow::Kind;

// Uniquely-named flipped view (avoids ObjC runtime clashes across components)
@interface VectorscopeFlippedView : NSView
@end
@implementation VectorscopeFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {

constexpr CGFloat kLabelX = 20, kRowX = 30, kControlX = 150, kValueX = 310;
// A line of colours holds three, each a label and a well.
constexpr CGFloat kColourLabelX[] = { 30, 134, 270 };
constexpr CGFloat kColourWellX[] = { 72, 208, 304 };

struct PageRow {
    SettingRow row;
    NSControl *control;       // nil for a heading or a caption
    NSTextField *value;       // the number beside a slider
};

NSString *string(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()]; }

// How far down the next line starts.
CGFloat advance(const SettingRow& row, const SettingRow *next) {
    CGFloat y = 30;
    switch (row.kind) {
        case Kind::Heading:
        case Kind::Note:   return 22;
        case Kind::Colour: return 32;
        case Kind::Toggle: y = row.id == kKeyGlassBackground ? 30 : 26; break;
        default: break;
    }
    return next && (next->kind == Kind::Heading || next->kind == Kind::Note) ? y + 4 : y;
}

CGFloat popupWidth(const SettingRow& row) {
    if (row.id == kKeyDrawMode) return 130;
    if (row.id == kKeyTraceColorMode || row.id == kKeyCorrelationMode || row.id == kKeyMeterPosition) return 160;
    return 200;
}

} // namespace

@interface VectorscopePreferences () {
    std::vector<PageRow> _rows;   // a control's tag is its index here
}
@end

@implementation VectorscopePreferences

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (NSString *)preferencesTitle { return @"Vectorscope"; }

- (void)loadView {
    VectorscopeFlippedView *view = [[VectorscopeFlippedView alloc] initWithFrame:NSMakeRect(0, 0, 460, 924)];
    self.view = view;
    [NSColor setIgnoresAlpha:NO];
    [NSColorPanel sharedColorPanel].showsAlpha = YES;
    [self buildUI];
    for (PageRow &row : _rows) [self showRow:row];
    [self updateEnabledStates];
}

- (void)buildUI {
    CGFloat y = 20;  // title as far from the top as foobar2000's own pages

    NSTextField *title = JLCreatePreferencesTitle(@"Vectorscope");
    title.frame = NSMakeRect(kLabelX, y, 400, 20);
    [self.view addSubview:title];
    JLAddPreferencesInfoButton(self.view, title, self, @selector(showComponentInfo:));
    y += 30;

    const std::vector<SettingRow> rows = scopePage();
    int column = 0;
    for (size_t i = 0; i < rows.size(); ++i) {
        const SettingRow *next = i + 1 < rows.size() ? &rows[i + 1] : nullptr;
        column = rows[i].sameLine ? column + 1 : 0;
        [self addRow:rows[i] at:y column:column];
        if (!next || !next->sameLine) y += advance(rows[i], next);
    }
}

- (void)addRow:(const SettingRow &)row at:(CGFloat)y column:(int)column {
    NSControl *control = nil;
    NSTextField *value = nil;
    switch (row.kind) {
        case Kind::Heading: {
            NSTextField *header = JLCreateSectionHeader(string(row.label));
            header.frame = NSMakeRect(kLabelX, y, 200, 17);
            [self.view addSubview:header];
            break;
        }
        case Kind::Note:
            [self addLabel:row at:NSMakePoint(kLabelX, y)];
            break;
        case Kind::Toggle:
            control = [self checkbox:string(row.label) at:NSMakePoint(kRowX, y)];
            break;
        case Kind::Choice: {
            [self addLabel:row at:NSMakePoint(kRowX, y + 3)];
            // The last one belongs to the wells: from their left edge to the rows' right edge.
            const NSRect frame = row.id == kKeyColorMode ? NSMakeRect(kColourWellX[0], y, 272, 25)
                                                         : NSMakeRect(kControlX, y, popupWidth(row), 25);
            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:frame];
            for (const auto &[tag, name] : row.choices) {
                [popup addItemWithTitle:string(name)];
                popup.lastItem.tag = (NSInteger)tag;
            }
            control = popup;
            break;
        }
        case Kind::Slider:
            [self addLabel:row at:NSMakePoint(kRowX, y + 3)];
            control = [self sliderAt:NSMakePoint(kControlX, y) min:row.low max:row.high];
            value = [self valueLabelAt:NSMakePoint(kValueX, y + 2)];
            break;
        case Kind::Integer: {
            [self addLabel:row at:NSMakePoint(column ? kControlX + 76 : kRowX, y + 3)];
            NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(column ? kControlX + 104 : kControlX, y, 70, 22)];
            field.formatter = [self intFormatterMin:row.low max:row.high];
            control = field;
            break;
        }
        case Kind::Colour:
            [self addLabel:row at:NSMakePoint(kColourLabelX[column], y + 3)];
            control = [self colorWellAt:NSMakePoint(kColourWellX[column], y)];
            break;
        default:
            break;
    }
    if (control) {
        if (!row.help.empty()) control.toolTip = string(row.help);
        control.tag = (NSInteger)_rows.size();
        control.target = self;
        control.action = @selector(controlChanged:);
        [self.view addSubview:control];
    }
    if (value) [self.view addSubview:value];
    _rows.push_back({ row, control, value });
}

#pragma mark - Control factory helpers

- (void)addLabel:(const SettingRow &)row at:(NSPoint)p {
    NSTextField *l = [[NSTextField alloc] initWithFrame:NSMakeRect(p.x, p.y, 200, 17)];
    l.stringValue = string(row.label); l.editable = NO; l.bordered = NO;
    l.backgroundColor = [NSColor clearColor];
    l.font = [NSFont systemFontOfSize:11];
    [l sizeToFit];
    [self.view addSubview:l];
}

- (NSTextField *)valueLabelAt:(NSPoint)p {
    NSTextField *l = [[NSTextField alloc] initWithFrame:NSMakeRect(p.x, p.y, 60, 17)];
    l.editable = NO; l.bordered = NO;
    l.backgroundColor = [NSColor clearColor];
    l.font = [NSFont systemFontOfSize:11];
    return l;
}

- (NSSlider *)sliderAt:(NSPoint)p min:(double)lo max:(double)hi {
    NSSlider *s = [[NSSlider alloc] initWithFrame:NSMakeRect(p.x, p.y, 150, 22)];
    s.minValue = lo; s.maxValue = hi; s.continuous = YES;
    return s;
}

- (NSButton *)checkbox:(NSString *)title at:(NSPoint)p {
    NSButton *b = [[NSButton alloc] initWithFrame:NSMakeRect(p.x, p.y, 260, 20)];
    b.buttonType = NSButtonTypeSwitch;
    b.title = title;
    return b;
}

- (NSColorWell *)colorWellAt:(NSPoint)p {
    NSColorWell *w = [[NSColorWell alloc] initWithFrame:NSMakeRect(p.x, p.y, 40, 24)];
    if (@available(macOS 13.0, *)) { w.colorWellStyle = NSColorWellStyleMinimal; }
    return w;
}

- (NSNumberFormatter *)intFormatterMin:(double)lo max:(double)hi {
    NSNumberFormatter *f = [[NSNumberFormatter alloc] init];
    f.numberStyle = NSNumberFormatterNoStyle;
    f.minimum = @((int)lo); f.maximum = @((int)hi);
    f.allowsFloats = NO;
    return f;
}

#pragma mark - Values

- (void)showRow:(PageRow &)shown {
    if (!shown.control) return;
    jl::SettingsStore &store = ScopeHost::shared().settings();
    const double value = jl::settingValue(shown.row, store);
    switch (shown.row.kind) {
        case Kind::Toggle: ((NSButton *)shown.control).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff; break;
        case Kind::Choice: [(NSPopUpButton *)shown.control selectItemWithTag:(NSInteger)value]; break;
        // Stored colours are Display P3, matching how the view draws them.
        case Kind::Colour: ((NSColorWell *)shown.control).color = JLColorFromARGB((uint32_t)value); break;
        default:           shown.control.integerValue = (NSInteger)value; break;
    }
    [self showText:shown];
}

- (void)showText:(PageRow &)shown {
    if (shown.value) shown.value.stringValue = string(jl::settingText(shown.row, ScopeHost::shared().settings()));
}

- (double)controlValue:(const PageRow &)row {
    switch (row.row.kind) {
        case Kind::Toggle:  return ((NSButton *)row.control).state == NSControlStateValueOn ? 1 : 0;
        case Kind::Choice:  return (double)((NSPopUpButton *)row.control).selectedTag;
        case Kind::Integer: return row.control.intValue;
        case Kind::Colour:  return JLARGBFromColor(((NSColorWell *)row.control).color);
        default:            return row.control.doubleValue;
    }
}

// Grey out controls that have no effect in the current setup.
- (void)updateEnabledStates {
    jl::SettingsStore &store = ScopeHost::shared().settings();
    for (PageRow &row : _rows)
        if (row.control && row.row.enabled) row.control.enabled = row.row.enabled(store);
}

- (void)controlChanged:(NSControl *)sender {
    PageRow &changed = _rows[(size_t)sender.tag];
    jl::SettingsStore &store = ScopeHost::shared().settings();
    for (PageRow &row : _rows) {
        if (&row != &changed && !storedTogether(row.row, changed.row)) continue;
        const double value = [self controlValue:row];
        // The field's formatter refuses a typed 0, so a 0 here is an empty field.
        if (row.row.kind == Kind::Integer && value == 0) storeEmptied(row.row, store);
        else jl::changeSetting(row.row, store, value);
    }
    [self showText:changed];
    for (PageRow &row : _rows)
        if (showsAgain(row.row, changed.row)) [self showRow:row];
    [self updateEnabledStates];
    ScopeHost::shared().settingsChanged().notify({ (__bridge const void *)self, {} });
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

// --- Preferences page registration ---
namespace {
    class vectorscope_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[VectorscopePreferences alloc] init]);
        }
        const char* get_name() override { return "Vectorscope"; }
        GUID get_guid() override { return kPreferencesGuid; }
        GUID get_parent_guid() override { return preferences_page::guid_display; }
    };
    FB2K_SERVICE_FACTORY(vectorscope_preferences_page);
}
