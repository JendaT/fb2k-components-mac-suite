#import <Cocoa/Cocoa.h>
#include "EffectConfigView.h"
#include "Bridge.h"
#include "effects_dsp/fb2k/EffectSettingsPreset.h"

using namespace jl::effects_dsp;
using Layout = EffectPopupLayout;

// One row of EffectSchema. The slider and the field report to the controller, tagged with the row's number.
@interface EffectConfigRow : NSView
@property (nonatomic, strong) NSPopUpButton *popup;   // a choice, or
@property (nonatomic, strong) NSSlider *slider;       // a slider and its field
@property (nonatomic, strong) NSTextField *field;
@end

@implementation EffectConfigRow
@end

@interface EffectConfigViewController : NSViewController {
@public
    const EffectSchema *_schema;
    dsp_preset_edit_callback_v2::ptr _callback;
@private
    std::optional<EffectSettings> _settings;
    NSStackView *_stack;
    NSMutableArray<EffectConfigRow *> *_rows;
}
@end

@implementation EffectConfigViewController

- (void)loadView {
    NSView *container = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, Layout::width, 100)];

    _stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    _stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    _stack.alignment = NSLayoutAttributeLeading;
    _stack.spacing = Layout::rowGap;
    _stack.edgeInsets = NSEdgeInsetsMake(Layout::padding, Layout::padding, Layout::padding, Layout::padding);
    [container addSubview:_stack];

    [NSLayoutConstraint activateConstraints:@[
        [_stack.topAnchor constraintEqualToAnchor:container.topAnchor],
        [_stack.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [_stack.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [_stack.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
    ]];

    self.view = container;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    dsp_preset_impl preset;
    _callback->get_preset(preset);
    __weak EffectConfigViewController *weakSelf = self;   // which owns the settings
    _settings.emplace(openSettings(*_schema, preset, [callback = _callback](const dsp_preset& changed) { callback->set_preset(changed); },
        [weakSelf](std::size_t row) { [weakSelf showRow:row]; }));

    _rows = [NSMutableArray array];
    for (std::size_t i = 0; i < _schema->rows.size(); ++i) {
        EffectConfigRow *row = [self makeRow:i];
        [_rows addObject:row];
        [_stack addArrangedSubview:row];
        [row.widthAnchor constraintEqualToAnchor:_stack.widthAnchor constant:-(Layout::padding * 2)].active = YES;
        if (row.slider) {
            row.slider.floatValue = _settings->value(i);
            [self showText:i];
        }
    }
    [self updateDimming];
}

- (EffectConfigRow *)makeRow:(std::size_t)index {
    const EffectRow& r = _schema->rows[index];
    EffectConfigRow *row = [[EffectConfigRow alloc] initWithFrame:NSZeroRect];
    row.translatesAutoresizingMaskIntoConstraints = NO;

    NSTextField *label = [NSTextField labelWithString:jl::ns(r.label)];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [NSFont systemFontOfSize:Layout::labelFont];
    label.alignment = NSTextAlignmentRight;
    [row addSubview:label];
    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintEqualToConstant:r.choices.empty() ? Layout::sliderRow : Layout::choiceRow],
        [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [label.widthAnchor constraintEqualToConstant:Layout::labelWidth],
    ]];

    if (!r.choices.empty()) {
        NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
        popup.translatesAutoresizingMaskIntoConstraints = NO;
        popup.font = [NSFont systemFontOfSize:Layout::choiceFont];
        for (const char *choice : r.choices) [popup addItemWithTitle:jl::ns(choice)];
        [popup selectItemAtIndex:_settings->choice(index)];
        popup.tag = static_cast<NSInteger>(index);
        popup.target = self;
        popup.action = @selector(choiceChanged:);
        [row addSubview:popup];
        [NSLayoutConstraint activateConstraints:@[
            [popup.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:Layout::gap],
            [popup.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
            [popup.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        ]];
        row.popup = popup;
        return row;
    }

    NSSlider *slider = [NSSlider sliderWithValue:r.low minValue:r.low maxValue:r.high target:self action:@selector(sliderChanged:)];
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    slider.continuous = YES;
    slider.tag = static_cast<NSInteger>(index);
    [row addSubview:slider];

    NSTextField *field = [[NSTextField alloc] initWithFrame:NSZeroRect];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.font = [NSFont monospacedDigitSystemFontOfSize:Layout::fieldFont weight:NSFontWeightRegular];
    field.alignment = NSTextAlignmentCenter;
    field.editable = YES;
    field.bordered = YES;
    field.bezeled = YES;
    field.bezelStyle = NSTextFieldSquareBezel;
    field.tag = static_cast<NSInteger>(index);
    field.target = self;
    field.action = @selector(fieldChanged:);
    [row addSubview:field];

    [NSLayoutConstraint activateConstraints:@[
        [slider.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:Layout::gap],
        [slider.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [field.leadingAnchor constraintEqualToAnchor:slider.trailingAnchor constant:Layout::gap],
        [field.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [field.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [field.widthAnchor constraintEqualToConstant:Layout::fieldWidth],
    ]];
    row.slider = slider;
    row.field = field;
    return row;
}

- (void)showText:(std::size_t)index {
    _rows[index].field.stringValue = jl::ns(_settings->text(index));
}

- (void)updateDimming {
    for (std::size_t i = 0; i < _rows.count; ++i) _rows[i].alphaValue = _settings->relevant(i) ? 1.0 : Layout::dimmed;
}

- (void)showRow:(std::size_t)index {
    EffectConfigRow *row = _rows[index];
    if (row.popup) {
        [self updateDimming];
        return;
    }
    const float value = _settings->value(index);
    if (row.slider.floatValue != value) row.slider.floatValue = value;   // not while it is being dragged
    [self showText:index];
}

- (void)choiceChanged:(NSPopUpButton *)sender {
    _settings->choose(static_cast<std::size_t>(sender.tag), static_cast<int>(sender.indexOfSelectedItem));
}

- (void)sliderChanged:(NSSlider *)sender {
    _settings->drag(static_cast<std::size_t>(sender.tag), sender.floatValue);
}

- (void)fieldChanged:(NSTextField *)sender {
    _settings->type(static_cast<std::size_t>(sender.tag), jl::str(sender.stringValue));
}

@end

JL_COMPONENT_BEGIN(effects_dsp)

service_ptr showEffectSettings(const EffectSchema& schema, dsp_preset_edit_callback_v2::ptr callback) {
    EffectConfigViewController *controller = [EffectConfigViewController new];
    controller->_schema = &schema;
    controller->_callback = callback;
    return fb2k::wrapNSObject(controller);
}

JL_COMPONENT_END
