//
//  SimPlaylistStyleMenu.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistStyleMenu.h.
//

#import "SimPlaylistStyleMenu.h"
#include "../Core/DisplayStyleOptions.h"

@implementation SimPlaylistStyleMenu {
    __weak id<SimPlaylistStyleMenuHost> _host;
}

- (instancetype)initWithHost:(id<SimPlaylistStyleMenuHost>)host {
    self = [super init];
    if (self) _host = host;
    return self;
}

- (NSMenuItem *)displayStyleItem {
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Display Style" action:nil keyEquivalent:@""];
    item.submenu = [self standaloneMenu];
    return item;
}

// A section per style, in the table's order, a separator between two. A title is a disabled item, as the column menu's
// are: NSMenuItem's sectionHeaderWithTitle: needs macOS 14 and the target is 12.
- (NSMenu *)standaloneMenu {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@"Display Style"];
    // Otherwise the menu enables every item that has a target and an action, and a title item has neither.
    menu.autoenablesItems = NO;
    // With no host, no check mark: nothing would take a choice either.
    id<SimPlaylistStyleMenuHost> host = _host;
    const simplaylist::SimPlaylistSettings settings = host ? [host styleMenuCurrentSettings] : simplaylist::SimPlaylistSettings{};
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
        option.enabled = YES;
        option.state = host && simplaylist::choiceMatches(settings, choice) ? NSControlStateValueOn : NSControlStateValueOff;
        [menu addItem:option];
    }
    return menu;
}

- (void)choiceItemClicked:(NSMenuItem *)sender {
    if (![sender.representedObject isKindOfClass:[NSNumber class]]) return;
    const NSInteger choice = [sender.representedObject integerValue];
    if (choice < 0 || choice >= (NSInteger)simplaylist::kDisplayStyleChoiceCount) return;
    [_host styleMenuCommitChoice:choice];
}

@end
