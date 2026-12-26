// The preferences page itself, used through its controls: what it shows and what it stores.
#import <Cocoa/Cocoa.h>
#include <objc/runtime.h>
#include "../src/UI/CloudPreferencesController.h"
#include "cloud_streamer/fb2k/CloudHost.h"
#include "cloud_streamer/tests/FakeCloud.h"
#include "common/tests/Check.h"

using namespace jl::cloud_streamer;

static FakeCloud* world = nullptr;
JL_COMPONENT_BEGIN(cloud_streamer)
CloudStreamer& cloud() { return world->cloud; }
JL_COMPONENT_END
extern "C" __attribute__((visibility("hidden"))) void JLSuiteAddButton(NSView*, NSButton*) {}
extern "C" __attribute__((visibility("hidden"))) NSButton* JLSuiteGuideButton(NSButton*) { return [[NSButton alloc] init]; }

static std::vector<std::string> alerts;
@implementation NSAlert (Tests)
- (NSModalResponse)jl_noteModal {
    alerts.push_back(std::string(self.messageText.UTF8String) + " | " + self.informativeText.UTF8String + " | " + self.buttons.firstObject.title.UTF8String);
    CHECK(self.alertStyle == NSAlertStyleInformational && self.buttons.count == 1);
    return NSAlertFirstButtonReturn;
}
@end

// Stands in for the system's file picker, which runs in a process of its own.
@interface JLPicker : NSObject
@property BOOL canChooseFiles, canChooseDirectories, allowsMultipleSelection;
@property (copy) NSURL *directoryURL, *URL;
@property (copy) NSString* message;
@property (copy) void (^ended)(NSModalResponse);
@end
@implementation JLPicker
- (void)beginSheetModalForWindow:(NSWindow*)window completionHandler:(void (^)(NSModalResponse))handler { self.ended = handler; }
@end
static JLPicker* picker = nil;
@implementation NSOpenPanel (Tests)
+ (id)jl_openPanel { return picker = [JLPicker new]; }
@end

namespace {
using Texts = std::vector<std::string>;
std::string text(NSString* s) { return s.UTF8String ?: "(nil)"; }

template <class T> void collect(NSView* from, Class kind, std::vector<T*>& into) {
    for (NSView* v in from.subviews) {
        if ([v isKindOfClass:kind]) into.push_back((T*)v);
        collect(v, kind, into);
    }
}

struct Page {
    CloudPreferencesController* controller;
    std::vector<NSTextField*> labels;                              // all texts that can't be edited
    NSTextField* path = nil;
    std::vector<NSPopUpButton*> popups;
    std::vector<NSButton*> buttons;

    explicit Page(const std::function<void()>& before = [] {}) {
        [NSApplication sharedApplication];
        world = new FakeCloud;                                     // the last one may still be in use on another thread
        before();
        controller = [[CloudPreferencesController alloc] init];
        std::vector<NSTextField*> fields;
        collect(controller.view, NSTextField.class, fields);
        for (NSTextField* f : fields) { if (f.editable) path = f; else labels.push_back(f); }
        collect(controller.view, NSPopUpButton.class, popups);
        std::vector<NSButton*> all;
        collect(controller.view, NSButton.class, all);
        for (NSButton* b : all) if (![b isKindOfClass:NSPopUpButton.class]) buttons.push_back(b);
    }
    static void act(NSControl* c) { [NSApp sendAction:c.action to:c.target from:c]; }
    NSButton* button(const char* title) { for (NSButton* b : buttons) if (text(b.title) == title) return b; CHECK(false); return nil; }
    Texts texts() { Texts out; for (NSTextField* l : labels) out.push_back(text(l.stringValue)); return out; }
    bool has(const std::string& t) { const Texts all = texts(); return std::find(all.begin(), all.end(), t) != all.end(); }
    NSTextField* label(const std::string& t) { for (NSTextField* l : labels) if (text(l.stringValue) == t) return l; CHECK(false); return nil; }
    // Until the check of the path has ended
    bool settles(const std::string& t) {
        NSDate* end = [NSDate dateWithTimeIntervalSinceNow:10];
        while (!has(t) && end.timeIntervalSinceNow > 0) {
            world->executor->runAll();
            CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
        }
        return has(t);
    }
};
std::int64_t stored(const char* key) { return world->settings->getInt(key, -7); }
}

