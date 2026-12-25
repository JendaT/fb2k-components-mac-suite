//
//  WaveformPreferences.mm
//  foo_wave_seekbar_mac
//
//  Preferences page for waveform seekbar configuration: core's settingsPage
//  as cards of controls
//

#import "WaveformPreferences.h"
#include "../fb2k_sdk.h"
#include "../../../../shared/jl_beatgrid_api.h"
#import "../Integration/BpmDependency.h"
#import "../../../../shared/PreferencesCommon.h"
#import "../../../../shared/ThemeColor.h"
#include "../Integration/ComponentInfo.h"
#include "Bridge.h"
#include "DesignSettings.h"
#include "MacPrompts.h"
#include "wave_seekbar/SeekbarSettingsPage.h"
#include "wave_seekbar/fb2k/MissingFiles.h"
#include "wave_seekbar/fb2k/SeekbarGuids.h"
#include "wave_seekbar/fb2k/SeekbarServices.h"
#include "wave_seekbar/fb2k/WaveformService.h"
#include <algorithm>
#include <span>

using jl::SettingRow;
using jl::wave_seekbar::MissingFiles;
using Kind = jl::SettingRow::Kind;
namespace rowid = jl::wave_seekbar::rowid;
using Rows = std::span<const SettingRow>;

// Flipped view for top-to-bottom layout (unique class name per extension)
@interface WaveformFlippedView : NSView
@end
@implementation WaveformFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {
// Columns of cards, Cache across the bottom: two, or three when the panel is
// wide enough
const CGFloat kMargin = 20.0;
const CGFloat kColumnGap = 16.0;
const CGFloat kColumnWidth = 302.0;
CGFloat pageWidth(int columns) {
    return 2 * kMargin + columns * kColumnWidth + (columns - 1) * kColumnGap;
}
const CGFloat kCardGap = 16.0;
const CGFloat kCardPad = 14.0;
const CGFloat kRowGap = 12.0;
const CGFloat kHintIndent = 20.0;   // under a checkbox's title

// The categories, and the designs of the chosen one
jl::wave_seekbar::DesignChoice storedDesigns() {
    using namespace waveseek::gpu;
    jl::wave_seekbar::DesignChoice choice;
    choice.categories.assign(kCategories, kCategories + kCategoryCount);
    choice.category = storedCategory();
    const Design *chosen = storedDesign(choice.category);
    for (const Design *d : designsIn(choice.category)) {
        if (d == chosen) choice.design = choice.designs.size();
        jl::wave_seekbar::DesignInfo info{ .slug = d->slug, .number = d->number, .title = d->title, .tagline = d->tagline,
                                           .readsWaveColour = readsWaveColour(*d), .readsBackground = readsBackground(*d) };
        for (const DesignParam &p : d->params) info.params.push_back({ p.name, p.label, p.minValue, p.maxValue, p.defaultValue });
        choice.designs.push_back(std::move(info));
    }
    return choice;
}
}

@interface WaveformPreferences () {
    WaveformFlippedView *_page;
    int _columns;                               // as built: 2, or 3 in a wide panel
    std::vector<SettingRow> _rows;              // a control's tag is its row's index
    NSMutableDictionary<NSString *, NSControl *> *_controls;    // by the row's id
    NSMutableDictionary<NSString *, NSTextField *> *_texts;     // the same: a slider's value, the style's hint, the cache's status
}

@end

@implementation WaveformPreferences

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    return self;
}

- (NSString *)preferencesTitle {
    return @"Waveform Seekbar";
}

- (void)loadView {
    // The page scrolls when the preferences window is shorter than it
    _page = [[WaveformFlippedView alloc] initWithFrame:NSMakeRect(0, 0, pageWidth(2), 600)];
    _page.autoresizingMask = 0;

    NSScrollView *scrollView = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, pageWidth(2), 600)];
    scrollView.hasVerticalScroller = YES;
    scrollView.autohidesScrollers = YES;
    scrollView.borderType = NSNoBorder;
    scrollView.drawsBackground = NO;
    scrollView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scrollView.documentView = _page;
    self.view = scrollView;

    // Allow transparent colors (alpha slider in the color panel)
    [NSColor setIgnoresAlpha:NO];
    [NSColorPanel sharedColorPanel].showsAlpha = YES;

    __weak typeof(self) weakSelf = self;
    MissingFiles::shared().setPage([weakSelf](const MissingFiles::Result &result) { [weakSelf missingFilesCleared:result]; });
    [self buildUIColumns:2];
}

