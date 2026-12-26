//
//  PlaybackControlsPreferences.mm
//  foo_jl_playback_controls_ext
//
//  The preferences page
//

#import "PlaybackControlsPreferences.h"
#import "PlaybackControlsDialogs.h"
#import "PlaybackControlsPalette.h"
#import "PlaybackControlsPanelView.h"
#import "PlaybackControlsSlider.h"
#include "../../../../shared/PreferencesCommon.h"
#include "../../../../shared/ThemeColor.h"
#include "../Integration/ComponentInfo.h"
#include "Bridge.h"
#include "Services.h"
#include "playback_controls/ControlsPreferences.h"
#include <algorithm>

using namespace jl::playback_controls;

// The cards are those of Level Meter's page.
static const CGFloat kPageWidth = 660, kPageHeight = 600, kPageMargin = 20, kCardGap = 16, kCardPad = 14, kRowGap = 12;
static const CGFloat kCardWidth = kPageWidth - 2 * kPageMargin;
static const CGFloat kLeft = kPageMargin + kCardPad, kInner = kCardWidth - 2 * kCardPad;
static const CGFloat kHintIndent = 22;     // under a checkbox's title
static const CGFloat kStagePad = 14;       // around the preview
static const CGFloat kTextInset = 2;       // of a label in its frame: what has none goes in by this
static const CGFloat kButtonGap = 8;
static const CGFloat kUseLabelWidth = 240;

#pragma mark - Views

@interface PlaybackControlsPageView : NSView
@end
@implementation PlaybackControlsPageView
- (BOOL)isFlipped {
    return YES;
}
@end

// Shows how large the panel in it is.
@interface PlaybackControlsPreviewStage : NSView
@end
@implementation PlaybackControlsPreviewStage
- (void)drawRect:(NSRect)dirtyRect {
    const NSRect panel = self.subviews.firstObject.frame;
    [NSColor.windowBackgroundColor setFill];
    NSRectFill(panel);
    [NSColor.separatorColor setFill];
    NSFrameRectWithWidthUsingOperation(NSInsetRect(panel, -1, -1), 1, NSCompositingOperationSourceOver);
}
@end

// Up and down goes on to the page.
@interface PlaybackControlsPreviewScroll : NSScrollView
@end
@implementation PlaybackControlsPreviewScroll
- (void)scrollWheel:(NSEvent *)event {
    if (std::abs(event.scrollingDeltaX) > std::abs(event.scrollingDeltaY)) [super scrollWheel:event];
    else [self.nextResponder scrollWheel:event];
}
@end

// Under a slider, where core's marks are
@interface PlaybackControlsWidthMarks : NSView
@property (nonatomic, weak) PlaybackControlsSlider *slider;
@end
@implementation PlaybackControlsWidthMarks
- (void)drawRect:(NSRect)dirtyRect {
    const NSRect range = [self convertRect:self.slider.knobRange fromView:self.slider];
    [NSColor.secondaryLabelColor setFill];
    for (const double mark : kPreviewMarks) {
        const double part = (mark - self.slider.minValue) / (self.slider.maxValue - self.slider.minValue);
        NSRectFill([self backingAlignedRect:NSMakeRect(NSMinX(range) + part * NSWidth(range) - 0.5, 0, 1, NSHeight(self.bounds))
                                    options:NSAlignAllEdgesNearest]);
    }
}
@end

namespace {
struct Card {
    NSTextField *title;
    NSBox *box;
};
struct UseRow {
    PanelUse use;
    NSTextField *title, *help;
    NSPopUpButton *popup;
};
struct SwitchRow {
    jl::SettingRow row;
    NSButton *button;
    NSTextField *help;
};
}  // namespace

#pragma mark -

