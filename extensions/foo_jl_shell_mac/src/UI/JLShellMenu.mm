//
//  JLShellMenu.mm
//  foo_jl_shell
//

#import "JLShellMenu.h"

#include "Bridge.h"

static id<JLShellMenuProvider> JLShellMenuProviderFor(NSResponder* responder) {
    // Bounded: a responder chain is short, and a misbuilt one must not hang.
    NSInteger steps = 0;
    for (NSResponder* r = responder; r && steps < 64; r = r.nextResponder, ++steps) {
        if ([r conformsToProtocol:@protocol(JLShellMenuProvider)]) return (id<JLShellMenuProvider>)r;
    }
    return nil;
}

NSMenu* JLShellMenuFor(NSResponder* responder) {
    return [JLShellMenuProviderFor(responder) shellMenu];
}

NSMenu* JLShellPaneMenuFor(NSResponder* responder) {
    id<JLShellMenuProvider> provider = JLShellMenuProviderFor(responder);
    return [provider respondsToSelector:@selector(paneMenu)] ? [provider paneMenu] : nil;
}

void JLShellFillMenu(NSMenu* menu, const std::vector<jl::MenuItem>& items, std::function<void(int id)> chosen) {
    menu.autoenablesItems = NO;  // a disabled item has a target too
    [menu removeAllItems];
    NSMenu* made = jl::menu(items, std::move(chosen));
    for (NSMenuItem* item in [made.itemArray copy]) {
        [made removeItem:item];
        [menu addItem:item];
    }
}