// A third column when the panel is wide enough for it: the page is built
// again (controls keep no state of their own)
- (void)viewDidLayout {
    [super viewDidLayout];
    const int columns = self.view.bounds.size.width >= pageWidth(3) ? 3 : 2;
    if (columns == _columns) return;
    for (NSView *view in [_page.subviews copy]) [view removeFromSuperview];
    [self buildUIColumns:columns];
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

// A description, wrapped to the width; `lines` reserves height for text that changes
- (NSTextField *)addHint:(const std::string &)text x:(CGFloat)x y:(CGFloat *)y width:(CGFloat)width lines:(int)lines {
    NSTextField *hint = [NSTextField wrappingLabelWithString:jl::ns(text)];
    hint.font = [NSFont systemFontOfSize:11];
    hint.textColor = [NSColor secondaryLabelColor];
    hint.preferredMaxLayoutWidth = width;
    CGFloat height = [hint.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)].height;
    height = std::max(height, (CGFloat)lines * 14.0);
    hint.frame = NSMakeRect(x, *y, width, height);
    [_page addSubview:hint];
    *y += height;
    return hint;
}

- (NSTextField *)addSmallLabel:(const std::string &)text frame:(NSRect)frame {
    NSTextField *label = [NSTextField labelWithString:jl::ns(text)];
    label.font = [NSFont systemFontOfSize:11];
    label.frame = frame;
    [_page addSubview:label];
    return label;
}

- (void)addControl:(NSControl *)control forRow:(const SettingRow &)row {
    control.target = self;
    control.action = @selector(controlChanged:);
    control.tag = &row - _rows.data();
    _controls[jl::ns(row.id)] = control;
    [_page addSubview:control];
}

// The items' tags hold the stored values
- (NSPopUpButton *)addPopup:(const SettingRow &)row frame:(NSRect)frame {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:frame pullsDown:NO];
    for (const auto &[number, name] : row.choices) {
        [popup addItemWithTitle:jl::ns(name)];
        popup.lastItem.tag = (NSInteger)number;
    }
    [self addControl:popup forRow:row];
    return popup;
}

// What the row's slider shows, right-aligned
- (void)addValueOf:(const SettingRow &)row size:(CGFloat)size frame:(NSRect)frame {
    NSTextField *value = [NSTextField labelWithString:@""];
    value.font = [NSFont systemFontOfSize:size];
    value.textColor = [NSColor secondaryLabelColor];
    value.alignment = NSTextAlignmentRight;
    value.frame = frame;
    [_page addSubview:value];
    _texts[jl::ns(row.id)] = value;
}

- (NSSlider *)addSlider:(const SettingRow &)row frame:(NSRect)frame {
    NSSlider *slider = [NSSlider sliderWithValue:row.fallback minValue:row.low maxValue:row.high target:nil action:nil];
    slider.continuous = YES;
    slider.frame = frame;
    [self addControl:slider forRow:row];
    return slider;
}

- (void)addColorWell:(const SettingRow &)row x:(CGFloat)x y:(CGFloat)y {
    NSColorWell *well = [[NSColorWell alloc] initWithFrame:NSMakeRect(x, y, 36, 22)];
    // Use popover-style color picker on macOS 13+ (Ventura) for better positioning
    if (@available(macOS 13.0, *)) {
        well.colorWellStyle = NSColorWellStyleMinimal;
    }
    [self addControl:well forRow:row];
}

#pragma mark - Cards

