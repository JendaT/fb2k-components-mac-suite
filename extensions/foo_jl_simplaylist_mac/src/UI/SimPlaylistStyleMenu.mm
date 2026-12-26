//
//  SimPlaylistStyleMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistStyleMenu.h.
//

#import "SimPlaylistStyleMenu.h"
#include "simplaylist/StyleMenu.h"
#include "../Core/CoreNames.h"
#include "../Core/OpenPathTimers.h"
#include "../../../../shared/mac/Bridge.h"

#include <memory>

using simplaylist::StyleMenuPreview;

NSString *const SimPlaylistStyleMenuLayoutTitle = @(simplaylist::kStyleMenuLayoutTitle);
NSString *const SimPlaylistStyleMenuSameAsTitle = @(simplaylist::kStyleMenuSameAsTitle);
NSString *const SimPlaylistStyleMenuAlbumColorsTitle = @(simplaylist::kStyleMenuAlbumColorsTitle);

namespace {

// The preview's panel: the menu's host, held weakly.
struct HostPanel final : StyleMenuPreview::Panel {
    explicit HostPanel(id<SimPlaylistStyleMenuHost> h) : host(h) {}
    bool styleFixed() override { return layoutStyle().has_value(); }
    void beginPreview() override { [host styleMenuBeginPreview]; }
    void preview(int64_t choice) override { [host styleMenuPreviewChoice:(NSInteger)choice]; }
    void revertPreview() override {
        SPL_MARK(style_menu, spl_probe::style_menu_revert);
        [host styleMenuRevertPreview];
    }
    void endPreview() override { [host styleMenuEndPreview]; }

    std::optional<simplaylist::DisplayStyle> layoutStyle() const {
        id<SimPlaylistStyleMenuHost> h = host;
        return h ? simplaylist::layoutStyleOf([h styleMenuLayoutStyle]) : std::nullopt;
    }

    __weak id<SimPlaylistStyleMenuHost> host;
};

// A run loop timer rather than the executor's: that one is a block of the main queue, which doesn't come while a menu is
// tracked from within another block of that queue. It keeps the menu object until it has fired or is cancelled.
jl::TimerToken timerFor(id owner, jl::Millis delay, jl::Task task) {
    const auto held = std::make_shared<jl::Task>(std::move(task));
    NSTimer *timer = [NSTimer timerWithTimeInterval:(double)delay.count() / 1000 repeats:NO block:^(NSTimer *) {
        [[maybe_unused]] id kept = owner;
        const auto running = held;
        (*running)();
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    return jl::TimerToken([timer] { [timer invalidate]; });
}

}  // namespace

@interface SimPlaylistStyleMenu ()
@property (nonatomic, readwrite, weak, nullable) NSMenu *lastMenu;
@end

@implementation SimPlaylistStyleMenu {
    std::unique_ptr<HostPanel> _panel;
    std::unique_ptr<StyleMenuPreview> _preview;  // after the panel it asks
}

+ (NSTimeInterval)previewDelay {
    return (double)StyleMenuPreview::kDelay.count() / 1000;
}

- (instancetype)initWithHost:(id<SimPlaylistStyleMenuHost>)host {
    self = [super init];
    if (self) {
        _panel = std::make_unique<HostPanel>(host);
        __weak SimPlaylistStyleMenu *weakSelf = self;
        _preview = std::make_unique<StyleMenuPreview>(*_panel, [weakSelf](jl::Millis delay, jl::Task task) {
            return timerFor(weakSelf, delay, std::move(task));
        });
    }
    return self;
}

- (NSMenuItem *)displayStyleItem {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@(simplaylist::kStyleMenuTitle) action:nil keyEquivalent:@""];
    item.submenu = [self standaloneMenu];
    return item;
}

// A title is a disabled item, as the column menu's are: NSMenuItem's sectionHeaderWithTitle: needs macOS 14 and the target
// is 12.
- (NSMenu *)standaloneMenu {
    simplaylist::StyleMenuFacts facts;
    if (id<SimPlaylistStyleMenuHost> host = _panel->host) {
        facts.settings = [host styleMenuCurrentSettings];
        facts.layoutStyle = _panel->layoutStyle();
        if (!facts.layoutStyle) facts.kindTitle = jl::str([host styleMenuKindTitle]);
        facts.kindFollowsPlaylists = !facts.kindTitle.empty() && [host styleMenuKindFollowsPlaylists];
    }
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@(simplaylist::kStyleMenuTitle)];
    // Otherwise the menu enables every item that has a target and an action, and a title item has neither.
    menu.autoenablesItems = NO;
    // Its opening, its highlights and its closing drive the live preview.
    menu.delegate = self;
    for (const jl::MenuItem &item : simplaylist::styleMenu(facts)) {
        if (item.kind == jl::MenuItem::Kind::Separator) {
            [menu addItem:[NSMenuItem separatorItem]];
            continue;
        }
        NSMenuItem *made = [[NSMenuItem alloc] initWithTitle:jl::ns(item.title) action:nil keyEquivalent:@""];
        made.enabled = item.enabled;
        made.state = item.checked ? NSControlStateValueOn : NSControlStateValueOff;
        if (const auto choice = simplaylist::styleChoiceOf(item.id)) {
            made.action = @selector(choiceItemClicked:);
            made.representedObject = @(*choice);
            made.indentationLevel = 1;
        } else if (item.id == simplaylist::kAlbumColorsId) {
            made.action = @selector(albumColorsItemClicked:);
        }
        if (made.action) made.target = self;
        [menu addItem:made];
    }
    self.lastMenu = menu;
    return menu;
}

