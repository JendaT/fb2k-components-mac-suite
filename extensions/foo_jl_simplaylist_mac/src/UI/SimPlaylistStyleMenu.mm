//
//  SimPlaylistStyleMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistStyleMenu.h.
//

#import "SimPlaylistStyleMenu.h"
#include "simplaylist/DisplayStyleOptions.h"
#include "../Core/CoreNames.h"
#include "../Core/OpenPathTimers.h"

NSString *const SimPlaylistStyleMenuLayoutTitle = @"Set by the layout";
NSString *const SimPlaylistStyleMenuSameAsTitle = @"Same as Playlists";
NSString *const SimPlaylistStyleMenuAlbumColorsTitle = @"Album Colors (Experimental)";

@interface SimPlaylistStyleMenu ()
@property (nonatomic, readwrite, weak, nullable) NSMenu *lastMenu;
@end

@implementation SimPlaylistStyleMenu {
    __weak id<SimPlaylistStyleMenuHost> _host;
    // The highlight waiting for kPreviewDelay to pass, and the choice it would show.
    BOOL _previewWaiting;
    NSInteger _waitingChoice;
}

+ (NSTimeInterval)previewDelay {
    return 0.08;
}

- (instancetype)initWithHost:(id<SimPlaylistStyleMenuHost>)host {
    self = [super init];
    if (self) _host = host;
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (NSMenuItem *)displayStyleItem {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Display Style" action:nil keyEquivalent:@""];
    item.submenu = [self standaloneMenu];
    return item;
}

// The style the host's layout line fixes, -1 for none or no host.
- (long)layoutStyle {
    id<SimPlaylistStyleMenuHost> host = _host;
    if (!host) return -1;
    const NSInteger style = [host styleMenuLayoutStyle];
    switch (style) {
        case simplaylist::kDisplayStyleList:
        case simplaylist::kDisplayStyleRows:
        case simplaylist::kDisplayStyleGrid:
            return (long)style;
        default:
            return -1;
    }
}

// A section per style, in the table's order, a separator between two. A title is a disabled item, as the column menu's
// are: NSMenuItem's sectionHeaderWithTitle: needs macOS 14 and the target is 12. With a layout style, "Set by the layout"
// and a separator first, and only that style's options enabled.
- (NSMenu *)standaloneMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Display Style"];
    // Otherwise the menu enables every item that has a target and an action, and a title item has neither.
    menu.autoenablesItems = NO;
    // Its opening, its highlights and its closing drive the live preview.
    menu.delegate = self;
    // With no host, no check mark: nothing would take a choice either.
    id<SimPlaylistStyleMenuHost> host = _host;
    const simplaylist::SimPlaylistSettings settings = host ? [host styleMenuCurrentSettings] : simplaylist::SimPlaylistSettings{};
    const long layoutStyle = [self layoutStyle];
    // A kind panel's title and "Same as Playlists" (display-profiles design A.5): with jl_style the layout's menu wins.
    NSString *kindTitle = host && layoutStyle < 0 ? [host styleMenuKindTitle] : nil;
    const BOOL follows = kindTitle.length > 0 && [host styleMenuKindFollowsPlaylists];
    if (layoutStyle >= 0) {
        NSMenuItem *title = [[NSMenuItem alloc] initWithTitle:SimPlaylistStyleMenuLayoutTitle action:nil keyEquivalent:@""];
        title.enabled = NO;
        [menu addItem:title];
        [menu addItem:[NSMenuItem separatorItem]];
    } else if (kindTitle.length > 0) {
        NSMenuItem *title = [[NSMenuItem alloc] initWithTitle:kindTitle action:nil keyEquivalent:@""];
        title.enabled = NO;
        [menu addItem:title];
        NSMenuItem *sameAs = [[NSMenuItem alloc] initWithTitle:SimPlaylistStyleMenuSameAsTitle
                                                        action:@selector(choiceItemClicked:)
                                                 keyEquivalent:@""];
        sameAs.target = self;
        sameAs.representedObject = @(simplaylist::kStyleChoiceSameAsPlaylists);
        sameAs.indentationLevel = 1;
        sameAs.state = follows ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:sameAs];
        [menu addItem:[NSMenuItem separatorItem]];
    }
    long section = -1;
    for (NSUInteger i = 0; i < simplaylist::kDisplayStyleChoiceCount; i++) {
        const simplaylist::DisplayStyleChoice &choice = simplaylist::kDisplayStyleChoices[i];
        if (choice.style != section) {
            if (section >= 0) [menu addItem:[NSMenuItem separatorItem]];
            section = choice.style;
            NSMenuItem *title = [[NSMenuItem alloc] initWithTitle:@(simplaylist::displayStyleSectionTitle(section))
                                                           action:nil
                                                    keyEquivalent:@""];
            title.enabled = NO;
            [menu addItem:title];
        }
        NSMenuItem *option = [[NSMenuItem alloc] initWithTitle:@(choice.title)
                                                        action:@selector(choiceItemClicked:)
                                                 keyEquivalent:@""];
        option.target = self;
        option.representedObject = @(i);
        option.indentationLevel = 1;
        option.enabled = layoutStyle < 0 || choice.style == layoutStyle;
        // One check mark: on "Same as Playlists" while the kind follows, else on the option the settings show.
        option.state = host && !follows && simplaylist::choiceMatches(settings, choice) ? NSControlStateValueOn
                                                                                         : NSControlStateValueOff;
        [menu addItem:option];
    }
    // The one toggle that isn't a style option (P13 S1): no represented object, so it's no choice to the preview, and
    // enabled whatever the layout fixes, as album colors aren't a style.
    [menu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *albumColors = [[NSMenuItem alloc] initWithTitle:SimPlaylistStyleMenuAlbumColorsTitle
                                                         action:@selector(albumColorsItemClicked:)
                                                  keyEquivalent:@""];
    albumColors.target = self;
    albumColors.enabled = host != nil;
    albumColors.state = host && settings.albumColors ? NSControlStateValueOn : NSControlStateValueOff;
    [menu addItem:albumColors];
    self.lastMenu = menu;
    return menu;
}