@implementation PlaybackControlsPreferences {
    std::optional<PanelShared> _shared;
    BOOL _shellInstalled;
    std::shared_ptr<jl::Prompts> _prompts;
    std::string _chosen;                         // the arrangement on show, but see -shownArrangement
    std::shared_ptr<ArrangementEditor> _editor;  // while the page is on screen and no panel is edited
    PlaybackControlsPanelDisplay _display;
    std::unique_ptr<PanelModel> _model;          // after what it uses
    jl::ObserverList<const std::string &>::Token _changes;
    BOOL _appeared;

    PlaybackControlsPageView *_page;
    Card _arrangements, _uses, _behaviour;
    NSTextField *_arrangementLabel, *_copyHelp, *_unreadable, *_widthLabel, *_widthValue, *_heightLabel, *_marksHelp, *_elsewhere;
    NSPopUpButton *_arrangementPopup, *_heightPopup;
    NSButton *_duplicate, *_rename, *_delete, *_editHere, *_copyLine;
    PlaybackControlsPanelView *_preview;
    PlaybackControlsPreviewStage *_stage;
    NSScrollView *_scroll;
    PlaybackControlsSlider *_width;
    PlaybackControlsWidthMarks *_marks;
    PlaybackControlsPaletteView *_palette;       // with the editor
    std::vector<UseRow> _useRows;                // a pop-up's tag is its index
    std::vector<SwitchRow> _switches;
    jl::SettingRow _colourRow, _ownColourRow;
    NSTextField *_colourLabel;
    NSPopUpButton *_colourPopup;                 // an item's tag is what is stored
    NSColorWell *_colourWell;
}

- (instancetype)initWithShared:(const PanelShared &)shared player:(std::unique_ptr<Player>)player shellInstalled:(BOOL)shellInstalled {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _shared.emplace(shared);
        _shellInstalled = shellInstalled;
        _chosen = firstArrangement(shared.store);
        __weak PlaybackControlsPreferences *weakSelf = self;
        _prompts = jl::makePrompts({.place = jl::PromptOptions::Place::Sheet, .window = [weakSelf] {
            return weakSelf.viewLoaded ? (__bridge void *)weakSelf.view.window : nullptr;
        }});
        _model = std::make_unique<PanelModel>([weakSelf] { return [weakSelf shownArrangement]; }, shared, std::move(player), _display);
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(someEditingEnded:)
                                                   name:PlaybackControlsEditingEndedNotification object:nil];
        _changes = shared.store.changed().add([weakSelf](const std::string &) { [weakSelf storeChanged]; });
    }
    return self;
}

- (void)dealloc {
    [_palette clearModel];
    [_preview clearModel];  // foobar2000 may keep the view longer
}

- (NSString *)preferencesTitle {
    return @"Playback Controls";
}

- (void)setPrompts:(std::shared_ptr<jl::Prompts>)prompts {
    _prompts = std::move(prompts);
}

// The first change of a built-in goes on in its copy.
- (std::string)shownArrangement {
    return _editor ? _editor->id() : _chosen;
}

#pragma mark - Building the page

- (void)loadView {
    _page = [[PlaybackControlsPageView alloc] initWithFrame:NSMakeRect(0, 0, kPageWidth, kPageHeight)];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:_page.frame];
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.drawsBackground = NO;
    scroll.documentView = _page;
    self.view = scroll;

    NSTextField *title = JLCreatePreferencesTitle(self.preferencesTitle);
    title.frame = NSMakeRect(kPageMargin, 20, 400, 20);
    [_page addSubview:title];
    JLAddPreferencesInfoButton(_page, title, self, @selector(showComponentInfo:));

    [self buildArrangements];
    _uses = [self cardWithTitle:@(kUsesCard)];
    _copyLine = [self button:@(kCopyLayoutLine) action:@selector(copyLine:)];
    _behaviour = [self cardWithTitle:@(kBehaviourCard)];
    [self buildSwitches];
    [self showValues];
}

- (Card)cardWithTitle:(NSString *)title {
    NSBox *box = [[NSBox alloc] initWithFrame:NSZeroRect];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.cornerRadius = 8;
    box.borderWidth = 1;
    box.borderColor = NSColor.separatorColor;
    box.fillColor = [NSColor.labelColor colorWithAlphaComponent:0.035];
    [_page addSubview:box];
    NSTextField *label = [NSTextField labelWithAttributedString:[[NSAttributedString alloc]
        initWithString:title.uppercaseString
            attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:11 weight:NSFontWeightMedium],
                         NSForegroundColorAttributeName : NSColor.secondaryLabelColor, NSKernAttributeName : @0.6}]];
    label.accessibilityLabel = title;
    [_page addSubview:label];
    return {label, box};
}

