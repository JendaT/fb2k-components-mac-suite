//
//  SpectrogramPreferences.mm
//  foo_jl_spectrogram_mac
//
//  Preferences page, laid out in cards like the Waveform Seekbar's.
//

#import "SpectrogramPreferences.h"
#include "../fb2k_sdk.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/ThemeColor.h"
#include "../Integration/ComponentInfo.h"
#include "../Integration/SpectrogramServices.h"
#include "spectrogram/SpectrogramSettingsPage.h"
#include "spectrogram/fb2k/SpectrogramIds.h"
#import "Bridge.h"
#include <algorithm>
#include <span>

// Uniquely-named flipped view (avoids ObjC runtime clashes across components)
@interface SpectrogramFlippedView : NSView
@end
@implementation SpectrogramFlippedView
- (BOOL)isFlipped { return YES; }
@end

using jl::SettingRow;
using Kind = jl::SettingRow::Kind;

namespace {
const CGFloat kPageWidth = 660.0;
const CGFloat kMargin = 20.0;
const CGFloat kColumnGap = 16.0;
const CGFloat kColumnWidth = (kPageWidth - 2 * kMargin - kColumnGap) / 2;
const CGFloat kCardGap = 16.0;
const CGFloat kCardPad = 14.0;
const CGFloat kRowGap = 12.0;
const CGFloat kHintIndent = 20.0;   // under a checkbox's title
}

@interface SpectrogramPreferences () {
    SpectrogramFlippedView *_page;
    std::vector<SettingRow> _rows;                          // a control's tag is its row's index
    NSMutableDictionary<NSString *, NSControl *> *_controls; // by the row's id
    NSMutableDictionary<NSString *, NSTextField *> *_values; // beside a slider's heading
}
@end

@implementation SpectrogramPreferences

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (NSString *)preferencesTitle { return @"Spectrogram"; }

- (void)loadView {
    // The page scrolls when the preferences window is shorter than it
    _page = [[SpectrogramFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 600)];
    _page.autoresizingMask = 0;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 600)];
    scrollView.hasVerticalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = NO;
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.documentView = _page;
    self.view = scrollView;

    [NSColor setIgnoresAlpha:NO];
    _rows = jl::spectrogram::settingsPage();
    _controls = [NSMutableDictionary dictionary];
    _values = [NSMutableDictionary dictionary];
    [self buildUI];
    for (const SettingRow &row : _rows) [self showRow:row];
}

#pragma mark - Layout helpers

// A card's box goes in behind controls already laid out from `top` to `bottom`
- (CGFloat)closeCardAtX:(CGFloat)x top:(CGFloat)top bottom:(CGFloat)bottom width:(CGFloat)width {
    NSBox *box = [[NSBox alloc] initWithFrame:NSMakeRect(x, top, width, bottom + kCardPad - top)];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.cornerRadius = 8.0;
    box.borderWidth = 1.0;
    box.borderColor = [NSColor separatorColor];
    box.fillColor = [[NSColor labelColor] colorWithAlphaComponent:0.035];
    [_page addSubview:box positioned:NSWindowBelow relativeTo:nil];
    return NSMaxY(box.frame);
}

- (CGFloat)addCardTitle:(NSString *)title x:(CGFloat)x y:(CGFloat)y {
    NSTextField *label = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:title.uppercaseString
            attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                          NSKernAttributeName: @0.6 }]];
    [label sizeToFit];
    label.frameOrigin = NSMakePoint(x, y);
    [_page addSubview:label];
    return y + label.frame.size.height + 10;
}

- (CGFloat)addHeading:(NSString *)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    label.frame = NSMakeRect(x, y, width, 17);
    [_page addSubview:label];
    return y + 21;
}

// Heading with its current value at the right, for a slider below it
- (NSTextField *)addHeading:(NSString *)text valueX:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width {
    [self addHeading:text x:x y:*y width:width];
    NSTextField *value = [NSTextField labelWithString:@""];
    value.font = [NSFont systemFontOfSize:13];
    value.textColor = [NSColor secondaryLabelColor];
    value.alignment = NSTextAlignmentRight;
    value.frame = NSMakeRect(x + width - 70, *y, 70, 17);
    [_page addSubview:value];
    *y += 21;
    return value;
}

// A description, wrapped to the width
- (CGFloat)addHint:(const std::string &)text x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    if (text.empty()) return y;
    NSTextField *hint = [NSTextField wrappingLabelWithString:jl::ns(text)];
    hint.font = [NSFont systemFontOfSize:11];
    hint.textColor = [NSColor secondaryLabelColor];
    hint.preferredMaxLayoutWidth = width;
    const CGFloat height = [hint.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)].height;
    hint.frame = NSMakeRect(x, y, width, height);
    [_page addSubview:hint];
    return y + height;
}

- (NSTextField *)addSmallLabel:(const std::string &)text frame:(NSRect)frame {
    NSTextField *label = [NSTextField labelWithString:jl::ns(text)];
    label.font = [NSFont systemFontOfSize:11];
    label.frame = frame;
    [_page addSubview:label];
    return label;
}