- (void)albumColorsItemClicked:(NSMenuItem *)sender {
    id<SimPlaylistStyleMenuHost> host = _host;
    if (!host) return;
    // As an option's action: what the pointer rested on is no longer the question. The revert the close asked for still
    // comes, and finds the settings as now stored, album colors included.
    [self cancelWaitingPreview];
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
    if (![sender.representedObject isKindOfClass:[NSNumber class]]) return;
    const NSInteger choice = [sender.representedObject integerValue];
    if (!isChoice(choice)) return;
    // What the pointer rested on before is no longer the question, and neither is a revert: the host shows the choice and
    // stores it.
    [self cancelWaitingPreview];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(revertAfterClose) object:nil];
    SPL_MARK(style_menu, spl_probe::style_menu_action, (int32_t)choice);
    [_host styleMenuCommitChoice:choice];
}

#pragma mark - The live preview

// A panel whose layout fixes its style has none (D221): its menus ask nothing of the host's preview.
- (BOOL)previews {
    return [self layoutStyle] < 0;
}

- (void)menuWillOpen:(NSMenu *)menu {
    // A close a moment ago, or the return of the host's menu, then this: the same preview goes on, and isn't put back or
    // ended under this menu.
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(revertAfterClose) object:nil];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(endAfterReturn) object:nil];
    SPL_MARK(style_menu, spl_probe::style_menu_open);
    if (![self previews]) return;
    [_host styleMenuBeginPreview];
}

- (void)menu:(NSMenu *)menu willHighlightItem:(nullable NSMenuItem *)item {
    const NSInteger choice = choiceOfItem(item);
    SPL_MARK(style_menu, spl_probe::style_menu_highlight, (int32_t)choice);
    [self cancelWaitingPreview];
    if (![self previews]) return;
    _previewWaiting = YES;
    _waitingChoice = choice;
    // In the common modes, so it fires while the menu tracks, which runs the run loop in its own mode.
    [self performSelector:@selector(previewAfterDelay)
               withObject:nil
               afterDelay:[SimPlaylistStyleMenu previewDelay]
                  inModes:@[NSRunLoopCommonModes]];
}

- (void)menuDidClose:(NSMenu *)menu {
    SPL_MARK(style_menu, spl_probe::style_menu_close);
    [self cancelWaitingPreview];
    if (![self previews]) return;
    // A turn later: an option's action comes after the close, and a submenu closed by the pointer leaving it can open
    // again at once. Either cancels this.
    [self performSelector:@selector(revertAfterClose) withObject:nil afterDelay:0 inModes:@[NSRunLoopCommonModes]];
}

- (void)previewAfterDelay {
    if (!_previewWaiting) return;
    _previewWaiting = NO;
    [_host styleMenuPreviewChoice:_waitingChoice];
}

- (void)revertAfterClose {
    SPL_MARK(style_menu, spl_probe::style_menu_revert);
    [_host styleMenuRevertPreview];
}

- (void)menuTrackingDidReturn {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(endAfterReturn) object:nil];
    if (![self previews]) return;
    // A turn later, after the revert the close asked for; in the common modes, as a menu opened again may be tracking.
    [self performSelector:@selector(endAfterReturn) withObject:nil afterDelay:0 inModes:@[NSRunLoopCommonModes]];
}

- (void)endAfterReturn {
    [_host styleMenuEndPreview];
}

- (void)cancelWaitingPreview {
    _previewWaiting = NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(previewAfterDelay) object:nil];
}

- (BOOL)flushPendingPreview {
    if (!_previewWaiting) return NO;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(previewAfterDelay) object:nil];
    [self previewAfterDelay];
    return YES;
}

@end