- (NSTextField *)label:(NSString *)text {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    [_page addSubview:label];
    return label;
}

- (NSTextField *)hint:(const std::string &)text {
    if (text.empty()) return nil;
    NSTextField *hint = [NSTextField wrappingLabelWithString:jl::ns(text)];
    hint.font = [NSFont systemFontOfSize:11];
    hint.textColor = NSColor.secondaryLabelColor;
    hint.selectable = NO;
    [_page addSubview:hint];
    return hint;
}

- (NSButton *)button:(NSString *)title action:(SEL)action {
    NSButton *button = [NSButton buttonWithTitle:title target:self action:action];
    [_page addSubview:button];
    return button;
}

- (NSPopUpButton *)popup:(NSString *)label action:(SEL)action {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    popup.menu.autoenablesItems = NO;
    popup.accessibilityLabel = label;
    popup.target = self;
    popup.action = action;
    [_page addSubview:popup];
    return popup;
}

- (void)buildArrangements {
    _arrangements = [self cardWithTitle:@(kArrangementsCard)];
    _arrangementLabel = [self label:@"Arrangement"];
    _arrangementPopup = [self popup:@"Arrangement" action:@selector(arrangementChosen:)];
    _duplicate = [self button:@"Duplicate" action:@selector(duplicate:)];
    _rename = [self button:@"Rename..." action:@selector(rename:)];
    _delete = [self button:@"Delete..." action:@selector(remove:)];
    _copyHelp = [self hint:kCopyHelp];
    _unreadable = [self hint:kUnreadable];

    _preview = [[PlaybackControlsPanelView alloc] initWithModel:*_model memory:_shared->memory];
    _display.view = _preview;
    _stage = [[PlaybackControlsPreviewStage alloc] initWithFrame:NSZeroRect];
    [_stage addSubview:_preview];
    _scroll = [[PlaybackControlsPreviewScroll alloc] initWithFrame:NSZeroRect];
    _scroll.drawsBackground = NO;
    _scroll.hasHorizontalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.documentView = _stage;
    [_page addSubview:_scroll];

    _widthLabel = [self label:@"Preview width"];
    _width = [[PlaybackControlsSlider alloc] init];
    _width.minValue = kLeastPreview;
    _width.maxValue = kMostPreview;
    _width.doubleValue = kPreviewWidth;
    _width.accessibilityLabel = @"Preview width";
    _width.target = self;
    _width.action = @selector(sizeChanged:);
    [_page addSubview:_width];
    _marks = [[PlaybackControlsWidthMarks alloc] initWithFrame:NSZeroRect];
    _marks.slider = _width;
    [_page addSubview:_marks];
    _widthValue = [self label:@""];
    _widthValue.textColor = NSColor.secondaryLabelColor;
    _heightLabel = [self label:@"Preview height"];
    _heightPopup = [self popup:@"Preview height" action:@selector(sizeChanged:)];
    for (const PreviewHeight &height : kPreviewHeights) [_heightPopup addItemWithTitle:@(height.title)];
    _marksHelp = [self hint:kMarksHelp];

    _elsewhere = [self hint:kEditedElsewhere];
    _editHere = [self button:@(kEditHere) action:@selector(editHere:)];
}

