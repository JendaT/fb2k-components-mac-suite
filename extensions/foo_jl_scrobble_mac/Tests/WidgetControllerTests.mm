//
//  WidgetControllerTests.mm
//  foo_jl_scrobble_mac
//
//  core/scrobble/tests/fixtures/widget_model.txt with the real controller and
//  view. Time, the network and the browser are the test's; nothing is drawn.
//

#import <AppKit/AppKit.h>
#import <objc/runtime.h>

#include "scrobble/tests/WidgetWorld.h"

#import "../src/UI/ScrobbleColorUtils.h"
#import "../src/UI/ScrobbleWidgetController.h"
#import "../src/UI/ScrobbleWidgetView.h"

#include "Services.h"

using widgetworld::Values;

@interface ScrobbleWidgetView (Tested)
- (void)perform:(const jl::scrobble::WidgetAction &)action;
@end

namespace {

/// The scrobbler that the classes under test find
jl::scrobble::Scrobbler* theScrobbler = nullptr;
class MacRig;
MacRig* rig = nullptr;

/// Puts `mine` in place of a method
void replace(Class c, SEL s, id mine) {
    Method m = class_getInstanceMethod(c, s);
    CHECK(m != nullptr);
    const IMP code = imp_implementationWithBlock(mine);
    if (!class_addMethod(c, s, code, method_getTypeEncoding(m))) method_setImplementation(class_getInstanceMethod(c, s), code);
}

/// A C++ member of an object
template <class T> const T& member(id object, const char* name) {
    Ivar found = class_getInstanceVariable([object class], name);
    CHECK(found != nullptr);
    return *reinterpret_cast<const T*>(reinterpret_cast<const char*>((__bridge const void*)object) + ivar_getOffset(found));
}

class MacRig final : public widgetworld::Rig {
public:
    MacRig() {
        rig = this;
        begin();
        theScrobbler = made.get();
    }
    ~MacRig() override {
        @autoreleasepool { [controllers_ removeAllObjects]; }
        w.network->sent.clear();
        settle();
        made.reset();
        theScrobbler = nullptr;
        rig = nullptr;
    }

    void settle() override { @autoreleasepool { w.executor->advance(jl::Millis(0)); w.executor->runAll(); } }

    void open(int n) override {
        ScrobbleWidgetController* c = [[ScrobbleWidgetController alloc] initWithParameters:nil];
        controllers_[@(n)] = c;
        (void)c.view;
    }
    void close(int n) override { @autoreleasepool { [controllers_ removeObjectForKey:@(n)]; } }
    void show(int n) override { [controllers_[@(n)] viewWillAppear]; }
    void hide(int n) override { [controllers_[@(n)] viewDidDisappear]; }
    void perform(int n, const jl::scrobble::WidgetAction& action) override { [view(n) perform:action]; }

    std::vector<jl::MenuItem> contextMenu(int n) override { return itemsOf(menu(n)); }
    void choose(int n, const std::string& path) override {
        NSMenu* m = menu(n);
        NSMenuItem* item = nil;
        for (const std::string_view part : jl::text::split(path, "/")) {
            item = [m itemWithTitle:jl::ns(part)];
            m = item.submenu;
        }
        if (item.action) [NSApp sendAction:item.action to:item.target from:item];
        else note("no such item");
    }
    Values values(int n) override {
        ScrobbleWidgetController* c = controllers_[@(n)];
        ScrobbleWidgetView* v = view(n);
        const auto& model = *member<std::unique_ptr<jl::scrobble::WidgetModel>>(c, "_model");
        const auto& shown = *member<std::shared_ptr<jl::scrobble::WidgetViewModel>>(v, "_model");
        // What the view would get while it draws
        for (const auto& [url, picture] : model.pictures()) CHECK([v.delegate widgetView:v pictureAt:url] != nil);
        CHECK([v.delegate widgetView:v pictureAt:"https://img.example/none.png"] == nil);
        CHECK(([v.delegate profilePictureOfWidgetView:v] != nil) == shown.info.hasProfilePicture);
        NSColor* own = v.backgroundColor;
        return widgetworld::valuesOf(shown, model, v.useGlassBackground, own ? std::to_string(ScrobbleARGBFromColor(own)) : "system");
    }

    NSImage* profilePicture(int n) { return [view(n).delegate profilePictureOfWidgetView:view(n)]; }

    // From the replaced methods
    void refreshed(ScrobbleWidgetView* v) { if (const int n = numberOf(v)) redrawn(n); }
    void asked(ScrobbleWidgetView* v) { if (const int n = numberOf(v)) redrawAtTheEnd(n); }
    void animated(ScrobbleWidgetView* v, jl::scrobble::DisplayStyle style) {
        if (numberOf(v)) note(std::string("animated to ") + widgetworld::kStyles[static_cast<std::size_t>(style)]);
    }
    void popped(NSMenu* m) { popped_ = m; }

private:
    NSMutableDictionary<NSNumber*, ScrobbleWidgetController*>* controllers_ = [NSMutableDictionary dictionary];
    NSMenu* popped_ = nil;

