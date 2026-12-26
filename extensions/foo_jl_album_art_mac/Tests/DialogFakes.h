//
//  DialogFakes.h
//  foo_jl_album_art_mac
//
//  For PanelSaveTests: alerts, file panels, sheets and modal windows that never
//  appear, answered as the test has said before, and the saved choice kept in
//  memory. Each is written down with its texts.
//

#pragma once

#include "PanelFakes.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>

namespace dialogs {

using fakes::note;

inline std::string home;                                           // the test's folder, left out of what is written down
inline std::string told(NSString *text) {
    std::string s = jl::str([text stringByReplacingOccurrencesOfString:@"\n" withString:@"|"]);
    if (const size_t at = s.find(home); !home.empty() && at != std::string::npos) s.replace(at, home.size(), "~");
    return s;
}

struct Answer {
    int button = 0;                                                // from 0
    std::vector<std::string> clicks;                               // on the ticks before
    std::function<void()> meanwhile;                               // what happens while the alert is there
};
inline std::deque<Answer> answers;
inline std::deque<NSString *> places;                              // for the file panels; nil: Cancel
template <class T> T next(std::deque<T> &from) {
    if (from.empty()) printf("FAIL [%s] a dialog that the test didn't expect\n", fakes::story.back().c_str()), exit(1);
    T first = from.front();
    from.pop_front();
    return first;
}

inline NSModalResponse show(NSAlert *alert, const char *where) {
    std::string line = std::string(alert.alertStyle == NSAlertStyleInformational ? "alert" : "question") + " " + where + ": " + told(alert.messageText) + " / " + told(alert.informativeText) + " /";
    for (NSButton *button in alert.buttons) line += " [" + told(button.title) + "]";
    note(line);
    const auto write = [&] {
        for (NSButton *tick in alert.accessoryView.subviews) {
            const NSRect f = tick.frame;
            note(std::string(tick.state == NSControlStateValueOn ? "    [x] " : "    [ ] ") + told(tick.title) + (tick.enabled ? "" : " (off)") + " at " + std::to_string((int)f.origin.x) + " " +
                 std::to_string((int)f.origin.y) + ", " + std::to_string((int)f.size.width) + "x" + std::to_string((int)f.size.height));
        }
    };
    write();
    const Answer answer = next(answers);
    for (NSButton *tick in alert.accessoryView.subviews) {
        if (tick.enabled && std::ranges::count(answer.clicks, jl::str(tick.title))) tick.state = tick.state == NSControlStateValueOn ? NSControlStateValueOff : NSControlStateValueOn;
    }
    if (answer.meanwhile) answer.meanwhile();
    note("answered: " + told(alert.buttons[(NSUInteger)answer.button].title));
    return NSAlertFirstButtonReturn + answer.button;
}

inline void (^sheetEnds)(NSModalResponse);

inline void replace(Class cls, SEL selector, id block) {
    Method method = class_getInstanceMethod(cls, selector);
    // On the class itself, not where it inherits it from
    class_replaceMethod(cls, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method));
}

}  // namespace dialogs

// In place of NSSavePanel and NSOpenPanel
@interface FakeFilePanel : NSObject
@property (nonatomic) BOOL forFolder;
@property (nonatomic, copy) NSString *title, *nameFieldStringValue;
@property (nonatomic, copy) NSArray<UTType *> *allowedContentTypes;
@property (nonatomic, copy) NSURL *directoryURL, *URL;
@property (nonatomic) BOOL canChooseFiles, canChooseDirectories, canCreateDirectories, allowsMultipleSelection;
@end
@implementation FakeFilePanel
- (NSModalResponse)showAt:(const char *)where {
    std::string line = std::string(self.forFolder ? "folder panel " : "save panel ") + where + ": " + dialogs::told(self.title) + ", in " + (self.directoryURL ? dialogs::told(self.directoryURL.path) : "no folder");
    if (!self.forFolder) line += ", as " + dialogs::told(self.nameFieldStringValue) + ", " + dialogs::told(self.allowedContentTypes.firstObject.identifier);
    if (self.forFolder) line += std::string(self.canChooseFiles ? ", files" : "") + (self.canChooseDirectories ? ", folders" : "") + (self.canCreateDirectories ? ", new ones" : "");
    dialogs::note(line);
    NSString *place = dialogs::next(dialogs::places);
    self.URL = place ? [NSURL fileURLWithPath:place] : nil;
    dialogs::note("answered: " + (place ? dialogs::told(place) : "Cancel"));
    return place ? NSModalResponseOK : NSModalResponseCancel;
}
- (NSModalResponse)runModal { return [self showAt:"by itself"]; }
- (void)beginSheetModalForWindow:(NSWindow *)window completionHandler:(void (^)(NSModalResponse))ended {
    dispatch_async(dispatch_get_main_queue(), ^{ ended([self showAt:"on the window"]); });
}
@end

