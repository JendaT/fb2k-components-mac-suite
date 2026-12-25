//
//  LevelMeterPreferences.mm
//  foo_jl_levelmeter_mac
//
//  Preferences page in the Waveform Seekbar's style: two columns of cards,
//  each setting a heading, its control at full card width and a short hint.
//  The rows, their texts and rules come from core/levelmeter: those that do
//  not apply to the chosen style are hidden (cards with nothing left
//  disappear and the column closes up) or disabled with a note saying why.
//

#import "LevelMeterPreferences.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/ThemeColor.h"
#include "../Integration/ComponentInfo.h"
#include "Bridge.h"
#include "levelmeter/MeterPreferences.h"
#include "levelmeter/fb2k/MeterHost.h"
#include "levelmeter/fb2k/MeterIds.h"
#include <algorithm>
#include <vector>

// Uniquely-named flipped view (avoids ObjC runtime clashes across components)
@interface LevelMeterFlippedView : NSView
@end
@implementation LevelMeterFlippedView
- (BOOL)isFlipped { return YES; }
@end

using namespace jl::levelmeter;
namespace {

// Same geometry as the Waveform Seekbar's page
constexpr CGFloat kPageWidth = 660.0;
constexpr CGFloat kMargin = 20.0;
constexpr CGFloat kColumnGap = 16.0;
constexpr CGFloat kColumnWidth = (kPageWidth - 2 * kMargin - kColumnGap) / 2;
constexpr CGFloat kCardGap = 16.0;
constexpr CGFloat kCardPad = 14.0;
constexpr CGFloat kRowGap = 12.0;
constexpr CGFloat kHintIndent = 20.0;   // under a checkbox's title
constexpr CGFloat kTitleY = 20.0;       // as foobar2000's own pages
constexpr CGFloat kTop = kTitleY + 32;  // below the page title

enum class RowKind { Popup, SmallPopup, Slider, Checkbox, ColorPair };

// The views of one setting, or of the light and the dark colour of a pair.
struct Row {
    RowKind kind = RowKind::Popup;
    int card = 0;
    size_t setting = 0;             // index in _settings; the dark colour is the next
    NSTextField *heading = nil;     // popup / slider title, colour name, small popup label
    NSControl *control = nil;       // popup, slider, checkbox, or light colour well
    NSColorWell *darkWell = nil;    // colour pair
    NSTextField *value = nil;       // slider value or note
    NSTextField *hint = nil;
    NSTextField *lightCaption = nil, *darkCaption = nil;
};

struct Card {
    NSTextField *title = nil;
    NSBox *box = nil;
    int column = 0;
};

void hideViews(std::initializer_list<NSView *> views, bool hidden) {
    for (NSView *v : views) if (v) v.hidden = hidden;
}

} // namespace

@interface LevelMeterPreferences () {
    LevelMeterFlippedView *_page;
    std::vector<jl::SettingRow> _settings;
    std::vector<Row> _rows;
    std::vector<Card> _cards;
    jl::SettingsChanged::Token _settingsToken;
}
@end

@implementation LevelMeterPreferences

- (instancetype)init {
    return [super initWithNibName:nil bundle:nil];
}

- (NSString *)preferencesTitle { return @JL_LEVELMETER_NAME; }

- (void)loadView {
    // The cards live in a flipped page inside a scroll view, so a
    // preferences window shorter than the page can scroll.
    _page = [[LevelMeterFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, 600)];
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
    [self buildRows];
    [self loadValues];
    [self refresh];

    // Settings can change from outside this page too (the meter's context
    // menu switches the style), and foobar2000 keeps the page around.
    __weak typeof(self) weakSelf = self;
    _settingsToken = jl::levelmeter::settingsChanged().add([weakSelf](const jl::SettingsChange &change) {
        [weakSelf settingsChangedBy:change.sender];
    });
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self loadValues];
    [self refresh];
}

- (void)settingsChangedBy:(const void *)sender {
    if (sender == (__bridge const void *)self) return;   // our own change: controls are already current
    [self loadValues];
    [self refresh];
}

#pragma mark - Building blocks

