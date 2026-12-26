//
//  PlaybackControlsPalette.mm
//  foo_jl_playback_controls_ext
//
//  The palette and the inspector
//

#import "PlaybackControlsPalette.h"
#import "PlaybackControlsEditOverlay.h"
#import "PlaybackControlsPickers.h"
#include "../../../../shared/PreferencesCommon.h"
#include "Bridge.h"
#include "playback_controls/Customize.h"
#include <algorithm>
#include <cmath>

using namespace jl::playback_controls;

static const CGFloat kPaletteWidth = 330, kInspectorWidth = 220, kHeaderWidth = 56;
static const CGFloat kMargin = 14, kGap = 6;
static const CGFloat kRingWidth = 4;      // of the focus, around the fields
static const CGFloat kLeastHeight = 330;  // room for the inspector of any item
static const CGFloat kDragDistance = 3;

#pragma mark - Views

// Buttons in as many lines as they need
@interface PlaybackControlsFlowView : NSView
- (instancetype)initWithWidth:(CGFloat)width;
- (void)showViews:(NSArray<NSView *> *)views;
@end

@implementation PlaybackControlsFlowView {
    CGFloat _width, _height;
}

- (instancetype)initWithWidth:(CGFloat)width {
    self = [super initWithFrame:NSZeroRect];
    if (self) _width = width;
    return self;
}

- (BOOL)isFlipped {
    return YES;
}

- (void)showViews:(NSArray<NSView *> *)views {
    self.subviews = views;
    CGFloat x = 0, y = 0, line = 0;
    for (NSView *view in views) {
        const NSSize size = view.fittingSize;
        const CGFloat width = std::min(size.width, _width);
        if (x > 0 && x + width > _width) {
            x = 0;
            y += line + 4;
            line = 0;
        }
        view.frame = NSMakeRect(x, y, width, size.height);
        x += width + 4;
        line = std::max(line, size.height);
    }
    _height = y + line;
    [self invalidateIntrinsicContentSize];
}

- (NSSize)intrinsicContentSize {
    return NSMakeSize(_width, _height);
}

@end

@interface PlaybackControlsInspectorDocument : NSStackView
@end
@implementation PlaybackControlsInspectorDocument
- (BOOL)isFlipped {
    return YES;
}
@end

// A press adds the item, a drag takes it along.
@interface PlaybackControlsPaletteEntry : NSButton <NSDraggingSource>
@property (nonatomic, copy, nullable) NSPasteboardItem * (^dragged)(void);  // none: it can only be pressed
@end

@implementation PlaybackControlsPaletteEntry {
    NSPoint _pressed;
    BOOL _down;
}

- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    return YES;
}

- (void)mouseDown:(NSEvent *)event {
    if (!self.enabled) return;
    _pressed = event.locationInWindow;
    _down = YES;
    self.highlighted = YES;
}

- (void)mouseDragged:(NSEvent *)event {
    const NSPoint now = event.locationInWindow;
    if (!_down || !self.dragged || std::hypot(now.x - _pressed.x, now.y - _pressed.y) < kDragDistance) return;
    _down = NO;
    self.highlighted = NO;
    NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:self.dragged()];
    NSBitmapImageRep *rep = [self bitmapImageRepForCachingDisplayInRect:self.bounds];
    NSImage *picture = [[NSImage alloc] initWithSize:self.bounds.size];
    if (rep) {
        [self cacheDisplayInRect:self.bounds toBitmapImageRep:rep];
        [picture addRepresentation:rep];
    }
    [item setDraggingFrame:self.bounds contents:picture];
    [self beginDraggingSessionWithItems:@[ item ] event:event source:self];
}

- (void)mouseUp:(NSEvent *)event {
    if (!_down) return;
    _down = NO;
    self.highlighted = NO;
    if (NSPointInRect([self convertPoint:event.locationInWindow fromView:nil], self.bounds)) [self sendAction:self.action to:self.target];
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return context == NSDraggingContextWithinApplication ? NSDragOperationCopy : NSDragOperationNone;
}

@end

#pragma mark -

