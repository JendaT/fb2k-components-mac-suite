//
//  TidalMenuActions.mm
//  foo_jl_tidal_mac
//

#include "tidal/fb2k/TidalMenuActions.h"
#import <AppKit/AppKit.h>
#import "../../../../shared/mac/Bridge.h"

using jl::ns;
using jl::str;

/// Says what the panel's box means for the selected tracks.
@interface JLTidalFlatToggle : NSObject
@property (nonatomic, weak) NSOpenPanel *panel;
@property (nonatomic) NSUInteger trackCount;
@end

@implementation JLTidalFlatToggle
- (void)update:(NSButton *)box {
    self.panel.message = ns(jl::tidal::pickFolderMessage(self.trackCount, box.state == NSControlStateValueOn));
}
@end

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

FolderPick pickSaveFolder(std::size_t count, bool isFlat, const std::string &start) {
    @autoreleasepool {
        NSOpenPanel *panel = [NSOpenPanel openPanel];
        panel.canChooseFiles = NO;
        panel.canChooseDirectories = YES;
        panel.canCreateDirectories = YES;
        panel.allowsMultipleSelection = NO;
        panel.prompt = @(kPickFolderButton);

        JLTidalFlatToggle *toggle = [[JLTidalFlatToggle alloc] init];
        toggle.panel = panel;
        toggle.trackCount = count;
        NSButton *flatBox = [NSButton checkboxWithTitle:@(kPickFolderFlat) target:toggle action:@selector(update:)];
        flatBox.state = isFlat ? NSControlStateValueOn : NSControlStateValueOff;
        [flatBox sizeToFit];
        NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(flatBox.frame) + 40,
                                                                     NSHeight(flatBox.frame) + 16)];
        [flatBox setFrameOrigin:NSMakePoint(20, 8)];
        [accessory addSubview:flatBox];
        panel.accessoryView = accessory;
        panel.accessoryViewDisclosed = YES;
        [toggle update:flatBox];
        if (!start.empty()) panel.directoryURL = [NSURL fileURLWithPath:ns(start) isDirectory:YES];

        const NSModalResponse response = [panel runModal];
        FolderPick pick{.isFlat = flatBox.state == NSControlStateValueOn};
        if (response == NSModalResponseOK && panel.URL.path.length > 0) pick.folder = str(panel.URL.path);
        return pick;
    }
}

GenreAnswer askForCollection(const GenreQuestion &question) {
    @autoreleasepool {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = ns(question.title);
        alert.informativeText = @(GenreQuestion::kDetails);
        [alert addButtonWithTitle:@(GenreQuestion::kSave)];
        [alert addButtonWithTitle:@(GenreQuestion::kSkip)];
        [alert addButtonWithTitle:@(GenreQuestion::kCancelRemaining)];

        NSComboBox *combo = [[NSComboBox alloc] initWithFrame:NSMakeRect(0, 0, 280, 26)];
        [combo addItemsWithObjectValues:ns(question.collections)];
        combo.completes = YES;
        if (!question.collections.empty()) combo.stringValue = ns(question.collections.front());
        alert.accessoryView = combo;
        [alert.window setInitialFirstResponder:combo];

        using Button = GenreAnswer::Button;
        switch ([alert runModal]) {
            case NSAlertFirstButtonReturn: return {Button::Save, str(combo.stringValue)};
            case NSAlertThirdButtonReturn: return {Button::CancelRemaining};
            default: return {Button::Skip};
        }
    }
}

JL_COMPONENT_END