- (void)buildUIColumns:(int)columns {
    _columns = columns;
    jl_beatgrid::ptr grids;
    const jl::wave_seekbar::DesignChoice designs = storedDesigns();
    _rows = jl::wave_seekbar::settingsPage(fb2k::std_api_try_get(grids), designs);
    _controls = [NSMutableDictionary dictionary];
    _texts = [NSMutableDictionary dictionary];

    CGFloat y = 20;  // title as far from the top as foobar2000's own pages
    NSTextField *title = JLCreatePreferencesTitle(@"Waveform Seekbar");
    title.frame = NSMakeRect(kMargin, y, 400, 20);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));
    y += 32;

    CGFloat x = kMargin, bottom = y;
    for (const std::vector<std::string> &column : jl::wave_seekbar::cardColumns(columns, designs.classic())) {
        CGFloat top = y;
        for (const std::string &card : column) top = [self buildCard:[self rowsOfCard:card] atX:x y:top] + kCardGap;
        bottom = std::max(bottom, top);
        x += kColumnWidth + kColumnGap;
    }
    bottom = [self buildCache:[self rowsOfCard:rowid::kCache] atX:kMargin y:bottom width:pageWidth(columns) - 2 * kMargin];
    _page.frame = NSMakeRect(0, 0, pageWidth(columns), bottom + kMargin);

    for (const SettingRow &row : _rows) [self showRow:row];
    [self showWhatCanChange];
    [self updateCacheStatus];
}

// A card's heading and all that is in it
- (Rows)rowsOfCard:(const std::string &)card {
    const auto first = std::ranges::find(_rows, card, &SettingRow::id);
    const auto last = std::find_if(first + 1, _rows.end(), [](const SettingRow &row) { return row.kind == Kind::Heading; });
    return Rows(first, last);
}

- (CGFloat)buildCard:(Rows)rows atX:(CGFloat)cardX y:(CGFloat)top {
    const CGFloat x = cardX + kCardPad, w = kColumnWidth - 2 * kCardPad;
    CGFloat y = [self addCardTitle:jl::ns(rows[0].label) x:x y:top + kCardPad];
    for (size_t i = 1; i < rows.size();) {
        size_t end = i + 1;
        while (end < rows.size() && rows[end].sameLine) ++end;
        const CGFloat indent = jl::wave_seekbar::isUnder(rows[i]) ? kHintIndent : 0;
        y = [self buildLine:rows.subspan(i, end - i) x:x + indent y:y width:w - indent];
        // A bare menu is the end of its switch's group
        const bool bare = rows[i].kind == Kind::Choice && indent > 0 && rows[i].help.empty();
        if (bare && (end == rows.size() || !jl::wave_seekbar::isUnder(rows[end]))) y += kRowGap - 4;
        i = end;
    }
    return [self closeCardAtX:cardX top:top bottom:y - kRowGap width:kColumnWidth];
}