    ScrobbleWidgetView* view(int n) { return (ScrobbleWidgetView*)controllers_[@(n)].view; }
    int numberOf(ScrobbleWidgetView* v) {
        for (NSNumber* n in controllers_)
            if (controllers_[n].viewLoaded && controllers_[n].view == v) return n.intValue;
        return 0;
    }
    NSMenu* menu(int n) {
        popped_ = nil;
        [view(n) perform:{.what = jl::scrobble::WidgetAction::Do::ShowContextMenu}];
        return popped_;
    }
    static std::vector<jl::MenuItem> itemsOf(NSMenu* m) {
        std::vector<jl::MenuItem> items;
        for (NSMenuItem* i in m.itemArray) {
            jl::MenuItem& made = items.emplace_back();
            if (i.separatorItem) { made.kind = jl::MenuItem::Kind::Separator; continue; }
            made.title = jl::str(i.title);
            made.checked = i.state == NSControlStateValueOn;
            made.enabled = i.enabled;
            if (i.submenu) made.children = itemsOf(i.submenu);
        }
        return items;
    }
};

}  // namespace

jl::scrobble::Scrobbler& jl::scrobble::scrobbler() { return *theScrobbler; }

/// Only for the pictures: the scrobbler has its own
std::shared_ptr<jl::HttpClient> jl::makeHttpClient(const HttpClientOptions& options) {
    CHECK_EQ(options.connectionsPerHost, 4);
    CHECK(options.cookies && options.diskCache && options.userAgent.empty());
    return rig->w.network;
}

static void takeOver() {
    [NSApplication sharedApplication];
    static NSWindow* const window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 10, 10) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    replace(ScrobbleWidgetView.class, @selector(window), ^NSWindow*(id) { return window; });
    replace(NSWindow.class, @selector(occlusionState), ^NSWindowOcclusionState(id) { return rig && rig->seen ? NSWindowOcclusionStateVisible : 0; });
    replace(NSWorkspace.class, @selector(openURL:), ^BOOL(id, NSURL* url) { rig->note("browser " + jl::str(url.absoluteString)); return YES; });
    replace(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), ^BOOL(NSMenu* menu, NSMenuItem*, NSPoint, NSView*) { rig->popped(menu); return YES; });

    replace(ScrobbleWidgetView.class, @selector(refreshDisplay), ^(ScrobbleWidgetView* v) { if (rig) rig->refreshed(v); });
    replace(ScrobbleWidgetView.class, @selector(setNeedsDisplay:), ^(ScrobbleWidgetView* v, BOOL needs) { if (rig && needs) rig->asked(v); });
    using Change = void (*)(id, SEL, jl::scrobble::DisplayStyle);
    const SEL change = @selector(changeStyleTo:);
    const Change original = reinterpret_cast<Change>(class_getMethodImplementation(ScrobbleWidgetView.class, change));
    replace(ScrobbleWidgetView.class, change, ^(ScrobbleWidgetView* v, jl::scrobble::DisplayStyle style) {
        if (rig) rig->animated(v, style);
        original(v, change, style);
    });
}

TEST(scenarios) {
    @autoreleasepool {
        takeOver();
        // Each command with a pool of its own, so that no widget outlives its scenario
        scenarios::runFile("widget_model.txt", [] { return std::make_unique<MacRig>(); },
                           [](MacRig& on, const std::string& command, const widgetworld::Arguments& a) { @autoreleasepool { widgetworld::run(on, command, a); } });
    }
}

static std::string gifOfWidth(int width) {
    NSBitmapImageRep* bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nullptr pixelsWide:width pixelsHigh:1 bitsPerSample:8 samplesPerPixel:3
                                                                         hasAlpha:NO isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSData* file = [bitmap representationUsingType:NSBitmapImageFileTypeGIF properties:@{}];
    return {static_cast<const char*>(file.bytes), file.length};
}

// Drawn before and after, but not in between
TEST(picture_of_another_account) {
    @autoreleasepool {
        MacRig on;
        const auto signIn = [&](const std::string& name, int width) {
            on.w.secrets->held = {{"lastfm_session", "k" + name}, {"lastfm_username", name}};
            on.w.network->sent.clear();
            on.made->auth.loadStoredSession();
            const std::string address = "https://img.example/" + name + ".gif";
            CHECK(on.w.network->finish(0, jl::FakeHttp::text(200, R"({"user":{"name":")" + name + R"(","image":[{"size":"large","#text":")" + address + "\"}]}}")));
            on.settle();
            bool came = false;
            for (std::size_t i = 0; i < on.w.network->sent.size(); ++i)
                if (on.w.network->sent[i].request.url == address) came = on.w.network->finish(i, jl::FakeHttp::text(200, gifOfWidth(width)));
            CHECK(came);
            on.settle();
        };
        on.open(1);
        on.show(1);
        signIn("quietfox", 2);
        NSImage* first = on.profilePicture(1);
        CHECK_EQ(first.size.width, 2.0);
        CHECK(on.profilePicture(1) == first);                   // made once
        on.made->auth.signOut();
        signIn("greyowl", 3);
        CHECK_EQ(on.profilePicture(1).size.width, 3.0);
        on.made->auth.signOut();
        on.settle();
        CHECK(on.profilePicture(1) == nil);
    }
}