- (void)addControl:(NSControl *)control forRow:(const SettingRow &)row action:(SEL)action {
    control.target = self;
    control.action = action;
    control.tag = &row - _rows.data();
    _controls[jl::ns(row.id)] = control;
    [_page addSubview:control];
}

// The items' tags hold the stored values.
- (void)addPopup:(const SettingRow &)row x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(x - 2, y, width + 4, 26) pullsDown:NO];
    for (const auto &[number, name] : row.choices) {
        if (jl::spectrogram::startsGroup(row, number)) {
            // A tag that no choice has: the default 0 is one's, and
            // selectItemWithTag: would pick the separator.
            NSMenuItem *separator = [NSMenuItem separatorItem];
            separator.tag = NSIntegerMin;
            [popup.menu addItem:separator];
        }
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:jl::ns(name) action:nil keyEquivalent:@""];
        item.tag = (NSInteger)number;
        [popup.menu addItem:item];
    }
    [self addControl:popup forRow:row action:@selector(controlChanged:)];
}

- (void)addColorWell:(const SettingRow &)row x:(CGFloat)x y:(CGFloat)y {
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(x, y, 36, 22)];
    if (!row.help.empty()) well.toolTip = jl::ns(row.help);
    if (@available(macOS 13.0, *)) { well.colorWellStyle = NSColorWellStyleMinimal; }
    [self addControl:well forRow:row action:@selector(controlChanged:)];
}

- (void)addNumberField:(const SettingRow &)row x:(CGFloat)x y:(CGFloat)y {
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(x, y, 70, 22)];
    NSNumberFormatter *f = [[NSNumberFormatter alloc] init];
    f.numberStyle = NSNumberFormatterNoStyle;
    f.minimum = @((int)row.low);
    f.maximum = @((int)row.high);
    f.allowsFloats = NO;
    field.formatter = f;
    [self addControl:field forRow:row action:@selector(rangeChanged:)];
}

#pragma mark - Cards

- (void)buildUI {
    CGFloat y = 20;  // title as far from the top as foobar2000's own pages
    NSTextField *title = JLCreatePreferencesTitle(@"Spectrogram");
    title.frame = NSMakeRect(kMargin, y, 400, 20);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));
    y += 32;

    CGFloat bottom[2] = {y, y};
    for (size_t i = 0; i < _rows.size();) {
        size_t end = i + 1;
        while (end < _rows.size() && _rows[end].kind != Kind::Heading) ++end;
        const int column = _rows[i].column;
        bottom[column] = kCardGap + [self buildCard:std::span(_rows).subspan(i, end - i)
                                                atX:kMargin + column * (kColumnWidth + kColumnGap) y:bottom[column]];
        i = end;
    }
    _page.frame = NSMakeRect(0, 0, kPageWidth, std::max(bottom[0], bottom[1]) - kCardGap + kMargin);
}

- (CGFloat)buildCard:(std::span<const SettingRow>)rows atX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kColumnWidth - 2 * kCardPad;
    CGFloat y = [self addCardTitle:jl::ns(rows[0].label) x:x y:top + kCardPad];
    for (size_t i = 1; i < rows.size();) {
        size_t end = i + 1;
        while (end < rows.size() && rows[end].sameLine) ++end;
        y = [self buildLine:rows.subspan(i, end - i) x:x y:y width:w];
        // The wells of the custom ramp stand close to their colormap's popup.
        if (end < rows.size() && rows[end].kind == Kind::Colour) y -= kRowGap;
        i = end;
    }
    return [self closeCardAtX:cardX top:top bottom:y - kRowGap width:kColumnWidth];
}

// Rows on one line, and the hint below it
- (CGFloat)buildLine:(std::span<const SettingRow>)line x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    const SettingRow &row = line.front();
    const std::string &help = line.back().help;
    switch (row.kind) {
        case Kind::Note:
            if (line.size() > 1) return [self buildCaptioned:line x:x y:y width:w];
            if (!row.label.empty()) return [self addHeading:jl::ns(row.label) x:x y:y width:w];
            break;
        case Kind::Colour:   // wells with their names below
            for (const SettingRow &well : line) {
                [self addColorWell:well x:x y:y];
                [self addSmallLabel:well.label frame:NSMakeRect(x, y + 24, 50, 14)].textColor = [NSColor secondaryLabelColor];
                x += 56;
            }
            return y + 46;
        case Kind::Toggle: {
            NSButton *box = [NSButton checkboxWithTitle:jl::ns(row.label) target:nil action:nil];
            box.font = [NSFont systemFontOfSize:13];
            box.frame = NSMakeRect(x, y, w, 18);
            [self addControl:box forRow:row action:@selector(controlChanged:)];
            return [self addHint:help x:x + kHintIndent y:y + 21 width:w - kHintIndent] + kRowGap;
        }
        case Kind::Slider: {
            _values[jl::ns(row.id)] = [self addHeading:jl::ns(row.label) valueX:x y:&y width:w];
            NSSlider *slider = [NSSlider sliderWithValue:row.low minValue:row.low maxValue:row.high target:nil action:nil];
            slider.continuous = YES;
            slider.frame = NSMakeRect(x, y, w, 22);
            [self addControl:slider forRow:row action:@selector(controlChanged:)];
            y += 26;
            break;
        }
        case Kind::Integer:  // from, to and the unit
            y = [self addHeading:jl::ns(row.label) x:x y:y width:w];
            [self addNumberField:row x:x y:y];
            [self addSmallLabel:line.back().label frame:NSMakeRect(x + 78, y + 4, 18, 15)];
            [self addNumberField:line.back() x:x + 98 y:y];
            [self addSmallLabel:line.back().unit frame:NSMakeRect(x + 174, y + 4, 24, 15)];
            y += 28;
            break;
        case Kind::Choice: { // popups side by side
            const CGFloat width = (w - 12 * (line.size() - 1)) / line.size();
            for (size_t i = 0; i < line.size(); ++i) [self addHeading:jl::ns(line[i].label) x:x + i * (width + 12) y:y width:width];
            y += 21;
            for (size_t i = 0; i < line.size(); ++i) [self addPopup:line[i] x:x + i * (width + 12) y:y width:width];
            y += 30;
            break;
        }
        default:
            break;
    }
    return [self addHint:help x:x y:y width:w] + kRowGap;
}