// Rows on one line and the hint below it; returns where the next line goes
- (CGFloat)buildLine:(Rows)line x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    const SettingRow &row = line[0];
    const bool under = jl::wave_seekbar::isUnder(row);
    switch (row.kind) {
        case Kind::Note: return [self buildCaptioned:line x:x y:y width:w];
        case Kind::Toggle: {
            NSButton *box = [NSButton checkboxWithTitle:jl::ns(row.label) target:nil action:nil];
            box.font = [NSFont systemFontOfSize:13];
            box.frame = NSMakeRect(x, y, w, 18);
            [self addControl:box forRow:row];
            y += 21;
            [self addHint:row.help x:x + kHintIndent y:&y width:w - kHintIndent lines:1];
            y += kRowGap;
            return row.id == rowid::kPhraseFollowGrid ? [self addBpmGateAtX:x y:y width:w] : y;
        }
        case Kind::Slider:
            if (jl::wave_seekbar::isDesignParam(row)) {
                NSTextField *name = [self addSmallLabel:row.label frame:NSMakeRect(x, y, w - 52, 15)];
                name.lineBreakMode = NSLineBreakByTruncatingTail;
                name.toolTip = name.stringValue;
                [self addValueOf:row size:11 frame:NSMakeRect(x + w - 50, y, 50, 15)];
                NSSlider *slider = [self addSlider:row frame:NSMakeRect(x, y + 16, w, 20)];
                slider.controlSize = NSControlSizeSmall;
                slider.accessibilityLabel = name.stringValue;
                return y + 41;
            }
            if (under) {    // small, beside its name, close to its switch
                y -= kRowGap - 4;
                [self addSmallLabel:row.label frame:NSMakeRect(x, y + 3, 70, 15)];
                [self addValueOf:row size:11 frame:NSMakeRect(x + w - 40, y + 3, 40, 15)];
                [self addSlider:row frame:NSMakeRect(x + 72, y, w - 72 - 46, 20)].controlSize = NSControlSizeSmall;
                return y + 24 + kRowGap;
            }
            [self addHeading:jl::ns(row.label) x:x y:y width:w];
            [self addValueOf:row size:13 frame:NSMakeRect(x + w - 60, y, 60, 17)];
            [self addSlider:row frame:NSMakeRect(x, y + 21, w, 22)];
            return y + 47 + kRowGap;
        case Kind::Button: {
            NSButton *button = [NSButton buttonWithTitle:jl::ns(row.label) target:nil action:nil];
            button.controlSize = NSControlSizeSmall;
            button.font = [NSFont systemFontOfSize:11];
            [button sizeToFit];
            button.frameOrigin = NSMakePoint(x, y);
            [self addControl:button forRow:row];
            button.action = @selector(resetDesignClicked:);
            return y + button.frame.size.height + kRowGap + 4;
        }
        case Kind::Choice: break;
        default: return y;
    }
    if (under && !row.label.empty()) {      // small, beside its name
        y -= 4;
        [self addSmallLabel:row.label frame:NSMakeRect(x, y + 4, 170, 15)];
        NSPopUpButton *popup = [self addPopup:row frame:NSMakeRect(x + 170, y, w - 170, 24)];
        popup.controlSize = NSControlSizeSmall;
        popup.font = [NSFont systemFontOfSize:11];
        y += 28;
    } else {
        // Without a name or a hint of its own it is part of the switch above
        if (under && row.help.empty()) y -= kRowGap - 4;
        if (!row.label.empty()) y = [self addHeading:jl::ns(row.label) x:x y:y width:w];
        [self addPopup:row frame:NSMakeRect(x - 2, y, w + 4, 26)];
        y += 30;
    }
    if (row.id == rowid::kStyle) {
        _texts[jl::ns(row.id)] = [self addHint:"" x:x y:&y width:w lines:2];
        return y + kRowGap;
    }
    if (row.help.empty()) return y;
    [self addHint:row.help x:x y:&y width:w lines:jl::wave_seekbar::rebuildsPage(row) ? 2 : 1];
    return y + kRowGap;
}

// A name at the left, and a popup or color wells with their names beside it
- (CGFloat)buildCaptioned:(Rows)line x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    if (line.size() == 1) {     // a hint of its own
        [self addHint:line[0].help x:x y:&y width:w lines:1];
        return y + 6;
    }
    const bool popup = line[1].kind == Kind::Choice;
    [self addSmallLabel:line[0].label frame:NSMakeRect(x, y + (popup ? 5 : 4), 70, 15)];
    if (popup) {
        [self addPopup:line[1] frame:NSMakeRect(x + 70, y, w - 68, 26)];
        y += 30;
        [self addHint:line[1].help x:x y:&y width:w lines:1];
        return y + kRowGap;
    }
    CGFloat wx = x + 72;
    for (const SettingRow &well : line.subspan(1)) {
        [self addColorWell:well x:wx y:y];
        [self addSmallLabel:well.label frame:NSMakeRect(wx + 40, y + 4, 70, 15)];
        wx += 82;
    }
    return y + 28;
}

// BPM Analyzer missing, too old or just installed: the gate says so and installs it
- (CGFloat)addBpmGateAtX:(CGFloat)x y:(CGFloat)y width:(CGFloat)w {
    JLDependencyManager *bpm = waveseekBpmDependency();
    if (![bpm needsGate]) return y;
    y -= kRowGap - 2;
    JLDependencyGate *gate = [[JLDependencyGate alloc] initWithFrame:NSMakeRect(x, y, w, 62) manager:bpm];
    const CGFloat height = gate.preferredHeight;
    [gate setFrameSize:NSMakeSize(w, height)];
    [_page addSubview:gate];
    return y + height + kRowGap;
}

