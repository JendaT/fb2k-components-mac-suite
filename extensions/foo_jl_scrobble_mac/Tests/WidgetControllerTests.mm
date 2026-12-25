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

#import "../src/Core/CoreBridge.h"
#import "../src/Core/RecentTrack.h"
#import "../src/Core/ScrobbleNotifications.h"
#import "../src/Core/ScrobbleStreakCache.h"
#import "../src/Core/TopAlbum.h"
#import "../src/Integration/ScrobbleEvents.h"
#import "../src/UI/ScrobbleColorUtils.h"
#import "../src/UI/ScrobbleWidgetController.h"
#import "../src/UI/ScrobbleWidgetView.h"

using widgetworld::Values;

@interface ScrobbleWidgetView (Tested)
- (void)perform:(const jl::scrobble::WidgetAction &)action;
@end
@interface ScrobbleWidgetController (Tested)
- (void)widgetViewRequestsContextMenu:(ScrobbleWidgetView *)view atPoint:(NSPoint)point;
@end
@interface NSObject (TestedImageCache)
+ (id)shared;
- (void)clearCache;
@end

namespace {

/// The scrobbler that the classes under test find
jl::scrobble::Scrobbler* theScrobbler = nullptr;
class MacRig;
MacRig* rig = nullptr;

std::string address(NSURL* u) { return jl::str(u.absoluteString); }

/// Posts to the real main queue, where the classes under test post, too. The rest is by hand.
struct MainQueueExecutor final : jl::Executor {
    explicit MainQueueExecutor(std::shared_ptr<jl::ManualExecutor> hand) : hand_(std::move(hand)) {}
    bool onMain() const override { return hand_->onMain(); }
    void postMain(jl::Task t) override { dispatch_async(dispatch_get_main_queue(), ^{ t(); }); }
    void post(jl::Priority p, jl::Task t) override { hand_->post(p, std::move(t)); }
    std::shared_ptr<jl::Lane> makeLane(std::string name, jl::Priority p, int width) override { return hand_->makeLane(std::move(name), p, width); }
    jl::TimerToken after(jl::Millis delay, jl::Task t, jl::WhileTracking w) override { return hand_->after(delay, std::move(t), w); }
    jl::TimerToken every(jl::Millis interval, jl::Millis tolerance, jl::Task t, jl::WhileTracking w) override { return hand_->every(interval, tolerance, std::move(t), w); }
    jl::TimerToken atWall(jl::WallTime when, jl::Task t) override { return hand_->atWall(when, std::move(t)); }
    void parallelFor(std::size_t n, const std::function<void(std::size_t)>& body) override { hand_->parallelFor(n, body); }
private:
    std::shared_ptr<jl::ManualExecutor> hand_;
};

/// Puts `mine` in place of a method
void replace(Class c, SEL s, id mine) {
    Method m = class_getInstanceMethod(c, s);
    CHECK(m != nullptr);
    const IMP code = imp_implementationWithBlock(mine);
    if (!class_addMethod(c, s, code, method_getTypeEncoding(m))) method_setImplementation(class_getInstanceMethod(c, s), code);
}

class MacRig final : public widgetworld::Rig {
public:
    MacRig() {
        rig = this;
        w.runsOn = std::make_shared<MainQueueExecutor>(w.executor);
        begin();
        theScrobbler = made.get();
        events_ = ScrobblePostEvents(*made);
    }
    ~MacRig() override {
        @autoreleasepool {
            [controllers_ removeAllObjects];
            w.network->sent.clear();
        }
        settle();
        [[ScrobbleStreakCache shared] invalidate];
        [[NSClassFromString(@"ScrobbleWidgetImageCache") shared] clearCache];
        events_.reset();
        made.reset();
        theScrobbler = nullptr;
        rig = nullptr;
    }

    /// What is posted runs in its order. Each round is all that was there at its start.
    void settle() override {
        for (int round = 0; round < 5; ++round) {
            w.executor->runAll();
            __block bool reached = false;
            dispatch_async(dispatch_get_main_queue(), ^{ reached = true; });
            @autoreleasepool { while (!reached) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true); }
        }
    }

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
    void settingChanged(const std::string& what) override {
        [NSNotificationCenter.defaultCenter postNotificationName:ScrobbleSettingsDidChangeNotification object:nil userInfo:@{@"setting": jl::ns(what)}];
    }

    Values values(int n) override {
        using namespace widgetworld;
        ScrobbleWidgetView* v = view(n);
        std::vector<std::string> chart, plays, pictures;
        for (TopAlbum* a in v.topAlbums)
            chart.push_back(shownItem(a.rank, jl::str(a.artist), jl::str(a.name), a.playcount, jl::str(a.albumName), address(a.imageURL)));
        for (RecentTrack* t in v.recentTracks)
            plays.push_back(shownPlay(jl::str(t.artist), jl::str(t.name), t.isNowPlaying,
                                      t.scrobbleDate ? std::optional<double>(t.scrobbleDate.timeIntervalSince1970) : std::nullopt, address(t.imageURL)));
        for (NSURL* u in v.albumImages) pictures.push_back(address(u));
        std::ranges::sort(pictures);
        NSColor* own = v.backgroundColor;
        return {
            {"state", kStates[v.state]},
            {"message", jl::str(v.errorMessage)},
            {"refreshing", onOff(v.isRefreshing)},
            {"user", jl::str(v.username) + (v.profileImage ? ", picture" : "")},
            {"mode", kModes[v.viewMode]},
            {"period", kPeriods[v.currentPeriod]},
            {"kind", kKinds[v.currentType]},
            {"track count", std::to_string(v.recentTrackCount)},
            {"chart", joined(chart, "; ")},
            {"plays", joined(plays, "; ")},
            {"pictures", joined(pictures, " ")},
            {"today", std::to_string(v.scrobbledToday)},
            {"queued", std::to_string(v.queueCount)},
            {"updated", v.lastUpdated ? shownTime(v.lastUpdated.timeIntervalSince1970) : ""},
            {"streak", onOff(v.streakEnabled) + ", " + std::to_string(v.streakDays) + (v.streakNeedsContinuation ? ", to be continued" : "") +
                           (v.streakDiscoveryInProgress ? ", looking" : "")},
            {"slideshow", onOff(v.slideshowActive) + ", " + std::to_string(v.slideshowInterval) + " s, screens " + std::to_string(v.slideshowScreens)},
            {"style", kStyles[v.displayStyle]},
            {"glass", onOff(v.useGlassBackground)},
            {"background", own ? std::to_string(ScrobbleARGBFromColor(own)) : "system"},
        };
    }