TEST(whatIsOnThePage) {
    Page p;
    CHECK(p.settles("Valid yt-dlp installation"));
    CHECK([p.label("Valid yt-dlp installation").textColor isEqual:NSColor.systemGreenColor]);
    CHECK(p.texts() == (Texts{"Cloud Streamer", "yt-dlp Configuration", "Path:", "Valid yt-dlp installation", "Audio Format Preferences", "Mixcloud:", "SoundCloud:",
                              "Cache", "Stream URLs: 0 entries", "Metadata: 0 entries", "Thumbnails: 0 entries, 0.0 MB", "Troubleshooting",
                              "Debug messages appear in View > Console"}));
    CHECK_EQ(text(p.path.stringValue), "/opt/homebrew/bin/yt-dlp");
    CHECK_EQ(text(p.path.placeholderString), "/opt/homebrew/bin/yt-dlp");
    CHECK_EQ(p.popups.size(), 2);
    const auto titles = [](NSPopUpButton* b) { return text([b.itemTitles componentsJoinedByString:@"|"]); };
    CHECK_EQ(titles(p.popups[0]), "Best Quality|128 kbps AAC|64 kbps AAC");
    CHECK_EQ(titles(p.popups[1]), "Best Quality|256 kbps MP3|128 kbps MP3");
    CHECK_EQ(p.popups[0].indexOfSelectedItem, 0);
    CHECK(p.button("Enable debug logging").state == NSControlStateValueOff);
    p.button("Browse...");
    p.button("Clear All Caches");
}

TEST(layout) {
    Page p;
    CHECK(NSEqualRects(p.controller.view.frame, NSMakeRect(0, 0, 500, 400)));
    [p.controller.view layoutSubtreeIfNeeded];
    // Each row's left and top edge, y down
    std::string rows;
    for (NSView* v in p.controller.view.subviews) {
        if ([v isKindOfClass:NSButton.class] && ((NSButton*)v).bezelStyle == NSBezelStyleHelpButton) continue;
        const NSRect r = [v alignmentRectForFrame:v.frame];
        rows += text([NSString stringWithFormat:@"%g,%g ", NSMinX(r), 400 - NSMaxY(r)]);
    }
    CHECK_EQ(rows, "20,20 20,50 36,74 36,102 20,142 36,166 36,194 20,238 36,262 36,286 36,310 36,342 20,390 36,414 36,438 ");
    const auto width = [](NSView* v) { return NSWidth([v alignmentRectForFrame:v.frame]); };
    const auto gap = [](NSView* left, NSView* right) { return NSMinX([right alignmentRectForFrame:right.frame]) - NSMaxX([left alignmentRectForFrame:left.frame]); };
    CHECK_EQ(gap(p.label("Path:"), p.path), 8);
    CHECK_EQ(gap(p.path, p.button("Browse...")), 8);
    CHECK_EQ(gap(p.label("Mixcloud:"), p.popups[0]), 8);
    CHECK_EQ(width(p.path), 250);
    CHECK_EQ(width(p.label("Path:")), 40);
    CHECK_EQ(width(p.label("Mixcloud:")), 80);
}

TEST(anyChangeStoresAll) {
    Page p([] {
        world->cloud.config->setMixcloudFormat((MixcloudFormat)2);
        world->cloud.config->setSoundCloudFormat((SoundCloudFormat)1);
        world->cloud.config->setDebugLoggingEnabled(true);
    });
    CHECK_EQ(p.popups[0].indexOfSelectedItem, 2);
    CHECK_EQ(p.popups[1].indexOfSelectedItem, 1);
    CHECK(p.button("Enable debug logging").state == NSControlStateValueOn);
    p.path.stringValue = @"/half/typ";
    [p.popups[0] selectItemAtIndex:1];
    Page::act(p.popups[0]);
    CHECK_EQ(stored("foo_jl_cloud_streamer.mixcloud_format"), 1);
    CHECK_EQ(stored("foo_jl_cloud_streamer.soundcloud_format"), 1);
    CHECK_EQ(stored("foo_jl_cloud_streamer.debug_logging"), 1);
    CHECK_EQ(world->settings->getString("foo_jl_cloud_streamer.ytdlp_path", ""), "/half/typ");
    p.button("Enable debug logging").state = NSControlStateValueOff;
    Page::act(p.button("Enable debug logging"));
    CHECK_EQ(stored("foo_jl_cloud_streamer.debug_logging"), 0);
    [p.popups[1] selectItemAtIndex:2];
    Page::act(p.popups[1]);
    CHECK_EQ(stored("foo_jl_cloud_streamer.soundcloud_format"), 2);
}

