//
//  JLShellMenu.mm
//  foo_jl_shell
//

#import "JLShellMenu.h"

NSMenu* JLShellMenuFor(NSResponder* responder) {
    // Bounded: a responder chain is short, and a misbuilt one must not hang.
    NSInteger steps = 0;
    for (NSResponder* r = responder; r && steps < 64; r = r.nextResponder, ++steps) {
        if ([r conformsToProtocol:@protocol(JLShellMenuProvider)]) return [(id<JLShellMenuProvider>)r shellMenu];
    }
    return nil;
}
