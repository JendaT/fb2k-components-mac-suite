#include "MacPrompts.h"
#include <algorithm>
JL_BEGIN
namespace {
void present(NSAlert* alert, NSWindow* window, std::function<void(NSModalResponse)> ended) {
    if (window) [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse r) { ended(r); }];
    else ended([alert runModal]);
}

class MacPrompts final : public Prompts {
public:
    MacPrompts(PromptOptions options, AlertPresenter presenter) : shared_(std::make_shared<const Shared>(std::move(options), std::move(presenter))) {}
    // Any thread. The answer comes on the main thread, once, and never before ask has returned.
    void ask(Prompt p, std::function<void(int button)> onMain) override {
        // Not through the main queue: a modal alert would hold it, and all that is posted there, until it is answered.
        const auto shared = shared_;
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{ @autoreleasepool { show(*shared, p, onMain); } });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }
private:
    struct Shared {
        Shared(PromptOptions o, AlertPresenter p) : options(std::move(o)), presenter(std::move(p)) {}
        const PromptOptions options;
        const AlertPresenter presenter;
    };
    static NSWindow* window(const PromptOptions& o) {
        if (o.place == PromptOptions::Place::Modal) return nil;
        NSWindow* w = o.window ? (__bridge NSWindow*)o.window() : NSApp.mainWindow ?: NSApp.keyWindow;
        return w.visible ? w : nil;                                // a sheet on a hidden window would never be seen
    }
    static void show(const Shared& s, const Prompt& p, const std::function<void(int)>& onMain) {
        NSWindow* on = window(s.options);
        if (!on && s.options.place == PromptOptions::Place::Sheet) {
            if (onMain) onMain(p.cancel);
            return;
        }
        [NSApplication sharedApplication];
        s.presenter(alertFor(p), on, [p, onMain](NSModalResponse r) { if (onMain) onMain(answerOf(p, r)); });
    }
    const std::shared_ptr<const Shared> shared_;
};
}

NSAlert* alertFor(const Prompt& p) {
    NSAlert* alert = [NSAlert new];
    alert.alertStyle = p.warning ? NSAlertStyleWarning : NSAlertStyleInformational;
    alert.messageText = ns(std::string_view(p.title));
    alert.informativeText = ns(std::string_view(p.message));
    if (p.buttons.empty()) [alert addButtonWithTitle:@"OK"];
    for (std::size_t i = 0; i < p.buttons.size(); ++i) {
        NSButton* b = [alert addButtonWithTitle:ns(std::string_view(p.buttons[i]))];
        // NSAlert gives Escape only to a button that is called Cancel. The first one keeps Return.
        if (i > 0 && std::cmp_equal(i, p.cancel)) b.keyEquivalent = @"\e";
    }
    return alert;
}
int answerOf(const Prompt& p, NSModalResponse response) {
    const NSInteger button = response - NSAlertFirstButtonReturn, count = std::max<NSInteger>(static_cast<NSInteger>(p.buttons.size()), 1);
    return button >= 0 && button < count ? static_cast<int>(button) : p.cancel;
}
std::shared_ptr<Prompts> makePrompts(PromptOptions options, AlertPresenter presenter) { return std::make_shared<MacPrompts>(std::move(options), std::move(presenter)); }
std::shared_ptr<Prompts> makePrompts(PromptOptions options) { return makePrompts(std::move(options), present); }
JL_END