- (NSTextField *)headingWithText:(const std::string &)text {
    NSTextField *l = [NSTextField labelWithString:jl::ns(text)];
    l.font = [NSFont systemFontOfSize:13];
    [_page addSubview:l];
    return l;
}

- (NSTextField *)smallLabel:(const std::string &)text {
    NSTextField *l = [NSTextField labelWithString:jl::ns(text)];
    l.font = [NSFont systemFontOfSize:11];
    [_page addSubview:l];
    return l;
}

- (NSTextField *)hintWithText:(const std::string &)text {
    if (text.empty()) return nil;
    NSTextField *h = [NSTextField wrappingLabelWithString:jl::ns(text)];
    h.font = [NSFont systemFontOfSize:11];
    h.textColor = [NSColor secondaryLabelColor];
    [_page addSubview:h];
    return h;
}

// Starts a card; the rows added after it belong to it.
- (void)addCard:(const jl::SettingRow &)heading {
    Card c;
    c.column = heading.column;
    c.title = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:jl::ns(heading.label).uppercaseString
            attributes:@{ NSFontAttributeName: [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                          NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
                          NSKernAttributeName: @0.6 }]];
    [c.title sizeToFit];
    [_page addSubview:c.title];
    c.box = [[NSBox alloc] initWithFrame:NSZeroRect];
    c.box.boxType = NSBoxCustom;
    c.box.titlePosition = NSNoTitle;
    c.box.cornerRadius = 8.0;
    c.box.borderWidth = 1.0;
    c.box.borderColor = [NSColor separatorColor];
    c.box.fillColor = [[NSColor labelColor] colorWithAlphaComponent:0.035];
    [_page addSubview:c.box positioned:NSWindowBelow relativeTo:nil];
    _cards.push_back(std::move(c));
}

- (void)addRow:(Row)row {
    const NSInteger index = (NSInteger)_rows.size();
    row.card = (int)_cards.size() - 1;
    for (NSControl *c : { row.control, (NSControl *)row.darkWell }) {
        if (!c) continue;
        c.tag = index;
        c.target = self;
        c.action = @selector(rowChanged:);
        [_page addSubview:c];
    }
    _rows.push_back(std::move(row));
}

- (Row)popup:(const jl::SettingRow &)setting {
    Row r;
    r.kind = RowKind::Popup;
    r.heading = [self headingWithText:setting.label];
    NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (const auto &[value, title] : setting.choices) {   // item tags hold the stored value
        [p addItemWithTitle:jl::ns(title)];
        p.lastItem.tag = (NSInteger)value;
    }
    r.control = p;
    r.hint = [self hintWithText:setting.help];
    return r;
}

// A popup beside a small label, lined up with the colour pairs' wells.
- (Row)smallPopup:(const jl::SettingRow &)setting {
    Row r = [self popup:setting];
    r.kind = RowKind::SmallPopup;
    r.heading.font = [NSFont systemFontOfSize:11];
    return r;
}

- (Row)slider:(const jl::SettingRow &)setting {
    Row r;
    r.kind = RowKind::Slider;
    r.heading = [self headingWithText:setting.label];
    NSSlider *s = [NSSlider sliderWithValue:setting.low minValue:setting.low maxValue:setting.high target:nil action:nil];
    s.continuous = YES;
    r.control = s;
    r.value = [self headingWithText:""];
    r.value.alignment = NSTextAlignmentRight;
    r.hint = [self hintWithText:setting.help];
    return r;
}

- (Row)checkbox:(const jl::SettingRow &)setting {
    Row r;
    r.kind = RowKind::Checkbox;
    NSButton *b = [NSButton checkboxWithTitle:jl::ns(setting.label) target:nil action:nil];
    b.font = [NSFont systemFontOfSize:13];
    r.control = b;
    r.hint = [self hintWithText:setting.help];
    return r;
}

- (NSColorWell *)colorWell {
    NSColorWell *w = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    if (@available(macOS 13.0, *)) { w.colorWellStyle = NSColorWellStyleMinimal; }
    return w;
}