- (CGFloat)buildCache:(Rows)rows atX:(CGFloat)cardX y:(CGFloat)top width:(CGFloat)width {
    const CGFloat x = cardX + kCardPad, w = width - 2 * kCardPad;
    CGFloat y = [self addCardTitle:jl::ns(rows[0].label) x:x y:top + kCardPad];

    // Fields from the left: they end at x + 306. Buttons from the right: the
    // two take about 245 of the narrowest (two-column) card's 592.
    CGFloat left = x, right = x + w;
    size_t i = 1;
    for (; rows[i].kind == Kind::Integer; ++i) {
        const SettingRow &row = rows[i];
        const CGFloat fieldWidth = i == 1 ? 64 : 54;
        [self addSmallLabel:row.label frame:NSMakeRect(left, y + 4, 52, 15)];
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(left + 54, y, fieldWidth, 22)];
        NSNumberFormatter *formatter = [[NSNumberFormatter alloc] init];
        formatter.minimum = @((int)row.low);
        formatter.maximum = @((int)row.high);
        field.formatter = formatter;
        [self addControl:field forRow:row];
        left += 54 + fieldWidth + 4;
        [self addSmallLabel:row.unit frame:NSMakeRect(left, y + 4, i == 1 ? 24 : 34, 15)];
        left += 38;
    }
    for (; rows[i].kind == Kind::Button; ++i) {
        const SettingRow &row = rows[i];
        NSButton *button = [NSButton buttonWithTitle:jl::ns(row.label) target:nil action:nil];
        [button sizeToFit];
        button.frameOrigin = NSMakePoint(right - button.frame.size.width, y - 3);
        [self addControl:button forRow:row];
        button.action = row.id == rowid::kClearCache ? @selector(clearCacheClicked:) : @selector(clearMissingClicked:);
        right = NSMinX(button.frame) - 8;
    }
    _controls[@(rowid::kClearMissing)].enabled = !MissingFiles::shared().clearing();
    y += 28;
    for (; i < rows.size(); ++i) {
        NSTextField *hint = [self addHint:rows[i].help x:x y:&y width:w lines:1];
        if (!rows[i].id.empty()) _texts[jl::ns(rows[i].id)] = hint;
    }
    return [self closeCardAtX:cardX top:top bottom:y width:width];
}

#pragma mark - Values

- (void)showRow:(const SettingRow &)row {
    NSControl *control = _controls[jl::ns(row.id)];
    if (!control) return;
    jl::SettingsStore &store = jl::wave_seekbar::settingsStore();
    const double value = jl::settingValue(row, store);
    switch (row.kind) {
        case Kind::Choice: [(NSPopUpButton *)control selectItemWithTag:(NSInteger)value]; break;
        case Kind::Toggle: ((NSButton *)control).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff; break;
        // Stored colours are Display P3, matching how the seekbar draws them
        case Kind::Colour: ((NSColorWell *)control).color = JLColorFromARGB((uint32_t)value); break;
        case Kind::Integer: control.integerValue = (NSInteger)jl::storedSetting(row, store); break;
        case Kind::Slider:
            control.doubleValue = value;
            [self showTextOf:row];
            break;
        default: break;
    }
    if (row.id == rowid::kStyle) [self showTextOf:row];
}

- (void)showTextOf:(const SettingRow &)row {
    jl::SettingsStore &store = jl::wave_seekbar::settingsStore();
    const std::string text = row.id == rowid::kStyle ? jl::wave_seekbar::styleHint(store) : jl::settingText(row, store);
    _texts[jl::ns(row.id)].stringValue = jl::ns(text);
}

- (void)showWhatCanChange {
    for (const SettingRow &row : _rows) {
        if (row.enabled) _controls[jl::ns(row.id)].enabled = row.enabled(jl::wave_seekbar::settingsStore());
    }
}