- (void)buildSwitches {
    for (jl::SettingRow &row : behaviourRows()) {
        NSButton *button = [NSButton checkboxWithTitle:jl::ns(row.label) target:self action:@selector(switched:)];
        button.tag = (NSInteger)_switches.size();
        [_page addSubview:button];
        NSTextField *help = [self hint:row.help];
        button.accessibilityHelp = help.stringValue;
        _switches.push_back({std::move(row), button, help});
    }
    _colourRow = sliderColourRow();
    _ownColourRow = sliderOwnColourRow();
    _colourLabel = [NSTextField labelWithString:jl::ns(_colourRow.label)];
    _colourPopup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    for (const auto &[value, name] : _colourRow.choices) {
        [_colourPopup addItemWithTitle:jl::ns(name)];
        _colourPopup.lastItem.tag = (NSInteger)value;
    }
    _colourPopup.target = self;
    _colourPopup.action = @selector(colourChosen:);
    _colourPopup.accessibilityLabel = _colourLabel.stringValue;
    _colourWell = [[NSColorWell alloc] initWithFrame:NSZeroRect];
    _colourWell.target = self;
    _colourWell.action = @selector(ownColourPicked:);
    _colourWell.accessibilityLabel = jl::ns(_ownColourRow.label);
    for (NSView *view in @[ _colourLabel, _colourPopup, _colourWell ]) [_page addSubview:view];
}

#pragma mark - Showing

- (void)viewWillAppear {
    [super viewWillAppear];
    _appeared = YES;
    _model->shown();
    [self showValues];
    if (!_editor) [self startEditing];
}

- (void)viewDidDisappear {
    [super viewDidDisappear];
    _appeared = NO;
    [self stopEditing];
    _model->hidden();
}

- (void)storeChanged {
    if (!self.viewLoaded) return;
    _chosen = [self shownArrangement];
    [self showValues];
}

- (std::optional<ArrangementInfo>)infoOf:(const std::string &)arrangement {
    const std::vector<ArrangementInfo> all = _shared->store.list();
    const auto found = std::ranges::find(all, arrangement, &ArrangementInfo::id);
    return found == all.end() ? std::nullopt : std::optional(*found);
}

- (void)showValues {
    const std::vector<PanelUse> uses = panelUses(_shared->store, _shellInstalled);  // before the list: it may add to it
    if (!std::ranges::equal(uses, _useRows, {}, &PanelUse::panel, [](const UseRow &row) { return row.use.panel; })) [self makeUseRows:uses];
    const std::vector<ArrangementInfo> all = _shared->store.list();
    for (std::size_t i = 0; i < uses.size(); i++) {
        _useRows[i].use = uses[i];
        [self fill:_useRows[i].popup with:all select:uses[i].arrangement unreadable:NO];
    }
    [self fill:_arrangementPopup with:all select:[self shownArrangement] unreadable:YES];
    for (const SwitchRow &each : _switches) {
        each.button.state = jl::settingValue(each.row, *_shared->settings) != 0 ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [self showColour];
    [self layOut];
}

- (void)showColour {
    [_colourPopup selectItemWithTag:(NSInteger)jl::settingValue(_colourRow, *_shared->settings)];
    _colourWell.hidden = !_ownColourRow.visible(*_shared->settings);
    if (_colourWell.hidden) [_colourWell deactivate];
    else if (!_colourWell.active) _colourWell.color = JLColorFromARGB(sliderFill(*_shared->settings).own);
}

- (void)makeUseRows:(const std::vector<PanelUse> &)uses {
    for (const UseRow &row : _useRows) {
        for (NSView *view in @[ row.title, row.popup ]) [view removeFromSuperview];
        [row.help removeFromSuperview];
    }
    _useRows.clear();
    for (const PanelUse &use : uses) {
        NSString *title = jl::ns(use.title);
        NSPopUpButton *popup = [self popup:title action:@selector(useChosen:)];
        popup.tag = (NSInteger)_useRows.size();
        NSTextField *label = [self label:title];
        label.toolTip = title;
        _useRows.push_back({.use = use, .title = label, .help = [self hint:use.help], .popup = popup});
    }
}

// Two can have the same name, so an item has the id.
- (void)fill:(NSPopUpButton *)popup with:(const std::vector<ArrangementInfo> &)all select:(const std::string &)selected unreadable:(BOOL)unreadable {
    [popup removeAllItems];
    bool builtIn = true;  // these come first
    for (const ArrangementInfo &each : all) {
        if (std::exchange(builtIn, each.builtIn) && !each.builtIn) [popup.menu addItem:NSMenuItem.separatorItem];
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:jl::ns(each.name) action:nil keyEquivalent:@""];
        item.representedObject = jl::ns(each.id);
        item.enabled = each.readable || unreadable;
        [popup.menu addItem:item];
        if (each.id == selected) [popup selectItem:item];
    }
}