// A name at the left, and a popup or color wells with their names beside it
- (CGFloat)buildCaptioned:(std::span<const SettingRow>)line x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    const bool popup = line[1].kind == Kind::Choice;
    [self addSmallLabel:line[0].label frame:NSMakeRect(x, y + (popup ? 5 : 4), 70, 15)];
    if (popup) {
        [self addPopup:line[1] x:x + 72 y:y width:w - 72];
        return [self addHint:line[1].help x:x y:y + 30 width:w] + kRowGap;
    }
    CGFloat wx = x + 72;
    for (const SettingRow &well : line.subspan(1)) {
        [self addColorWell:well x:wx y:y];
        [self addSmallLabel:well.label frame:NSMakeRect(wx + 40, y + 4, 70, 15)];
        wx += 112;
    }
    return y + 28;
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

#pragma mark - Values

- (void)showRow:(const SettingRow &)row {
    NSControl *control = _controls[jl::ns(row.id)];
    if (!control) return;
    jl::SettingsStore &store = spectrogramSettings();
    const double value = jl::spectrogram::shownNumber(row, store);
    switch (row.kind) {
        case Kind::Choice: [(NSPopUpButton *)control selectItemWithTag:(NSInteger)value]; break;
        case Kind::Toggle: ((NSButton *)control).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff; break;
        // Stored colours are Display P3, matching how the view draws them.
        case Kind::Colour: ((NSColorWell *)control).color = JLColorFromARGB((uint32_t)value); break;
        case Kind::Slider:
            control.integerValue = (NSInteger)value;
            _values[jl::ns(row.id)].stringValue = jl::ns(jl::spectrogram::shownText(row, store));
            break;
        default: control.integerValue = (NSInteger)value; break;
    }
}

- (void)notifyChanged {
    spectrogramSettingsChanged().notify({.sender = (__bridge const void *)self});
}

- (void)controlChanged:(NSControl *)sender {
    const SettingRow &row = _rows[(size_t)sender.tag];
    double value = 0;
    switch (row.kind) {
        case Kind::Choice: value = (double)((NSPopUpButton *)sender).selectedItem.tag; break;
        case Kind::Toggle: value = ((NSButton *)sender).state == NSControlStateValueOn; break;
        case Kind::Colour: value = JLARGBFromColor(((NSColorWell *)sender).color); break;
        default: value = sender.doubleValue; break;
    }
    jl::SettingsStore &store = spectrogramSettings();
    jl::changeSetting(row, store, value);
    // A slider being dragged stays where the mouse holds it.
    if (row.kind == Kind::Slider) _values[jl::ns(row.id)].stringValue = jl::ns(jl::spectrogram::shownText(row, store));
    const std::vector<std::string> also = jl::spectrogram::alsoChanged(row);
    for (const SettingRow &other : _rows)
        if (std::find(also.begin(), also.end(), other.id) != also.end()) [self showRow:other];
    [self notifyChanged];
}

// Both fields count, whichever sent it: the other may hold a new number too.
- (void)rangeChanged:(id)sender {
    NSControl *low = _controls[@"min_hz"], *high = _controls[@"max_hz"];
    const int stored = jl::spectrogram::setFrequencyRange(spectrogramSettings(), low.intValue, high.intValue);
    if (stored != high.intValue) high.integerValue = stored;
    [self notifyChanged];
}

@end

// --- Preferences page registration ---
namespace {
    class spectrogram_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[SpectrogramPreferences alloc] init]);
        }
        const char* get_name() override { return "Spectrogram"; }
        GUID get_guid() override { return jl::spectrogram::kPreferencesPageGuid; }
        GUID get_parent_guid() override { return preferences_page::guid_display; }
    };
    FB2K_SERVICE_FACTORY(spectrogram_preferences_page);
}