    // From the replaced methods
    void refreshed(ScrobbleWidgetView* v) { if (const int n = numberOf(v)) redrawn(n); }
    void asked(ScrobbleWidgetView* v) { if (const int n = numberOf(v)) redrawAtTheEnd(n); }
    void animated(ScrobbleWidgetView* v, ScrobbleDisplayStyle style) {
        if (numberOf(v)) note(std::string("animated to ") + widgetworld::kStyles[style]);
    }
    void popped(NSMenu* m) { popped_ = m; }

private:
    std::shared_ptr<void> events_;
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

/// In place of an NSTimer
@interface HandTimer : NSObject
@end
@implementation HandTimer {
@public
    jl::TimerToken _token;
}
- (void)invalidate { _token.reset(); }
@end

static id handTimer(NSTimeInterval seconds, BOOL repeats, void (^fire)(id timer)) {
    HandTimer* timer = [HandTimer new];
    const jl::Millis wait(std::llround(seconds * 1000));
    // As NSTimer, it lives until it has fired or is invalidated
    if (repeats) timer->_token = rig->w.executor->every(wait, jl::Millis(0), [timer, fire] { @autoreleasepool { fire(timer); } });
    else timer->_token = rig->w.executor->after(wait, [timer, fire] { @autoreleasepool { fire(timer); } });
    return timer;
}

@interface HandTask : NSObject
@property (nonatomic, copy) void (^start)(void);
@end
@implementation HandTask
- (void)resume { _start(); }
@end

static void takeOver() {
    [NSApplication sharedApplication];
    NSTimeZone.defaultTimeZone = [NSTimeZone timeZoneForSecondsFromGMT:scenarios::kUtcOffset];
    const auto clock = [] { return rig ? jl::unixSeconds(rig->w.clock->wall()) : 0; };

    replace(object_getClass(NSDate.class), @selector(date), ^NSDate*(id) { return [NSDate dateWithTimeIntervalSince1970:clock()]; });
    replace(object_getClass(NSTimer.class), @selector(scheduledTimerWithTimeInterval:target:selector:userInfo:repeats:),
            ^id(id, NSTimeInterval seconds, id target, SEL what, id, BOOL repeats) {
        return handTimer(seconds, repeats, ^(id timer) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            [target performSelector:what withObject:timer];
#pragma clang diagnostic pop
        });
    });
    replace(object_getClass(NSTimer.class), @selector(scheduledTimerWithTimeInterval:repeats:block:),
            ^id(id, NSTimeInterval seconds, BOOL repeats, void (^block)(NSTimer*)) { return handTimer(seconds, repeats, block); });

    NSURLSession* session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
    replace(object_getClass(session), @selector(dataTaskWithURL:completionHandler:), ^id(id, NSURL* url, void (^done)(NSData*, NSURLResponse*, NSError*)) {
        HandTask* task = [HandTask new];
        task.start = ^{
            jl::HttpRequest request;
            request.url = address(url);
            rig->w.network->send(std::move(request), {}, [done](jl::Result<jl::HttpResponse> r) {
                @autoreleasepool {
                    if (r) done([NSData dataWithBytes:r.value().body.data() length:r.value().body.size()], nil, nil);
                    else done(nil, nil, [NSError errorWithDomain:NSURLErrorDomain code:-1 userInfo:nil]);
                }
            });
        };
        return task;
    });
    replace(NSWorkspace.class, @selector(openURL:), ^BOOL(id, NSURL* url) { rig->note("browser " + address(url)); return YES; });
    replace(NSMenu.class, @selector(popUpMenuPositioningItem:atLocation:inView:), ^BOOL(NSMenu* menu, NSMenuItem*, NSPoint, NSView*) { rig->popped(menu); return YES; });

    replace(ScrobbleWidgetView.class, @selector(refreshDisplay), ^(ScrobbleWidgetView* v) { if (rig) rig->refreshed(v); });
    replace(ScrobbleWidgetView.class, @selector(setNeedsDisplay:), ^(ScrobbleWidgetView* v, BOOL needs) { if (rig && needs) rig->asked(v); });
    using Change = void (*)(id, SEL, ScrobbleDisplayStyle, BOOL);
    const SEL change = @selector(setDisplayStyle:animated:);
    const Change original = reinterpret_cast<Change>(class_getMethodImplementation(ScrobbleWidgetView.class, change));
    replace(ScrobbleWidgetView.class, change, ^(ScrobbleWidgetView* v, ScrobbleDisplayStyle style, BOOL animated) {
        if (rig && animated) rig->animated(v, style);
        original(v, change, style, animated);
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