#pragma mark - Layout

- (void)layOut {
    CGFloat y = 52;
    y = [self card:_arrangements at:y content:[self](CGFloat top) { return [self layOutArrangements:top]; }];
    y = [self card:_uses at:y content:[self](CGFloat top) { return [self layOutUses:top]; }];
    y = [self card:_behaviour at:y content:[self](CGFloat top) { return [self layOutSwitches:top]; }];
    [_page setFrameSize:NSMakeSize(kPageWidth, y - kCardGap + kPageMargin)];
}

// Gives where the next card begins.
- (CGFloat)card:(const Card &)card at:(CGFloat)top content:(const std::function<CGFloat(CGFloat top)> &)content {
    [card.title sizeToFit];
    [card.title setFrameOrigin:NSMakePoint(kLeft, top + kCardPad)];
    const CGFloat bottom = content(NSMaxY(card.title.frame) + 10) + kCardPad;
    card.box.frame = NSMakeRect(kPageMargin, top, kCardWidth, bottom - top);
    return bottom + kCardGap;
}

- (CGFloat)placeHint:(NSTextField *)hint x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    if (!hint) return y;
    const CGFloat height = ceil([hint.cell cellSizeForBounds:NSMakeRect(0, 0, width, 1000)].height);
    hint.frame = NSMakeRect(x, y, width, height);
    return y + height;
}

// By what one sees of it, which some versions of macOS make smaller than the frame. As wide as its title without a width.
// Gives its right end.
- (CGFloat)place:(NSButton *)button x:(CGFloat)x y:(CGFloat)y width:(CGFloat)width {
    [button sizeToFit];
    const NSSize size = [button alignmentRectForFrame:button.frame].size;
    button.frame = [button frameForAlignmentRect:NSMakeRect(x, y, width > 0 ? width : size.width, size.height)];
    return x + (width > 0 ? width : size.width);
}

- (CGFloat)layOutArrangements:(CGFloat)y {
    const auto info = [self infoOf:[self shownArrangement]];
    const BOOL readable = info && info->readable, own = info && !info->builtIn;
    _duplicate.enabled = readable;
    _rename.enabled = readable && own;
    _delete.enabled = own;

    _arrangementLabel.frame = NSMakeRect(kLeft, y + 4, 90, 17);
    CGFloat x = [self place:_arrangementPopup x:kLeft + 90 y:y width:224];
    for (NSButton *button in @[ _duplicate, _rename, _delete ]) x = [self place:button x:x + kButtonGap y:y width:0];
    y = [self placeHint:_copyHelp x:kLeft y:y + 31 width:kInner] + kRowGap;

    _unreadable.hidden = readable;
    for (NSView *view in @[ _scroll, _widthLabel, _width, _marks, _widthValue, _heightLabel, _heightPopup, _marksHelp ]) view.hidden = !readable;
    const BOOL paused = readable && _appeared && !_editor;
    _elsewhere.hidden = _editHere.hidden = !paused;
    if (!readable) return [self placeHint:_unreadable x:kLeft y:y width:kInner];

    y = [self layOutPreview:y] + kRowGap;
    _widthLabel.frame = NSMakeRect(kLeft, y + 4, 96, 17);
    _width.frame = NSMakeRect(kLeft + 96, y + 2, 186, 20);
    _marks.frame = NSMakeRect(kLeft + 96, y + 22, 186, 4);
    _widthValue.frame = NSMakeRect(kLeft + 286, y + 4, 54, 17);
    _heightLabel.frame = NSMakeRect(kLeft + 344, y + 4, 100, 17);
    [self place:_heightPopup x:kLeft + 446 y:y width:kInner - 446];
    y = [self placeHint:_marksHelp x:kLeft y:y + 30 width:kInner];
    if (_palette) {
        const NSSize size = _palette.fittingSize;  // with its own margins
        _palette.frame = NSMakeRect(kPageMargin + kTextInset, y, size.width, size.height);
        return y + size.height - kCardPad;
    }
    if (!paused) return y;
    y = [self placeHint:_elsewhere x:kLeft y:y + kRowGap width:kInner] + 6;
    [self place:_editHere x:kLeft + kTextInset y:y width:0];
    return NSMaxY(_editHere.frame);
}

