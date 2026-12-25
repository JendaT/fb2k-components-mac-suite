//
//  BiographyPreferences.mm
//  foo_jl_biography_mac
//

#import "BiographyPreferences.h"
#import "../Core/ArtistImageCache.h"
#import "../Core/BiographyServices.h"
#include "../Integration/ComponentInfo.h"
#import "../../../../shared/PreferencesCommon.h"
#import "Bridge.h"
#include "Services.h"
#include "biography/BiographySettings.h"

using namespace jl::biography;
using jl::SettingRow;
using Kind = jl::SettingRow::Kind;

static const CGFloat kWidth = 460, kTop = 20, kControlLeft = 140, kColumnWidth = 102, kGap = 8;

@interface BiographyFlippedView : NSView
@end
@implementation BiographyFlippedView
- (BOOL)isFlipped { return YES; }
@end

namespace {
struct ShownRow {
    SettingRow row;
    NSControl *control = nil;                                      // nil for a heading or a text
};
}

@implementation BiographyPreferences {
    std::vector<ShownRow> _rows;                                   // a control's tag is its index here
    std::shared_ptr<jl::Prompts> _prompts;
    NSTextField *_used;
}

- (instancetype)init {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        __weak typeof(self) weakSelf = self;
        _prompts = jl::makePrompts({.place = jl::PromptOptions::Place::Sheet, .window = [weakSelf] {
            return weakSelf.viewLoaded ? (__bridge void *)weakSelf.view.window : nullptr;
        }});
    }
    return self;
}

- (NSString *)preferencesTitle {
    return @JL_PREFERENCES_TITLE;
}

- (void)setPrompts:(std::shared_ptr<jl::Prompts>)prompts {
    _prompts = std::move(prompts);
}

- (void)loadView {
    self.view = [[BiographyFlippedView alloc] initWithFrame:NSMakeRect(0, 0, kWidth, 0)];
    [self buildUI];
}

- (void)viewWillAppear {
    [super viewWillAppear];
    [self showValues];
    [self showUsed];
}

#pragma mark - Building the page

- (void)buildUI {
    CGFloat y = kTop;
    NSTextField *title = JLCreatePreferencesTitle(self.preferencesTitle);
    [self add:title at:NSMakePoint(JLPrefsLeftMargin, y)];
    JLAddPreferencesInfoButton(self.view, title, self, @selector(showComponentInfo:));
    y += 30;

    __weak typeof(self) weakSelf = self;
    std::vector<SettingRow> rows = preferencesRows({
        .clearSaved = [weakSelf] { [weakSelf clearSaved]; },
        .forgetCorrections = [weakSelf] { [weakSelf forgetCorrections]; },
    });
    int column = 0;
    for (std::size_t i = 0; i < rows.size(); ++i) {
        const BOOL goesOn = i + 1 < rows.size() && rows[i + 1].sameLine;
        const CGFloat height = [self addRow:rows[i] at:y column:column labelsLine:goesOn];
        // A label has the first switch in the column where a line's first control is.
        column = goesOn ? (rows[i].kind == Kind::Note ? 0 : column + 1) : 0;
        if (!goesOn) y += height;
    }
    [self.view setFrameSize:NSMakeSize(kWidth, y + kTop)];
    [self showValues];
}