// Only the saved choice isn't foobar2000's own
@interface FakeDefaults : NSUserDefaults
@property (nonatomic, readonly) NSMutableDictionary<NSString *, id> *kept;
@end
@implementation FakeDefaults
- (NSMutableDictionary *)kept {
    static NSMutableDictionary *const kept = [NSMutableDictionary dictionary];
    return kept;
}
- (id)objectForKey:(NSString *)key { return [key hasPrefix:@"Artwork"] ? self.kept[key] : [super objectForKey:key]; }
- (void)setObject:(id)value forKey:(NSString *)key {
    if ([key hasPrefix:@"Artwork"]) self.kept[key] = value;
    else [super setObject:value forKey:key];
}
- (void)removeObjectForKey:(NSString *)key { [key hasPrefix:@"Artwork"] ? [self.kept removeObjectForKey:key] : [super removeObjectForKey:key]; }
- (NSInteger)integerForKey:(NSString *)key { return [[self objectForKey:key] integerValue]; }
- (BOOL)boolForKey:(NSString *)key { return [[self objectForKey:key] boolValue]; }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
- (void)setBool:(BOOL)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
@end

namespace dialogs {

inline FakeDefaults *defaults;

inline void install() {
    defaults = [[FakeDefaults alloc] initWithSuiteName:nil];
    replace(object_getClass(NSUserDefaults.class), @selector(standardUserDefaults), ^NSUserDefaults *(id) { return defaults; });

    replace(NSAlert.class, @selector(runModal), ^NSModalResponse(NSAlert *alert) { return show(alert, "by itself"); });
    replace(NSAlert.class, @selector(beginSheetModalForWindow:completionHandler:), ^(NSAlert *alert, NSWindow *, void (^ended)(NSModalResponse)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            const NSModalResponse response = show(alert, "on the window");
            if (ended) ended(response);
        });
    });
    replace(object_getClass(NSSavePanel.class), @selector(savePanel), ^id(id) { return [[FakeFilePanel alloc] init]; });
    replace(object_getClass(NSOpenPanel.class), @selector(openPanel), ^id(id) {
        FakeFilePanel *panel = [[FakeFilePanel alloc] init];
        panel.forFolder = YES;
        return panel;
    });

    replace(NSWindow.class, @selector(beginSheet:completionHandler:), ^(NSWindow *, NSWindow *sheet, void (^ended)(NSModalResponse)) {
        const NSSize size = sheet.contentView.frame.size;
        note("sheet: " + told(sheet.title) + ", " + std::to_string((int)size.width) + "x" + std::to_string((int)size.height));
        sheetEnds = ended;
    });
    replace(NSWindow.class, @selector(endSheet:), ^(NSWindow *, NSWindow *) {
        note("the sheet ends");
        if (sheetEnds) sheetEnds(NSModalResponseStop);
        sheetEnds = nil;
    });
    replace(NSWindow.class, @selector(makeKeyAndOrderFront:), ^(NSWindow *window, id) { note("window: " + told(window.title)); });
    replace(NSApplication.class, @selector(runModalForWindow:), ^NSModalResponse(NSApplication *, NSWindow *) {
        note("modal");
        return NSModalResponseStop;
    });
    replace(NSApplication.class, @selector(stopModal), ^(NSApplication *) { note("no longer modal"); });
}

}  // namespace dialogs