TEST(storedFormatOutOfRange) {
    Page p([] { world->cloud.config->setMixcloudFormat((MixcloudFormat)3); });
    CHECK_EQ(p.popups[0].indexOfSelectedItem, -1);
    Page::act(p.button("Enable debug logging"));                   // any other change stores that nothing was chosen
    CHECK_EQ(stored("foo_jl_cloud_streamer.mixcloud_format"), -1);
}

TEST(pathIsChecked) {
    Page p;
    CHECK(p.settles("Valid yt-dlp installation"));
    p.path.stringValue = @"/usr/bin/true";
    Page::act(p.path);
    CHECK_EQ(world->settings->getString("foo_jl_cloud_streamer.ytdlp_path", ""), "/usr/bin/true");
    CHECK([p.label("Validating...").textColor isEqual:NSColor.secondaryLabelColor]);
    CHECK(p.settles("Invalid or not executable"));
    CHECK([p.label("Invalid or not executable").textColor isEqual:NSColor.systemRedColor]);
    p.path.stringValue = @"";
    Page::act(p.path);
    CHECK([p.label("No path specified - auto-detection failed").textColor isEqual:NSColor.systemOrangeColor]);
}

TEST(browse) {
    method_exchangeImplementations(class_getClassMethod(NSOpenPanel.class, @selector(openPanel)), class_getClassMethod(NSOpenPanel.class, @selector(jl_openPanel)));
    Page p;
    CHECK(p.settles("Valid yt-dlp installation"));
    Page::act(p.button("Browse..."));
    CHECK(picker.canChooseFiles && !picker.canChooseDirectories && !picker.allowsMultipleSelection);
    CHECK_EQ(text(picker.message), "Select yt-dlp executable");
    CHECK_EQ(text(picker.directoryURL.path), "/opt/homebrew/bin");
    picker.URL = [NSURL fileURLWithPath:@"/usr/bin/true"];
    picker.ended(NSModalResponseCancel);
    CHECK_EQ(text(p.path.stringValue), "/opt/homebrew/bin/yt-dlp");
    picker.ended(NSModalResponseOK);
    CHECK_EQ(text(p.path.stringValue), "/usr/bin/true");
    CHECK_EQ(world->settings->getString("foo_jl_cloud_streamer.ytdlp_path", ""), "/usr/bin/true");
    CHECK(p.settles("Invalid or not executable"));
}

TEST(noProgram) {
    Page p([] {
        CHECK(world->files->remove(FakeCloud::kProgram));
        world->cloud.config->setYtDlpPath("");
    });
    CHECK_EQ(text(p.path.stringValue), "");
    CHECK(p.has("No path specified - auto-detection failed"));
}

TEST(clearCaches) {
    method_exchangeImplementations(class_getInstanceMethod(NSAlert.class, @selector(runModal)), class_getInstanceMethod(NSAlert.class, @selector(jl_noteModal)));
    Page p([] {
        world->cloud.streams->set("soundcloud://a/b", "https://cdn.example/a", CloudService::SoundCloud);
        world->cloud.metadata->set("soundcloud://a/b", TrackInfo());
        world->cloud.metadata->set("soundcloud://a/c", TrackInfo());
        world->files->addFile(world->cloud.thumbnails->fileNameFor("x").insert(0, "/pictures/"), std::string(131072, 'x'));   // 0.125 MB
    });
    CHECK(p.has("Stream URLs: 1 entries"));
    CHECK(p.has("Metadata: 2 entries"));
    CHECK(p.has("Thumbnails: 1 entries, 0.1 MB"));
    Page::act(p.button("Clear All Caches"));
    CHECK(alerts == Texts{"Caches Cleared | All cached stream URLs, metadata, and thumbnails have been removed. | OK"});
    CHECK(p.has("Stream URLs: 0 entries"));
    CHECK(p.has("Metadata: 0 entries"));
    world->executor->runAll();
    CHECK_EQ(world->cloud.thumbnails->entryCount(), 0);
}
