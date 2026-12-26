//
//  TidalMenuActions.mm
//  foo_jl_tidal_mac
//

#include "tidal/fb2k/TidalMenuActions.h"
#import <AppKit/AppKit.h>
#import "../../../../shared/mac/Bridge.h"
#import "../Services/TidalAuthService.h"
#import "../UI/TidalSyncRunner.h"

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

bool canStartSync() {
    @autoreleasepool {
        return [[JLTidalAuthService shared] hasSession] && ![JLTidalSyncRunner shared].running;
    }
}

std::optional<std::string> startSync(SyncDirection direction) {
    @autoreleasepool {
        return jl::optStr([[JLTidalSyncRunner shared]
            startDirection:direction == SyncDirection::Push ? JLTidalSyncDirectionPush : JLTidalSyncDirectionPull
                    origin:nil]);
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

JL_COMPONENT_END
