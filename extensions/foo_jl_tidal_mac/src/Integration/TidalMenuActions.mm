//
//  TidalMenuActions.mm
//  foo_jl_tidal_mac
//

#include "tidal/fb2k/TidalMenuActions.h"
#import <AppKit/AppKit.h>
#import "../../../../shared/mac/Bridge.h"

using jl::ns;

static void writeToPasteboard(NSString *text) {
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:text forType:NSPasteboardTypeString];
}

JL_COMPONENT_BEGIN(tidal)

void copyTextToClipboard(const std::string &text) {
    @autoreleasepool {
        NSString *copy = ns(text);
        // Menu commands arrive on the main thread; the hop is a guard,
        // NSPasteboard is not safe to touch from anywhere else.
        if ([NSThread isMainThread]) {
            writeToPasteboard(copy);
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{ writeToPasteboard(copy); });
        }
    }
}

void showMessage(std::string_view title, const std::string &text) {
    @autoreleasepool {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = ns(title);
        alert.informativeText = ns(text);
        alert.alertStyle = NSAlertStyleInformational;
        [alert addButtonWithTitle:@"OK"];
        [alert runModal];
    }
}

bool confirmSync(std::string_view title, const std::string &text) {
    @autoreleasepool {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = ns(title);
        alert.informativeText = ns(text);
        [alert addButtonWithTitle:@"Apply"];
        [alert addButtonWithTitle:@"Cancel"];
        alert.alertStyle = NSAlertStyleInformational;
        return [alert runModal] == NSAlertFirstButtonReturn;
    }
}

JL_COMPONENT_END