namespace {
struct FieldRow {
    Field field;
    NSView *control;          // a pop-up, a switch, a text field or the button of a symbol
    NSStepper *stepper;       // of a number
    NSTextField *hint;        // below a title format or symbol: its text now, or what is wrong
};

bool sameShape(const Field &a, const Field &b) {
    return a.kind == b.kind && a.label == b.label && a.choices == b.choices && a.low == b.low && a.high == b.high;
}

NSString *numberText(double number) {
    return [NSString stringWithFormat:@"%.0f", number];
}

NSButton *pushButton(NSString *title, id target, SEL action) {
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:11];
    return button;
}

NSTextField *wrapping(NSString *text, CGFloat width) {
    NSTextField *label = [NSTextField wrappingLabelWithString:text];
    label.font = [NSFont systemFontOfSize:11];
    label.textColor = NSColor.secondaryLabelColor;
    label.selectable = NO;
    label.preferredMaxLayoutWidth = width;
    [label.widthAnchor constraintLessThanOrEqualToConstant:width].active = YES;
    return label;
}

NSStackView *column(NSArray<NSView *> *views) {
    NSStackView *stack = [NSStackView stackViewWithViews:views];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = kGap;
    return stack;
}
}  // namespace

@interface PlaybackControlsPaletteView () <NSTextFieldDelegate>
@end

@implementation PlaybackControlsPaletteView {
    std::shared_ptr<ArrangementEditor> _editor;
    PanelModel *_model;
    void (^_onDone)(void);
    jl::ObserverList<>::Token _changes;
    std::vector<PaletteEntry> _entries;
    std::vector<FieldRow> _rows;
    std::optional<std::size_t> _typing;  // the row whose text isn't taken over yet
    std::optional<ItemId> _typedFor;     // what was selected then
    Arrangement _typedIn;
    std::vector<ItemId> _unplaced;       // in the order of their buttons
    std::string _unplacedText;

    NSTextField *_note, *_title, *_message;
    NSStackView *_fields, *_rest;
    PlaybackControlsFlowView *_actions;
    NSButton *_newRow, *_undo, *_revert;
    NSPopover *_picker;                // while it is open
    std::optional<ItemId> _pickedFor;  // what was selected then
}

- (instancetype)initWithEditor:(std::shared_ptr<ArrangementEditor>)editor model:(PanelModel &)model onDone:(void (^)(void))onDone {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _editor = std::move(editor);
        _model = &model;
        _onDone = [onDone copy];
        __weak PlaybackControlsPaletteView *weakSelf = self;
        _changes = _editor->changed().add([weakSelf] { [weakSelf update]; });
        [self build];
        [self update];
    }
    return self;
}

- (void)clearModel {
    [self closePicker];
    _model = nullptr;
    _typing.reset();
}

#pragma mark - What stays

