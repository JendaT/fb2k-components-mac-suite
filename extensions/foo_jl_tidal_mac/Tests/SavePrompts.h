//
//  SavePrompts.h
//  foo_jl_tidal_mac
//
//  The saver's alert and its folder panel, without a window: the scenario of
//  core/tidal/fb2k/tests/SaveScenarios.h answers.
//

#pragma once

#import <AppKit/AppKit.h>
#include "tidal/fb2k/tests/SaveScenarios.h"
#include "../../../shared/mac/Bridge.h"
#include <objc/runtime.h>

@interface SavePanel : NSObject
@property (nonatomic) BOOL canChooseFiles, canChooseDirectories, canCreateDirectories, allowsMultipleSelection, accessoryViewDisclosed;
@property (nonatomic, copy) NSString *prompt, *message;
@property (nonatomic, copy) NSURL *directoryURL, *URL;
@property (nonatomic, strong) NSView *accessoryView;
@end

@implementation SavePanel
- (NSModalResponse)runModal {
    using namespace jl::tidal::saving;
    if (self.canChooseFiles || !self.canChooseDirectories || !self.canCreateDirectories || self.allowsMultipleSelection || !self.accessoryViewDisclosed) {
        note("!! another kind of panel");
    }
    NSButton *box = nil;
    for (NSView *view in self.accessoryView.subviews) {
        if ([view isKindOfClass:NSButton.class]) box = (NSButton *)view;
    }
    const auto click = [&] {
        box.state = box.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
        id const target = box.target;
        ((void (*)(id, SEL, id))[target methodForSelector:box.action])(target, box.action, box);
        return jl::str(self.message);
    };
    const auto picked = pick(jl::str(self.message), jl::str(self.prompt), jl::str(box.title), box.state == NSControlStateValueOn,
                             jl::str(self.directoryURL.path), click);
    if (!picked) return NSModalResponseCancel;
    self.URL = [NSURL fileURLWithPath:jl::ns(*picked) isDirectory:YES];
    return NSModalResponseOK;
}
@end

static NSModalResponse answerAlert(NSAlert *alert) {
    using namespace jl::tidal::saving;
    if (!executor()->onMain()) note("!! asked off the main thread");
    NSComboBox *const box = (NSComboBox *)alert.accessoryView;
    const Answered answer = ask(jl::str(alert.messageText), jl::str(alert.informativeText), jl::strs([alert.buttons valueForKey:@"title"]),
                                jl::strs(box.objectValues), jl::str(box.stringValue));
    if (answer.value) box.stringValue = jl::ns(*answer.value);
    return NSAlertFirstButtonReturn + answer.button;
}

static void replaceSavePrompts() {
    method_setImplementation(class_getInstanceMethod(NSAlert.class, @selector(runModal)), imp_implementationWithBlock(^(NSAlert *alert) { return answerAlert(alert); }));
    method_setImplementation(class_getClassMethod(NSOpenPanel.class, @selector(openPanel)), imp_implementationWithBlock(^(id) { return [[SavePanel alloc] init]; }));
}