/// Gives the height of its line.
- (CGFloat)addRow:(const SettingRow &)row at:(CGFloat)y column:(int)column labelsLine:(BOOL)labelsLine {
    NSString *label = jl::ns(row.label);
    NSControl *control = nil;
    CGFloat height = JLPrefsRowHeight;
    const CGFloat left = kControlLeft + column * kColumnWidth;
    switch (row.kind) {
        case Kind::Heading:
            y += kGap;
            [self add:JLCreateSectionHeader(label) at:NSMakePoint(JLPrefsLeftMargin, y)];
            height = 22 + kGap;
            break;
        case Kind::Note:
            if (labelsLine) {
                [self addLabel:label at:y];
            } else if (row.id == kRowUsed) {
                _used = JLCreateHelperText(@" ");
                _used.frame = NSMakeRect(kControlLeft, y, kWidth - kControlLeft - JLPrefsLeftMargin, 14);
                [self.view addSubview:_used];
            } else {
                NSTextField *text = [NSTextField wrappingLabelWithString:label];
                text.font = [NSFont systemFontOfSize:10];
                text.textColor = NSColor.tertiaryLabelColor;
                text.selectable = NO;
                const CGFloat width = kWidth - 2 * JLPrefsLeftMargin - JLPrefsIndent;
                text.frame = NSMakeRect(JLPrefsLeftMargin + JLPrefsIndent, y + 2, width, ceil([text.cell cellSizeForBounds:NSMakeRect(0, 0, width, CGFLOAT_MAX)].height));
                [self.view addSubview:text];
                height = text.frame.size.height + kGap;
            }
            break;
        case Kind::Toggle:
            control = [NSButton checkboxWithTitle:label target:nil action:nil];
            control.controlSize = NSControlSizeSmall;
            control.font = [NSFont systemFontOfSize:11];
            [self add:control at:NSMakePoint(left, y + 2)];
            break;
        case Kind::Choice: {
            [self addLabel:label at:y];
            NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(kControlLeft - 3, y - 2, 206, 25)];
            for (const auto &[number, name] : row.choices) {
                [popup addItemWithTitle:jl::ns(name)];
                popup.lastItem.tag = static_cast<NSInteger>(number);
            }
            [self.view addSubview:popup];
            control = popup;
            height = 28;
            break;
        }
        case Kind::Button:
            control = [NSButton buttonWithTitle:label target:nil action:nil];
            [self add:control at:NSMakePoint(kControlLeft - 3, y)];
            height = 32;
            break;
        default:
            break;
    }
    if (control) {
        if (!row.help.empty()) control.toolTip = jl::ns(row.help);
        const std::string &spoken = row.spokenName.empty() ? row.label : row.spokenName;
        control.accessibilityLabel = jl::ns(spoken);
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
    [self.view addSubview:control];
}

- (void)addLabel:(NSString *)text at:(CGFloat)y {
    [self add:JLCreateLabel(text) at:NSMakePoint(JLPrefsLeftMargin + JLPrefsIndent, y + 3)];
}

#pragma mark - Values

- (void)showValues {
    for (const ShownRow &shown : _rows) {
        if (!shown.control) continue;
        const double value = jl::settingValue(shown.row, settings());
        if (shown.row.kind == Kind::Toggle) static_cast<NSButton *>(shown.control).state = value != 0 ? NSControlStateValueOn : NSControlStateValueOff;
        else if (shown.row.kind == Kind::Choice) [static_cast<NSPopUpButton *>(shown.control) selectItemWithTag:static_cast<NSInteger>(value)];
    }
    [self updateEnabled];
}

- (void)updateEnabled {
    for (const ShownRow &shown : _rows) if (shown.control) shown.control.enabled = !shown.row.enabled || shown.row.enabled(settings());
}

- (void)controlChanged:(NSControl *)sender {
    const SettingRow row = _rows[static_cast<std::size_t>(sender.tag)].row;
    if (row.kind == Kind::Button) {
        _prompts->ask(questionBefore(row), [row](int button) { if (button == 0) jl::changeSetting(row, settings(), 1); });
        return;
    }
    const double value = row.kind == Kind::Toggle ? static_cast<NSButton *>(sender).state == NSControlStateValueOn
                                                  : static_cast<double>(static_cast<NSPopUpButton *>(sender).selectedTag);
    jl::changeSetting(row, settings(), value);
    [self updateEnabled];
    settingsChanged().notify({(__bridge const void *)self, {row.key}});
}

#pragma mark - Saved data

/// Work on the disk, then the size that is left.
- (void)onDisk:(jl::Task)work {
    __weak typeof(self) weakSelf = self;
    jl::Executor *executor = services().executor.get();
    executor->post(jl::Priority::UserInitiated, [weakSelf, executor, work = std::move(work), store = artistStore(), pictures = ArtistImageCache.shared] {
        if (work) work();
        const std::string text = usedText(store->bytes() + pictures.bytesOnDisk);
        executor->postMain([weakSelf, text] {
            typeof(self) strongSelf = weakSelf;
            if (strongSelf) strongSelf->_used.stringValue = jl::ns(text);
        });
    });
}

- (void)showUsed {
    [self onDisk:nullptr];
}

- (void)clearSaved {
    [ArtistImageCache.shared clear];
    [self onDisk:[store = artistStore()] { store->clear(); }];
}

- (void)forgetCorrections {
    (void)artistChoices()->forgetAll();
    [self updateEnabled];
    settingsChanged().notify({(__bridge const void *)self, {kKeyChoices}});
}

- (void)showComponentInfo:(NSButton *)sender {
    JLShowComponentInfo(sender, JLComponentInfoRows());
}

@end