- (CGFloat)layOutPreview:(CGFloat)y {
    const CGFloat width = previewWidth(_width.doubleValue), height = kPreviewHeights[std::max<NSInteger>(0, _heightPopup.indexOfSelectedItem)].points;
    const CGFloat stageWidth = std::max(kInner, width + 2 * kStagePad), stageHeight = height + 2 * kStagePad;
    const BOOL scrolls = stageWidth > kInner;
    const CGFloat scroller = scrolls && _scroll.scrollerStyle == NSScrollerStyleLegacy
        ? [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy] : 0;
    _scroll.frame = NSMakeRect(kLeft, y, kInner, stageHeight + scroller);
    _stage.frame = NSMakeRect(0, 0, stageWidth, stageHeight);
    _preview.frame = NSMakeRect(floor((stageWidth - width) / 2), kStagePad, width, height);
    _stage.needsDisplay = YES;
    _widthValue.stringValue = [NSString stringWithFormat:@"%.0f pt", width];
    _width.accessibilityValueDescription = _widthValue.stringValue;
    return NSMaxY(_scroll.frame);
}

- (CGFloat)layOutUses:(CGFloat)y {
    for (const UseRow &row : _useRows) {
        row.title.frame = NSMakeRect(kLeft, y + 4, kUseLabelWidth, 17);
        [self place:row.popup x:kLeft + kUseLabelWidth + 8 y:y width:kInner - kUseLabelWidth - 8];
        y = [self placeHint:row.help x:kLeft y:y + 28 width:kInner] + (row.help ? kRowGap : 6);
    }
    y += 4;
    [self place:_copyLine x:kLeft + kTextInset y:y width:0];
    return NSMaxY(_copyLine.frame);
}

- (CGFloat)layOutSwitches:(CGFloat)y {
    for (const SwitchRow &each : _switches) {
        [self place:each.button x:kLeft + kTextInset y:y width:kInner - kTextInset];
        y = [self placeHint:each.help x:kLeft + kHintIndent y:y + 21 width:kInner - kHintIndent] + kRowGap;
    }
    _colourLabel.frame = NSMakeRect(kLeft, y + 4, 150, 17);
    const CGFloat x = [self place:_colourPopup x:kLeft + 154 y:y width:160];
    _colourWell.frame = NSMakeRect(x + kButtonGap, y, 44, 22);
    return y + 24;
}

#pragma mark - Editing

// One panel is edited at a time. The page doesn't take that from another by itself.
- (void)startEditing {
    [self stopEditing];
    _model->arrangementChanged();
    const auto info = [self infoOf:_chosen];
    if (_appeared && info && info->readable && !PlaybackControlsPanelView.edited) {
        _editor = std::make_shared<ArrangementEditor>(_shared->store, _chosen, std::nullopt);
        [_preview beginEditing:_editor inPage:YES];
        _palette = [[PlaybackControlsPaletteView alloc] initWithEditor:_editor model:*_model onDone:nil];
        [_page addSubview:_palette];
        __weak PlaybackControlsPreferences *weakSelf = self;
        _preview.onShown = ^{ [weakSelf previewShown]; };
        _preview.onEditingEnded = ^{ [weakSelf editingEnded]; };
    }
    [self layOut];
    [_preview layoutSubtreeIfNeeded];
    [self previewShown];
}

- (void)previewShown {
    if (_editor) [_palette showPlaces:_preview.places];
}

- (void)stopEditing {
    [_palette commitTyping];
    [_preview endEditing];
}

// Also because another panel is edited now
- (void)editingEnded {
    [_palette commitTyping];
    _chosen = [self shownArrangement];
    _editor.reset();
    _preview.onShown = nil;
    _preview.onEditingEnded = nil;
    [_palette clearModel];
    [_palette removeFromSuperview];
    _palette = nil;
    [self layOut];
}

