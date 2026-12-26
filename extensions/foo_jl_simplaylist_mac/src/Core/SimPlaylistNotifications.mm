//
//  SimPlaylistNotifications.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistNotifications.h"

// The string values are unchanged from when they were scattered literals, so a
// build mixing old and new object files still routes correctly.
NSString *const SimPlaylistSettingsChangedNotification = @"SimPlaylistSettingsChanged";
NSString *const SimPlaylistRedrawNeededNotification = @"SimPlaylistRedrawNeeded";
NSString *const SimPlaylistColumnsChangedNotification = @"SimPlaylistCustomColumnsChanged";
NSString *const SimPlaylistColumnsChangedSetKey = @"set";
NSString *const SimPlaylistColumnsChangedList = @"list";
NSString *const SimPlaylistColumnsChangedRows = @"rows";
NSString *const SimPlaylistArtChangedNotification = @"SimPlaylistArtChanged";
NSString *const SimPlaylistArtChangedKey = @"key";
NSString *const SimPlaylistBrowsingChangedNotification = @"SimPlaylistBrowsingChanged";
NSString *const SimPlaylistBrowserKindChangedNotification = @"SimPlaylistBrowserKindChanged";
NSString *const SimPlaylistBrowserWentBackNotification = @"SimPlaylistBrowserWentBack";
NSString *const SimPlaylistViewRevealedNotification = @"SimPlaylistViewRevealed";
NSString *const SimPlaylistShellSwitchedNotification = @"SimPlaylistShellSwitched";
NSString *const SimPlaylistShellSwitchRestartFailedKey = @"restartFailed";

namespace {

using simplaylist::Notice;

NSString *const kSenderKey = @"sender";  // Notice::from of a post by the hub, an NSValue

struct Name {
    Notice::Kind kind;
    NSString *name;
};
const Name kNames[] = {
    {Notice::Kind::Settings, SimPlaylistSettingsChangedNotification},
    {Notice::Kind::Redraw, SimPlaylistRedrawNeededNotification},
    {Notice::Kind::Columns, SimPlaylistColumnsChangedNotification},
    {Notice::Kind::Art, SimPlaylistArtChangedNotification},
    {Notice::Kind::Browsing, SimPlaylistBrowsingChangedNotification},
    {Notice::Kind::BrowserKind, SimPlaylistBrowserKindChangedNotification},
    {Notice::Kind::BrowserBack, SimPlaylistBrowserWentBackNotification},
};

Notice::Columns columnsOf(NSNotification *notification) {
    id named = notification.userInfo[SimPlaylistColumnsChangedSetKey];
    if ([named isEqual:SimPlaylistColumnsChangedList]) return Notice::Columns::List;
    if ([named isEqual:SimPlaylistColumnsChangedRows]) return Notice::Columns::Rows;
    return Notice::Columns::Both;
}

Notice noticeOf(Notice::Kind kind, NSNotification *notification) {
    Notice notice{.kind = kind};
    if (kind == Notice::Kind::Columns) notice.columns = columnsOf(notification);
    if (kind == Notice::Kind::Art) {
        NSString *cover = notification.userInfo[SimPlaylistArtChangedKey];
        notice.cover = cover.UTF8String ?: "";
    }
    NSValue *sender = notification.userInfo[kSenderKey];
    notice.from = sender ? sender.pointerValue : (__bridge const void *)notification.object;
    return notice;
}

void postByName(const Notice &notice) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (notice.columns != Notice::Columns::Both) {
        info[SimPlaylistColumnsChangedSetKey] =
            notice.columns == Notice::Columns::List ? SimPlaylistColumnsChangedList : SimPlaylistColumnsChangedRows;
    }
    if (!notice.cover.empty()) info[SimPlaylistArtChangedKey] = [NSString stringWithUTF8String:notice.cover.c_str()];
    if (notice.from) info[kSenderKey] = [NSValue valueWithPointer:notice.from];
    for (const Name &one : kNames) {
        if (one.kind != notice.kind) continue;
        [[NSNotificationCenter defaultCenter] postNotificationName:one.name object:nil userInfo:info.count ? info : nil];
    }
}

}  // namespace

simplaylist::Notices &simplaylistNotices() {
    // Never destroyed: a panel can still let its tokens go while the app exits.
    static simplaylist::Notices *const hub = [] {
        auto *made = new simplaylist::Notices();
        made->setRelay(postByName);
        for (const Name &one : kNames) {
            [[NSNotificationCenter defaultCenter] addObserverForName:one.name object:nil queue:nil usingBlock:^(NSNotification *notification) {
                made->deliver(noticeOf(one.kind, notification));
            }];
        }
        return made;
    }();
    return *hub;
}

BOOL SimPlaylistColumnsChangedIn(NSNotification *notification, NSString *set) {
    return Notice{.columns = columnsOf(notification)}.about(
        [set isEqualToString:SimPlaylistColumnsChangedRows] ? Notice::Columns::Rows : Notice::Columns::List);
}