- (void)updateCacheStatus {
    const auto stats = jl::wave_seekbar::getWaveformService().getCacheStats();
    _texts[@(rowid::kCacheStatus)].stringValue =
        jl::ns(jl::wave_seekbar::cacheStatus(stats.totalSizeBytes, stats.entryCount, stats.detailCount));
}

#pragma mark - Actions

- (void)controlChanged:(NSControl *)sender {
    const SettingRow &row = _rows[(size_t)sender.tag];
    double value = 0;
    switch (row.kind) {
        case Kind::Choice: value = (double)((NSPopUpButton *)sender).selectedTag; break;
        case Kind::Toggle: value = ((NSButton *)sender).state == NSControlStateValueOn; break;
        case Kind::Colour: value = JLARGBFromColor(((NSColorWell *)sender).color); break;
        case Kind::Integer: value = (double)sender.integerValue; break;
        // A design draws with the float that is stored
        default: value = jl::wave_seekbar::isDesignParam(row) ? (double)sender.floatValue : sender.doubleValue; break;
    }
    jl::changeSetting(row, jl::wave_seekbar::settingsStore(), value);
    // A slider stays where the mouse holds it
    if (row.kind == Kind::Slider || row.id == rowid::kStyle) [self showTextOf:row];
    const std::vector<std::string> also = jl::wave_seekbar::alsoChanged(row);
    for (const SettingRow &other : _rows) {
        if (!other.id.empty() && std::ranges::find(also, other.id) != also.end()) [self showRow:other];
    }
    [self showWhatCanChange];
    if (jl::wave_seekbar::isDesignParam(row)) jl::wave_seekbar::designParamsChanged().notify({});
    else if (jl::wave_seekbar::showsInSeekbars(row)) jl::wave_seekbar::settingsChanged().notify({ .sender = (__bridge const void *)self });
    if (jl::wave_seekbar::rebuildsPage(row)) [self rebuildPage];
}

// The page has other controls for each category and design: built again once
// the popup that asked for it is done
- (void)rebuildPage {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf.view.window makeFirstResponder:nil];
        for (NSView *view in [strongSelf->_page.subviews copy]) [view removeFromSuperview];
        [strongSelf buildUIColumns:strongSelf->_columns];
    });
}

- (void)resetDesignClicked:(id)sender {
    jl::wave_seekbar::resetDesign(_rows, jl::wave_seekbar::settingsStore());
    for (const SettingRow &row : _rows) {
        if (jl::wave_seekbar::isDesignParam(row)) [self showRow:row];
    }
    jl::wave_seekbar::designParamsChanged().notify({});
}

- (void)clearCacheClicked:(id)sender {
    const jl::Prompt prompt = jl::wave_seekbar::clearCachePrompt();
    if (jl::answerOf(prompt, [jl::alertFor(prompt) runModal]) != 0) return;
    jl::wave_seekbar::getWaveformService().clearCache();
    [self updateCacheStatus];
}

// No confirmation: only the entries of files that are gone go
- (void)clearMissingClicked:(id)sender {
    if (MissingFiles::shared().clearing()) return;
    MissingFiles::shared().clear();
    _controls[@(rowid::kClearMissing)].enabled = NO;
}

- (void)missingFilesCleared:(const MissingFiles::Result &)result {
    _controls[@(rowid::kClearMissing)].enabled = YES;
    [jl::alertFor(jl::wave_seekbar::missingFilesPrompt(result.entriesRemoved, result.bytesRemoved)) runModal];
    [self updateCacheStatus];
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end

// Preferences page registration
namespace {
    class waveform_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            return fb2k::wrapNSObject([[WaveformPreferences alloc] init]);
        }

        const char* get_name() override {
            return "Waveform Seekbar";
        }

        GUID get_guid() override {
            return jl::wave_seekbar::guid_preferences_page;
        }

        GUID get_parent_guid() override {
            return preferences_page::guid_display;
        }
    };

    FB2K_SERVICE_FACTORY(waveform_preferences_page);
}