// Not at once: another panel may be edited instead, and -startEditing finds it then.
- (void)someEditingEnded:(NSNotification *)notification {
    __weak PlaybackControlsPreferences *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        PlaybackControlsPreferences *page = weakSelf;
        if (page && page->_appeared && !page->_editor) [page startEditing];
    });
}

- (void)editHere:(id)sender {
    [PlaybackControlsPanelView.edited endEditing];
    [self startEditing];
}

#pragma mark - Actions

- (void)showArrangement:(const std::string &)arrangement {
    [self stopEditing];
    _chosen = arrangement;
    [self startEditing];
    [self showValues];
}

- (void)arrangementChosen:(NSPopUpButton *)sender {
    [self showArrangement:jl::str(sender.selectedItem.representedObject)];
}

- (void)report:(const char *)what error:(const jl::Error &)error {
    _prompts->ask(failedPrompt(what, error), {});
}

- (void)duplicate:(id)sender {
    [self stopEditing];
    const auto info = [self infoOf:_chosen];
    const auto copy = info ? _shared->store.duplicate(info->id, info->name) : jl::Result<std::string>(jl::Error{.message = "no such arrangement"});
    if (!copy) [self report:"The arrangement wasn't duplicated" error:copy.error()];
    [self showArrangement:copy ? copy.value() : _chosen];
}

- (void)rename:(id)sender {
    [_palette commitTyping];
    const auto info = [self infoOf:[self shownArrangement]];
    if (!info) return;
    __weak PlaybackControlsPreferences *weakSelf = self;
    const std::string id = info->id;
    PlaybackControlsAskName(self.view.window, @"Rename the arrangement", @"All panels that use it go on using it.", @"Rename", jl::ns(info->name),
                            ^(NSString *name) { [weakSelf rename:id to:jl::str(name)]; });
}

- (void)rename:(const std::string &)arrangement to:(const std::string &)name {
    if (const jl::Status done = _shared->store.rename(arrangement, name); !done) {
        [self report:"The arrangement wasn't renamed" error:done.error()];
        return;
    }
    if (_editor) [self startEditing];  // the palette says the name
}

- (void)remove:(id)sender {
    const auto info = [self infoOf:[self shownArrangement]];
    if (!info) return;
    __weak PlaybackControlsPreferences *weakSelf = self;
    _prompts->ask(deletePrompt(_shared->store, *info), [weakSelf, id = info->id](int button) {
        if (button == kDelete) [weakSelf removeArrangement:id];
    });
}

- (void)removeArrangement:(const std::string &)arrangement {
    [self stopEditing];
    const jl::Status done = _shared->store.remove(arrangement);
    if (!done) [self report:"The arrangement wasn't deleted" error:done.error()];
    [self showArrangement:done ? firstArrangement(_shared->store) : arrangement];
}

- (void)sizeChanged:(id)sender {
    _width.doubleValue = previewWidth(_width.doubleValue);
    [self layOut];
}

- (void)useChosen:(NSPopUpButton *)sender {
    const PanelKey panel = _useRows[(size_t)sender.tag].use.panel;
    const jl::Status done = _shared->store.choose(panel, jl::str(sender.selectedItem.representedObject));
    if (done) return;
    [self report:"The panel's arrangement wasn't changed" error:done.error()];
    [self showValues];
}

- (void)switched:(NSButton *)sender {
    jl::changeSetting(_switches[(size_t)sender.tag].row, *_shared->settings, sender.state == NSControlStateValueOn);
}

- (void)colourChosen:(NSPopUpButton *)sender {
    jl::changeSetting(_colourRow, *_shared->settings, (double)sender.selectedTag);
    [self sliderFillChanged];
}

- (void)ownColourPicked:(NSColorWell *)sender {
    jl::changeSetting(_ownColourRow, *_shared->settings, (double)JLARGBFromColor(sender.color));
    [self sliderFillChanged];
}

- (void)sliderFillChanged {
    [self showColour];
    [NSNotificationCenter.defaultCenter postNotificationName:PlaybackControlsSliderFillNotification object:nil];
}

- (void)copyLine:(id)sender {
    PlaybackControlsOfferLine(*_prompts, separateLine(_shared->store.panels()));
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
