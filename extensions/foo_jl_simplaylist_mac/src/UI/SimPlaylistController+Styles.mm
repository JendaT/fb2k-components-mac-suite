//
//  SimPlaylistController+Styles.mm
//  foo_simplaylist_mac
//
//  See SimPlaylistController+Styles.h.
//

#import "SimPlaylistController+Styles.h"
#import "../Core/ConfigHelper.h"
#include "../Core/DisplayStyleOptions.h"
#import "../Core/SimPlaylistNotifications.h"
#include "../Integration/SimPlaylistSettingsLoader.h"

namespace {

// The config key of a choice's write (Core/DisplayStyleOptions.h).
const char *configKeyFor(simplaylist::DisplayStyleKey key) {
    switch (key) {
        case simplaylist::DisplayStyleKey::DisplayStyle:
            return simplaylist_config::kDisplayStyle;
        case simplaylist::DisplayStyleKey::HeaderStyle:
            return simplaylist_config::kHeaderDisplayStyle;
        case simplaylist::DisplayStyleKey::RowsGroupHeaders:
            return simplaylist_config::kRowsGroupHeaders;
        case simplaylist::DisplayStyleKey::GridTileSize:
            return simplaylist_config::kGridTileSize;
    }
    return simplaylist_config::kDisplayStyle;
}

}  // namespace

@implementation SimPlaylistController (Styles)

// The settings as stored, as Preferences' controls read them: what every panel shows once it has applied the last
// SettingsChanged, and what a choice is stored over.
- (simplaylist::SimPlaylistSettings)styleMenuCurrentSettings {
    return simplaylist::loadSettings();
}

// Stored through the config path Preferences writes with, then SettingsChanged, as Preferences' Header Display does:
// every panel, this one included, loads the settings again and applies what differs. A style or an option is a kLayout
// change, so no panel detects again (DisplayStyle.h). Choosing what's checked stores the same values, and no panel
// finds a difference.
- (void)styleMenuCommitChoice:(NSInteger)choice {
    if (choice < 0 || choice >= (NSInteger)simplaylist::kDisplayStyleChoiceCount) return;
    for (const simplaylist::DisplayStyleKeyWrite &write : simplaylist::choiceKeyWrites(simplaylist::kDisplayStyleChoices[choice])) {
        simplaylist_config::setConfigInt(configKeyFor(write.key), write.value);
    }
    [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistSettingsChangedNotification object:nil];
}

@end