- (void)albumColorsItemClicked:(NSMenuItem *)sender {
    id<SimPlaylistStyleMenuHost> host = _panel->host;
    if (!host) return;
    _preview->albumColorsTaken();
    // The other state of what the item showed when the menu was built.
    [host styleMenuSetAlbumColors:sender.state != NSControlStateValueOn];
}

// An option's index: in kDisplayStyleChoices, or kStyleChoiceSameAsPlaylists.
static BOOL isChoice(NSInteger choice) {
    return choice >= 0 && choice <= (NSInteger)simplaylist::kStyleChoiceSameAsPlaylists;
}

// An option's index, -1 for anything else: a title, a separator, an item from elsewhere, nil.
static NSInteger choiceOfItem(NSMenuItem *_Nullable item) {
    if (![item.representedObject isKindOfClass:[NSNumber class]]) return -1;
    const NSInteger choice = [item.representedObject integerValue];
    return isChoice(choice) ? choice : -1;
}

- (void)choiceItemClicked:(NSMenuItem *)sender {
    const NSInteger choice = choiceOfItem(sender);
    if (choice < 0) return;
    _preview->choiceTaken();
    SPL_MARK(style_menu, spl_probe::style_menu_action, (int32_t)choice);
    [_panel->host styleMenuCommitChoice:choice];
}

#pragma mark - The live preview

- (void)menuWillOpen:(NSMenu *)menu {
    SPL_MARK(style_menu, spl_probe::style_menu_open);
    _preview->menuOpened();
}

- (void)menu:(NSMenu *)menu willHighlightItem:(nullable NSMenuItem *)item {
    const NSInteger choice = choiceOfItem(item);
    SPL_MARK(style_menu, spl_probe::style_menu_highlight, (int32_t)choice);
    _preview->highlighted(choice);
}

- (void)menuDidClose:(NSMenu *)menu {
    SPL_MARK(style_menu, spl_probe::style_menu_close);
    _preview->menuClosed();
}

- (void)menuTrackingDidReturn {
    _preview->menuReturned();
}

- (BOOL)flushPendingPreview {
    return _preview->flush();
}

@end
