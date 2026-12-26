//
//  PlaybackControlsDialogs.mm
//  foo_jl_playback_controls_ext
//
//  What both a panel and the preferences page ask
//

#import "PlaybackControlsDialogs.h"
#include "Bridge.h"
#include "playback_controls/ArrangementMenu.h"

using namespace jl::playback_controls;

void PlaybackControlsAskName(NSWindow *window, NSString *title, NSString *information, NSString *button, NSString *name,
                             void (^named)(NSString *)) {
    if (!window) return;
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = information;
    [alert addButtonWithTitle:button];
    [alert addButtonWithTitle:@"Cancel"];
    NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 230, 22)];
    field.stringValue = name;
    field.accessibilityLabel = @"Name";
    alert.accessoryView = field;
    alert.window.initialFirstResponder = field;
    [alert beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        if (response == NSAlertFirstButtonReturn) named(field.stringValue);
    }];
}

void PlaybackControlsOfferLine(jl::Prompts &prompts, const std::string &line) {
    prompts.ask(separatePrompt(line), [line](int button) {
        if (button != kCopyLine) return;
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:jl::ns(line) forType:NSPasteboardTypeString];
    });
}