- (void)build {
    _note = wrapping(@"", kPaletteWidth + kInspectorWidth);
    _title = [NSTextField labelWithString:@""];
    _title.font = [NSFont systemFontOfSize:12 weight:NSFontWeightSemibold];
    _title.lineBreakMode = NSLineBreakByTruncatingTail;
    _fields = column(@[]);
    _actions = [[PlaybackControlsFlowView alloc] initWithWidth:kInspectorWidth];
    _rest = column(@[]);
    _message = [NSTextField labelWithString:@""];
    _message.font = [NSFont systemFontOfSize:11];
    _message.lineBreakMode = NSLineBreakByTruncatingTail;
    [_message setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
    [_message setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSView *palette = [self paletteColumn];
    NSScrollView *inspector = [self inspectorColumn];
    _undo = pushButton(@"Undo", self, @selector(undo:));
    _revert = pushButton(@"Revert", self, @selector(revert:));
    NSStackView *buttons = [NSStackView stackViewWithViews:@[ _message, _undo, _revert ]];
    if (_onDone) [buttons addArrangedSubview:pushButton(@"Done", self, @selector(done:))];

    for (NSView *view in @[ _note, palette, inspector, buttons ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [_note.topAnchor constraintEqualToAnchor:self.topAnchor constant:kMargin],
        [_note.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:kMargin],
        [palette.topAnchor constraintEqualToAnchor:_note.bottomAnchor constant:10],
        [palette.leadingAnchor constraintEqualToAnchor:_note.leadingAnchor],
        [palette.widthAnchor constraintEqualToConstant:kPaletteWidth],
        [inspector.topAnchor constraintEqualToAnchor:palette.topAnchor],
        [inspector.leadingAnchor constraintEqualToAnchor:palette.trailingAnchor constant:20 - kRingWidth],
        [inspector.widthAnchor constraintEqualToConstant:kRingWidth + kInspectorWidth + 16],  // the scroller beside its content
        [inspector.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
        [inspector.heightAnchor constraintGreaterThanOrEqualToConstant:kLeastHeight],
        [buttons.topAnchor constraintGreaterThanOrEqualToAnchor:palette.bottomAnchor constant:10],
        [buttons.topAnchor constraintEqualToAnchor:inspector.bottomAnchor constant:10],
        [buttons.leadingAnchor constraintEqualToAnchor:_note.leadingAnchor],
        [buttons.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-kMargin],
        [buttons.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-kMargin],
    ]];
}

- (NSView *)paletteColumn {
    NSStackView *all = column(@[]);
    for (const PaletteSection &section : palette(_model->selectors())) {
        NSTextField *header = JLCreateSectionHeader(jl::ns(section.title));
        [header.widthAnchor constraintEqualToConstant:kHeaderWidth].active = YES;
        NSMutableArray *buttons = [NSMutableArray array];
        for (const PaletteEntry &entry : section.entries) [buttons addObject:[self buttonFor:entry]];
        PlaybackControlsFlowView *flow = [[PlaybackControlsFlowView alloc] initWithWidth:kPaletteWidth - kHeaderWidth - 8];
        [flow showViews:buttons];
        NSStackView *line = [NSStackView stackViewWithViews:@[ header, flow ]];
        line.alignment = NSLayoutAttributeTop;
        line.spacing = 8;
        [all addArrangedSubview:line];
    }
    [all addArrangedSubview:wrapping(@(kCustomizeHelp), kPaletteWidth)];
    return all;
}

- (NSButton *)buttonFor:(const PaletteEntry &)entry {
    PlaybackControlsPaletteEntry *button = [PlaybackControlsPaletteEntry buttonWithTitle:jl::ns(entry.title) target:self
                                                                                  action:@selector(add:)];
    button.controlSize = NSControlSizeSmall;
    button.font = [NSFont systemFontOfSize:11];
    if (NSImage *symbol = entry.symbol.empty() ? nil : [NSImage imageWithSystemSymbolName:jl::ns(entry.symbol) accessibilityDescription:nil]) {
        button.image = symbol;
        button.imagePosition = NSImageLeading;
        button.imageScaling = NSImageScaleProportionallyDown;
    }
    button.tag = (NSInteger)_entries.size();
    if (entry.item) {
        __weak PlaybackControlsPaletteView *weakSelf = self;
        const NSInteger index = button.tag;
        button.dragged = ^{ return [weakSelf pasteboardItemOf:index]; };
    }
    if (entry.does == PaletteEntry::Does::AddRow) _newRow = button;
    _entries.push_back(entry);
    return button;
}

- (NSPasteboardItem *)pasteboardItemOf:(NSInteger)entry {
    [self commitTyping];
    NSPasteboardItem *held = [[NSPasteboardItem alloc] init];
    [held setString:jl::ns(_editor->session().text(false)) forType:PlaybackControlsItemPasteboardType];
    [held setString:jl::ns(textOf(*_entries[(size_t)entry].item)) forType:PlaybackControlsNewItemPasteboardType];
    return held;
}

- (NSScrollView *)inspectorColumn {
    PlaybackControlsInspectorDocument *document = [PlaybackControlsInspectorDocument stackViewWithViews:@[ _title, _fields, _actions, _rest ]];
    document.orientation = NSUserInterfaceLayoutOrientationVertical;
    document.alignment = NSLayoutAttributeLeading;
    document.spacing = 10;
    document.edgeInsets = NSEdgeInsetsMake(0, kRingWidth, kRingWidth, 0);
    document.translatesAutoresizingMaskIntoConstraints = NO;
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    scroll.drawsBackground = NO;
    scroll.hasVerticalScroller = YES;
    scroll.autohidesScrollers = YES;
    scroll.documentView = document;
    [NSLayoutConstraint activateConstraints:@[
        [document.topAnchor constraintEqualToAnchor:scroll.contentView.topAnchor],
        [document.leadingAnchor constraintEqualToAnchor:scroll.contentView.leadingAnchor],
        [document.widthAnchor constraintEqualToConstant:kRingWidth + kInspectorWidth],
    ]];
    return scroll;
}

#pragma mark - What changes

// Something else than this view made a change, with VoiceOver for example, which leaves the keys here.
- (void)finishTyping {
    if (!_typing) return;
    const auto selected = _editor->selected();
    if (!sameContent(_editor->now(), _typedIn)) {
        _typing.reset();  // the item may be gone, and its id another one's
    } else if (selected != _typedFor) {
        [self commitTyping];  // the rows are still those of the item
        _editor->select(selected);
    }
}

- (void)update {
    [self finishTyping];
    if (_editor->selected() != _pickedFor) [self closePicker];
    const Arrangement &now = _editor->now();
    _note.stringValue = jl::ns(sharedNote(now));
    _title.stringValue = jl::ns(inspectorTitle(*_editor));
    _undo.enabled = _editor->canUndo();
    _revert.enabled = _editor->canRevert();
    _newRow.enabled = now.rows.size() < kMaxRows;

    std::vector<Field> fields = inspector(*_editor);
    const bool same = std::ranges::equal(_rows, fields, [](const FieldRow &row, const Field &field) { return sameShape(row.field, field); });
    if (!same) [self makeRows:fields];
    for (std::size_t i = 0; i < _rows.size(); i++) {
        _rows[i].field = std::move(fields[i]);
        if (_typing != i) [self showRow:_rows[i]];
    }
    [self showActions];
}

- (void)showActions {
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    if (_editor->selected()) [titles addObjectsFromArray:@[ @"Move Left", @"Move Right", @"Remove" ]];
    if (isGroupSelected(*_editor)) [titles addObject:@"Ungroup"];
    if (!_editor->selected() && emptyRow(_editor->now())) [titles addObject:@"Remove Empty Row"];
    if ([titles isEqual:[_actions.subviews valueForKey:@"title"]]) return;
    NSMutableArray *buttons = [NSMutableArray array];
    for (NSString *title in titles) [buttons addObject:pushButton(title, self, @selector(act:))];
    [_actions showViews:buttons];
}

- (void)makeRows:(const std::vector<Field> &)fields {
    _typing.reset();
    _rows.clear();
    for (NSView *view in _fields.arrangedSubviews.copy) [view removeFromSuperview];
    for (const Field &field : fields) [_fields addArrangedSubview:[self makeRow:field]];
}

- (NSView *)makeRow:(const Field &)field {
    FieldRow row{.field = field};
    NSString *label = jl::ns(field.label);
    const NSInteger index = (NSInteger)_rows.size();
    NSView *line;
    switch (field.kind) {
        case Field::Kind::Toggle: {
            NSButton *button = [NSButton checkboxWithTitle:label target:self action:@selector(toggled:)];
            button.controlSize = NSControlSizeSmall;
            button.font = [NSFont systemFontOfSize:11];
            button.tag = index;
            row.control = line = button;
            break;
        }
        case Field::Kind::Choice: {
            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
            popup.controlSize = NSControlSizeSmall;
            popup.font = [NSFont systemFontOfSize:11];
            for (const std::string &choice : field.choices) [popup addItemWithTitle:jl::ns(choice)];
            popup.target = self;
            popup.action = @selector(chosen:);
            popup.tag = index;
            row.control = popup;
            line = [NSStackView stackViewWithViews:@[ JLCreateLabel(label), popup ]];
            break;
        }
        case Field::Kind::Number: {
            NSTextField *text = [self textFieldFor:index];
            [text.widthAnchor constraintEqualToConstant:44].active = YES;
            row.control = text;
            row.stepper = [[NSStepper alloc] initWithFrame:NSZeroRect];
            row.stepper.controlSize = NSControlSizeSmall;
            row.stepper.minValue = field.low;
            row.stepper.maxValue = field.high;
            row.stepper.valueWraps = NO;
            row.stepper.target = self;
            row.stepper.action = @selector(stepped:);
            row.stepper.tag = index;
            row.stepper.accessibilityLabel = label;
            line = [NSStackView stackViewWithViews:@[ JLCreateLabel(label), text, row.stepper ]];
            break;
        }
        case Field::Kind::Symbol: {
            NSButton *button = pushButton(@"", self, @selector(pickSymbol:));
            button.tag = index;
            button.imagePosition = NSImageLeading;
            button.lineBreakMode = NSLineBreakByTruncatingTail;
            [button.widthAnchor constraintLessThanOrEqualToConstant:kInspectorWidth - 50].active = YES;
            row.control = button;
            row.hint = [self hintLabel];
            NSStackView *stack = column(@[ [NSStackView stackViewWithViews:@[ JLCreateLabel(label), button ]], row.hint ]);
            stack.spacing = 3;
            line = stack;
            break;
        }
        case Field::Kind::Text:
        case Field::Kind::Format: {
            NSTextField *text = [self textFieldFor:index];
            [text.widthAnchor constraintEqualToConstant:kInspectorWidth].active = YES;
            row.control = text;
            NSStackView *stack = column(@[ JLCreateLabel(label), text ]);
            stack.spacing = 3;
            if (field.kind != Field::Kind::Text) {
                row.hint = [self hintLabel];
                [stack addArrangedSubview:row.hint];
            }
            line = stack;
            break;
        }
    }
    row.control.accessibilityLabel = label;
    _rows.push_back(std::move(row));
    return line;
}

- (NSTextField *)hintLabel {
    NSTextField *hint = JLCreateHelperText(@"");
    hint.lineBreakMode = NSLineBreakByTruncatingTail;
    [hint.widthAnchor constraintLessThanOrEqualToConstant:kInspectorWidth].active = YES;
    return hint;
}

- (NSTextField *)textFieldFor:(NSInteger)index {
    NSTextField *text = [NSTextField textFieldWithString:@""];
    text.controlSize = NSControlSizeSmall;
    text.font = [NSFont systemFontOfSize:11];
    text.usesSingleLineMode = YES;
    text.cell.scrollable = YES;
    text.delegate = self;
    text.tag = index;
    return text;
}

- (void)showRow:(const FieldRow &)row {
    const FieldValue &value = row.field.value;
    switch (row.field.kind) {
        case Field::Kind::Toggle: ((NSButton *)row.control).state = value.number != 0 ? NSControlStateValueOn : NSControlStateValueOff; break;
        case Field::Kind::Choice: [(NSPopUpButton *)row.control selectItemAtIndex:(NSInteger)value.number]; break;
        case Field::Kind::Number:
            ((NSTextField *)row.control).stringValue = numberText(value.number);
            row.stepper.doubleValue = value.number;
            break;
        case Field::Kind::Symbol: {
            NSButton *button = (NSButton *)row.control;
            button.title = value.text.empty() ? @(kUsualSymbol) : jl::ns(value.text);
            button.image = PlaybackControlsSymbol(value.text.empty() ? row.field.usual : value.text);
            button.accessibilityValue = button.title;
            break;
        }
        default: ((NSTextField *)row.control).stringValue = jl::ns(value.text);
    }
    [self showHint:row];
}

// Empty if the text can be taken over. A symbol is checked by its picker, but it may come from a newer macOS.
- (std::string)errorIn:(const FieldRow &)row {
    if (row.field.kind == Field::Kind::Symbol) {
        const std::string &symbol = row.field.value.text;
        return symbol.empty() || PlaybackControlsSymbol(symbol) ? "" : kWrongSymbol;
    }
    if (row.field.kind != Field::Kind::Format || _model->checkFormat(jl::str(((NSTextField *)row.control).stringValue))) return {};
    return kWrongFormat;
}

- (void)showHint:(const FieldRow &)row {
    if (!row.hint || !_model) return;
    std::string hint = [self errorIn:row];
    const bool wrong = !hint.empty();
    if (!wrong && row.field.kind == Field::Kind::Format) {
        const std::string text = jl::str(((NSTextField *)row.control).stringValue);
        if (!text.empty()) hint = _model->result(text);
    }
    row.hint.stringValue = jl::ns(hint);
    row.hint.hidden = hint.empty();
    row.hint.textColor = wrong ? NSColor.systemRedColor : NSColor.secondaryLabelColor;
}

- (void)showPlaces:(const Solved &)places {
    if (!_model) return;
    for (const FieldRow &row : _rows) [self showHint:row];

    const NotShown all = notShown(_editor->now(), places);
    std::vector<ItemId> ids;
    std::string text;
    const std::pair<const char *, const std::vector<Unplaced> &> lists[] = {
        {kNoRoom, all.noRoom}, {kHiddenSpaces, all.spaces}, {kUnknownItems, all.unknown}};
    for (const auto &[heading, items] : lists) {
        for (const Unplaced &item : items) {
            ids.push_back(item.id);
            text += item.title + "\n";
        }
        text += "\n";
    }
    if (ids == _unplaced && text == _unplacedText) return;  // it is told each second
    _unplaced = std::move(ids);
    _unplacedText = std::move(text);
    for (NSView *view in _rest.arrangedSubviews.copy) [view removeFromSuperview];
    NSInteger index = 0;
    for (const auto &[heading, items] : lists) {
        if (items.empty()) continue;
        NSMutableArray *buttons = [NSMutableArray array];
        for (const Unplaced &item : items) {
            NSButton *button = pushButton(jl::ns(item.title), self, @selector(selectUnplaced:));
            button.tag = index++;
            [buttons addObject:button];
        }
        PlaybackControlsFlowView *flow = [[PlaybackControlsFlowView alloc] initWithWidth:kInspectorWidth];
        [flow showViews:buttons];
        [_rest addArrangedSubview:JLCreateSectionHeader(@(heading))];
        [_rest addArrangedSubview:flow];
    }
}

#pragma mark - Actions

- (void)report:(const jl::Status &)status {
    _message.stringValue = status ? @"" : [@"Not changed: " stringByAppendingString:jl::ns(status.error().message)];
    _message.toolTip = _message.stringValue;
}

- (void)set:(NSInteger)index to:(const FieldValue &)value {
    if (!_model || index >= (NSInteger)_rows.size()) return;
    const auto set = _rows[(size_t)index].field.set;  // the rows may be others while it runs
    [self report:set(*_editor, value)];
    [self update];  // also if nothing changed: the value may have been out of range
}

- (void)chosen:(NSPopUpButton *)sender {
    const FieldValue value{.number = (double)sender.indexOfSelectedItem};
    [self commitTyping];  // which shows the choice from before again
    [self set:sender.tag to:value];
}

- (void)toggled:(NSButton *)sender {
    const FieldValue value{.number = sender.state == NSControlStateValueOn ? 1.0 : 0.0};
    [self commitTyping];
    [self set:sender.tag to:value];
}

- (void)stepped:(NSStepper *)sender {
    _typing.reset();  // it goes on from the number before
    [self set:sender.tag to:{.number = sender.doubleValue}];
}

- (void)add:(NSButton *)sender {
    [self commitTyping];
    if (!_model) return;
    const PaletteEntry &entry = _entries[(size_t)sender.tag];
    if (entry.does == PaletteEntry::Does::PickCommand) {
        [self pickCommand:sender];
        return;
    }
    if (entry.item) {
        [self report:_editor->add(*entry.item)];
        return;
    }
    const jl::Status added = _editor->addRow();
    if (added) _editor->select(std::nullopt);  // so that what is added next goes into it
    [self report:added];
}

- (void)act:(NSButton *)sender {
    [self commitTyping];
    if (!_model) return;
    const auto item = _editor->selected();
    if (!item) {
        if (const auto row = emptyRow(_editor->now())) [self report:_editor->removeRow(*row)];
    } else if ([sender.title isEqual:@"Remove"]) {
        [self report:_editor->remove(*item)];
    } else if ([sender.title isEqual:@"Ungroup"]) {
        [self report:_editor->ungroup(*item)];
    } else {
        [self report:_editor->step(*item, [sender.title isEqual:@"Move Left"] ? -1 : 1)];
    }
}

- (void)selectUnplaced:(NSButton *)sender {
    const ItemId item = _unplaced[(size_t)sender.tag];
    [self commitTyping];
    if (_model) _editor->select(item);
}

- (void)undo:(id)sender {
    [self commitTyping];
    if (_model) _editor->undo();
}

- (void)revert:(id)sender {
    [self commitTyping];
    if (_model) _editor->revert();
}

- (void)done:(id)sender {
    [self commitTyping];
    if (_onDone) _onDone();
}

// Before foobar2000's Edit menu. In a text field it is the text's.
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    if (_model && ![self.window.firstResponder isKindOfClass:NSText.class] && PlaybackControlsUndoByKey(event, *_editor)) return YES;
    return [super performKeyEquivalent:event];
}

#pragma mark - Pickers

- (void)open:(PlaybackControlsPicker *)picker at:(NSView *)view {
    [self closePicker];
    NSViewController *controller = [[NSViewController alloc] initWithNibName:nil bundle:nil];
    controller.view = picker;
    _pickedFor = _editor->selected();
    _picker = [[NSPopover alloc] init];
    _picker.behavior = NSPopoverBehaviorTransient;
    _picker.contentViewController = controller;
    _picker.contentSize = picker.fittingSize;
    [_picker showRelativeToRect:view.bounds ofView:view preferredEdge:NSRectEdgeMaxY];
    [picker.window makeKeyWindow];
    [picker.window makeFirstResponder:picker.firstField];
}

- (void)closePicker {
    [std::exchange(_picker, nil) close];
}

- (void)pickCommand:(NSButton *)sender {
    __weak PlaybackControlsPaletteView *weakSelf = self;
    [self open:[[PlaybackControlsCommandPicker alloc] initWithCommands:_model->menuCommands() onChosen:^(const CommandEntry &command) {
        [weakSelf addCommand:command];
    }] at:sender];
}

- (void)addCommand:(const CommandEntry &)command {
    [self closePicker];
    if (_model) [self report:_editor->add(itemFor(command))];
}

- (void)pickSymbol:(NSButton *)sender {
    const NSInteger index = sender.tag;
    [self commitTyping];
    if (!_model || index >= (NSInteger)_rows.size()) return;
    __weak PlaybackControlsPaletteView *weakSelf = self;
    [self open:[[PlaybackControlsSymbolPicker alloc] initWithSymbol:_rows[(size_t)index].field.value.text onChosen:^(const std::string &symbol) {
        PlaybackControlsPaletteView *view = weakSelf;
        [view closePicker];
        [view set:index to:{.text = symbol}];
    }] at:sender];
}

#pragma mark - Typing

- (void)controlTextDidChange:(NSNotification *)notification {
    const std::size_t index = (size_t)((NSView *)notification.object).tag;
    if (index >= _rows.size()) return;
    _typing = index;
    _typedFor = _editor->selected();
    _typedIn = _editor->now();
    [self showHint:_rows[index]];
}

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    [self commitTyping];
}

- (void)commitTyping {
    if (!_typing || !_model) return;
    const FieldRow &row = _rows[*std::exchange(_typing, std::nullopt)];
    NSString *text = ((NSTextField *)row.control).stringValue;
    if (row.field.kind == Field::Kind::Number) {
        NSScanner *scanner = [NSScanner localizedScannerWithString:text];
        double number = 0;
        if ([scanner scanDouble:&number] && scanner.atEnd) [self set:row.control.tag to:{.number = number}];
        else [self showRow:row];
    } else if ([self errorIn:row].empty()) {
        [self set:row.control.tag to:{.text = jl::str(text)}];
    }
}

@end