- (Row)colorPair:(const jl::SettingRow &)light dark:(const jl::SettingRow &)dark {
    Row r;
    r.kind = RowKind::ColorPair;
    r.heading = [self smallLabel:light.label];
    r.control = [self colorWell];
    r.darkWell = [self colorWell];
    r.lightCaption = [self smallLabel:light.unit];
    r.darkCaption = [self smallLabel:dark.unit];
    r.lightCaption.textColor = r.darkCaption.textColor = [NSColor secondaryLabelColor];
    r.hint = [self hintWithText:dark.help];
    return r;
}

#pragma mark - Cards

- (void)buildRows {
    NSTextField *title = JLCreatePreferencesTitle(@JL_LEVELMETER_NAME);
    title.frame = NSMakeRect(kMargin, kTitleY, 400, 20);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));

    using Kind = jl::SettingRow::Kind;
    _settings = preferenceRows();
    for (size_t i = 0; i < _settings.size(); ++i) {
        const jl::SettingRow &setting = _settings[i];
        Row r;
        switch (setting.kind) {
            case Kind::Heading: [self addCard:setting]; continue;
            case Kind::Choice:
                r = i > 0 && _settings[i - 1].kind == Kind::Colour ? [self smallPopup:setting] : [self popup:setting];
                break;
            case Kind::Slider: r = [self slider:setting]; break;
            case Kind::Toggle: r = [self checkbox:setting]; break;
            case Kind::Colour:
                if (setting.sameLine) continue;   // made with the light one before it
                r = [self colorPair:setting dark:_settings.at(i + 1)];
                break;
            default: continue;
        }
        r.setting = i;
        [self addRow:std::move(r)];
    }
}

#pragma mark - Values

- (void)loadValues {
    for (Row &r : _rows) [self loadValueOfRow:r];
}

- (void)loadValueOfRow:(Row &)r {
    const double value = jl::settingValue(_settings[r.setting], settings());
    switch (r.kind) {
        case RowKind::Popup:
        case RowKind::SmallPopup:
            [(NSPopUpButton *)r.control selectItemWithTag:(NSInteger)value];
            break;
        case RowKind::Slider:
            ((NSSlider *)r.control).doubleValue = value;
            break;
        case RowKind::Checkbox:
            ((NSButton *)r.control).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff;
            break;
        case RowKind::ColorPair:
            // Stored colours are Display P3, matching how the meter draws them.
            ((NSColorWell *)r.control).color = JLColorFromARGB((uint32_t)value);
            r.darkWell.color = JLColorFromARGB((uint32_t)jl::settingValue(_settings[r.setting + 1], settings()));
            break;
    }
}

#pragma mark - Layout

// Places a hint below the current row and returns its height.
- (CGFloat)placeHint:(NSTextField *)hint x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    if (!hint) return 0;
    hint.preferredMaxLayoutWidth = w;
    const CGFloat h = [hint.cell cellSizeForBounds:NSMakeRect(0, 0, w, 1000)].height;
    hint.frame = NSMakeRect(x, y, w, h);
    return h;
}

// Lays out one row from y and returns the y below it.
- (CGFloat)layoutRow:(Row &)r x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    const jl::SettingRow &setting = _settings[r.setting];
    const bool enabled = !setting.enabled || setting.enabled(settings());
    switch (r.kind) {
        case RowKind::Popup:
            r.heading.frame = NSMakeRect(x, y, w, 17);
            y += 21;
            r.control.frame = NSMakeRect(x - 2, y, w + 4, 26);
            y += 30;
            y += [self placeHint:r.hint x:x y:y width:w];
            y += kRowGap;
            break;
        case RowKind::SmallPopup:
            // Label and popup in the colour pairs' columns
            r.heading.frame = NSMakeRect(x, y + 5, 80, 15);
            r.control.frame = NSMakeRect(x + 82, y, w - 80, 26);
            y += 30;
            y += [self placeHint:r.hint x:x y:y width:w];
            y += kRowGap;
            break;
        case RowKind::Slider: {
            r.heading.frame = NSMakeRect(x, y, w * 0.5, 17);
            r.value.stringValue = jl::ns(valueText(setting, settings()));
            r.value.textColor = [NSColor secondaryLabelColor];
            r.value.frame = NSMakeRect(x + w * 0.4, y, w * 0.6, 17);
            y += 21;
            r.control.frame = NSMakeRect(x, y, w, 22);
            y += 26;
            y += [self placeHint:r.hint x:x y:y width:w];
            y += kRowGap;
            break;
        }
        case RowKind::Checkbox:
            r.control.frame = NSMakeRect(x, y, w, 18);
            y += 21;
            if (r.hint) {
                y += [self placeHint:r.hint x:x + kHintIndent y:y width:w - kHintIndent];
            }
            y += kRowGap;
            break;
        case RowKind::ColorPair:
            r.heading.frame = NSMakeRect(x, y + 4, 80, 15);
            r.control.frame = NSMakeRect(x + 84, y, 36, 22);
            r.lightCaption.frame = NSMakeRect(x + 124, y + 4, 40, 15);
            r.darkWell.frame = NSMakeRect(x + 168, y, 36, 22);
            r.darkCaption.frame = NSMakeRect(x + 208, y + 4, 40, 15);
            y += 28;
            // A pair with a hint closes the group.
            if (r.hint) {
                y += [self placeHint:r.hint x:x y:y width:w];
                y += kRowGap;
            }
            break;
    }
    r.control.enabled = enabled;
    if (r.darkWell) r.darkWell.enabled = enabled;
    return y;
}

