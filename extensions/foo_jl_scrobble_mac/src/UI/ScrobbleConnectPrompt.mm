//
//  ScrobbleConnectPrompt.mm
//  foo_jl_scrobble_mac
//

#import "ScrobbleConnectPrompt.h"

#include "MacPrompts.h"

using jl::scrobble::ConnectAnswer;
using jl::scrobble::ConnectForm;

/// What the help button calls
@interface ScrobbleConnectHelp : NSObject
@property (nonatomic, copy) NSString *address;
- (void)open:(nullable id)sender;
@end

@implementation ScrobbleConnectHelp
- (void)open:(id)sender {
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:self.address]];
}
@end

static NSTextField *addField(const ConnectForm::Field &field, NSStackView *form) {
    NSTextField *caption = [NSTextField labelWithString:jl::ns(field.label)];
    caption.font = [NSFont systemFontOfSize:ConnectForm::kFontSize];
    [form addArrangedSubview:caption];

    NSTextField *input = field.hidden ? [[NSSecureTextField alloc] init] : [[NSTextField alloc] init];
    input.stringValue = jl::ns(field.value);
    if (!field.placeholder.empty()) input.placeholderString = jl::ns(field.placeholder);
    [input.widthAnchor constraintEqualToConstant:ConnectForm::kWidth].active = YES;
    [form addArrangedSubview:input];
    [form setCustomSpacing:ConnectForm::kFieldGap afterView:input];
    return input;
}

static ConnectAnswer ask(const ConnectForm &form) {
    jl::Prompt prompt;
    prompt.title = form.title;
    prompt.message = form.message;
    prompt.buttons = form.buttons;
    prompt.cancel = 1;
    prompt.warning = true;      // NSAlert's own style, which every alert of this component has
    NSAlert *alert = jl::alertFor(prompt);

    NSStackView *stack = [[NSStackView alloc] init];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = ConnectForm::kSpacing;
    NSMutableArray<NSTextField *> *inputs = [NSMutableArray array];
    for (const ConnectForm::Field &field : form.fields) [inputs addObject:addField(field, stack)];

    ScrobbleConnectHelp *help = [[ScrobbleConnectHelp alloc] init];
    if (!form.helpUrl.empty()) {
        help.address = jl::ns(form.helpUrl);
        NSButton *button = [NSButton buttonWithTitle:jl::ns(form.helpTitle) target:help action:@selector(open:)];
        button.controlSize = NSControlSizeSmall;
        button.font = [NSFont systemFontOfSize:ConnectForm::kFontSize];
        [stack addArrangedSubview:button];
    }

    if (stack.arrangedSubviews.count > 0) {
        // The alert sizes itself by the frame, which a stack view doesn't keep
        NSView *accessory = [[NSView alloc] init];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [accessory addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:accessory.topAnchor],
            [stack.leadingAnchor constraintEqualToAnchor:accessory.leadingAnchor],
        ]];
        accessory.frame = NSMakeRect(0, 0, ConnectForm::kWidth, ceil(stack.fittingSize.height));
        alert.accessoryView = accessory;
    }
    [alert layout];
    alert.window.initialFirstResponder = inputs.firstObject;

    ConnectAnswer answer;
    answer.button = jl::answerOf(prompt, [alert runModal]);
    for (NSTextField *input in inputs) answer.values.push_back(jl::str(input.stringValue));
    return answer;
}

jl::scrobble::AskConnect ScrobbleAskConnect() {
    return [](ConnectForm form, std::function<void(const ConnectAnswer &)> onMain) {
        // Not through the main queue: the dialog would hold it, and with it all replies
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{ @autoreleasepool { onMain(ask(form)); } });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    };
}