- (void)refresh {
    const CGFloat columnX[2] = { kMargin, kMargin + kColumnWidth + kColumnGap };
    CGFloat columnY[2] = { kTop, kTop };

    const std::vector<bool> shows = shownRows(_settings, settings());
    for (size_t c = 0; c < _cards.size(); ++c) {
        Card &card = _cards[c];
        bool anyRow = false;
        for (Row &r : _rows) {
            if (r.card != (int)c) continue;
            const bool shown = shows[r.setting];
            hideViews({ r.heading, r.control, r.darkWell, r.value, r.hint, r.lightCaption, r.darkCaption }, !shown);
            anyRow = anyRow || shown;
        }
        hideViews({ card.title, card.box }, !anyRow);
        if (!anyRow) continue;

        const CGFloat top = columnY[card.column];
        const CGFloat x = columnX[card.column] + kCardPad, w = kColumnWidth - 2 * kCardPad;
        CGFloat y = top + kCardPad;
        card.title.frameOrigin = NSMakePoint(x, y);
        y += card.title.frame.size.height + 10;
        for (Row &r : _rows) {
            if (r.card != (int)c || r.control.hidden) continue;
            y = [self layoutRow:r x:x y:y width:w];
        }
        y -= kRowGap;   // the last row's gap becomes the card's padding
        card.box.frame = NSMakeRect(columnX[card.column], top, kColumnWidth, y + kCardPad - top);
        columnY[card.column] = NSMaxY(card.box.frame) + kCardGap;
    }
    const CGFloat bottom = std::max(columnY[0], columnY[1]) - kCardGap + kMargin;
    [_page setFrameSize:NSMakeSize(kPageWidth, bottom)];
}

#pragma mark - Changes

- (void)rowChanged:(NSControl *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)_rows.size()) return;
    Row &r = _rows[(size_t)sender.tag];
    double value = 0;
    size_t setting = r.setting;
    switch (r.kind) {
        case RowKind::Popup:
        case RowKind::SmallPopup:
            value = ((NSPopUpButton *)r.control).selectedItem.tag;
            break;
        case RowKind::Slider:
            value = r.control.doubleValue;
            break;
        case RowKind::Checkbox:
            value = ((NSButton *)r.control).state == NSControlStateValueOn ? 1 : 0;
            break;
        case RowKind::ColorPair:
            if (sender != r.control) ++setting;
            value = JLARGBFromColor(((NSColorWell *)sender).color);
            break;
    }
    jl::changeSetting(_settings[setting], settings(), value);
    // A setting can change others (theme colours) and which rows apply, so
    // reload everything except the control being dragged.
    for (size_t i = 0; i < _rows.size(); ++i) {
        if ((NSInteger)i != sender.tag) [self loadValueOfRow:_rows[i]];
    }
    [self refresh];
    [self notifyChanged];
}

#pragma mark - Helpers

- (void)notifyChanged {
    jl::levelmeter::settingsChanged().notify({ (__bridge const void *)self, {} });
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
