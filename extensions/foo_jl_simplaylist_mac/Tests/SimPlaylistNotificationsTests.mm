//
//  SimPlaylistNotificationsTests.mm
//  foo_simplaylist_mac
//
//  Which column set a ColumnsChanged post is about (SimPlaylistColumnsChangedIn, K3): the one it names, and both when it
//  names none, or one this build doesn't know. And the hub C++ parts use: every post under a name reaches it and every
//  notice of its own goes out under its name, each once, with who sent it.
//

#import "../src/Core/SimPlaylistNotifications.h"
#import "TestHarness.h"

#include <utility>
#include <vector>

using simplaylist::Notice;

static void testHub() {
    g_context = "the hub";
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    const std::pair<Notice::Kind, NSString *> names[] = {
        {Notice::Kind::Settings, @"SimPlaylistSettingsChanged"},
        {Notice::Kind::Redraw, @"SimPlaylistRedrawNeeded"},
        {Notice::Kind::Columns, @"SimPlaylistCustomColumnsChanged"},
        {Notice::Kind::Art, @"SimPlaylistArtChanged"},
        {Notice::Kind::Browsing, @"SimPlaylistBrowsingChanged"},
        {Notice::Kind::BrowserKind, @"SimPlaylistBrowserKindChanged"},
        {Notice::Kind::BrowserBack, @"SimPlaylistBrowserWentBack"},
    };
    __block NSMutableArray<NSNotification *> *posted = [NSMutableArray array];
    std::vector<Notice> heard;
    std::vector<simplaylist::Notices::Token> tokens;
    for (const auto &[kind, name] : names) {
        tokens.push_back(simplaylistNotices().observe(kind, [&heard](const Notice &notice) { heard.push_back(notice); }));
        [center addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *notification) { [posted addObject:notification]; }];
    }
    NSObject *sender = [[NSObject alloc] init];
    for (const auto &[kind, name] : names) {
        heard.clear();
        [center postNotificationName:name object:sender];
        CHECK(heard == std::vector<Notice>({Notice{.kind = kind, .from = (__bridge const void *)sender}}), name.UTF8String);
        heard.clear();
        [posted removeAllObjects];
        simplaylistNotices().post({.kind = kind});
        CHECK(heard == std::vector<Notice>({Notice{.kind = kind}}), "its own is heard once");
        CHECK(posted.count == 1 && [posted[0].name isEqualToString:name] && !posted[0].object && !posted[0].userInfo, "and goes out by name");
    }
    heard.clear();
    [center postNotificationName:SimPlaylistColumnsChangedNotification
                          object:nil
                        userInfo:@{SimPlaylistColumnsChangedSetKey: SimPlaylistColumnsChangedRows}];
    [center postNotificationName:SimPlaylistArtChangedNotification object:nil userInfo:@{SimPlaylistArtChangedKey: @"o:/\u00e9"}];
    CHECK(heard == std::vector<Notice>({Notice{.kind = Notice::Kind::Columns, .columns = Notice::Columns::Rows},
                                        Notice{.kind = Notice::Kind::Art, .cover = "o:/\u00e9"}}), "with the set and the cover");
    const std::vector<Notice> own = {Notice{.kind = Notice::Kind::Columns, .columns = Notice::Columns::List, .from = &heard},
                                     Notice{.kind = Notice::Kind::Art, .cover = "o:/\u00e9"}};
    heard.clear();
    [posted removeAllObjects];
    for (const Notice &notice : own) simplaylistNotices().post(notice);
    CHECK(heard == own, "a notice comes back as it went");
    CHECK([posted[0].userInfo[SimPlaylistColumnsChangedSetKey] isEqual:SimPlaylistColumnsChangedList] &&
              [posted[1].userInfo[SimPlaylistArtChangedKey] isEqual:@"o:/\u00e9"], "said by name too");
}

int main() {
    @autoreleasepool {
        testHub();
        struct Row {
            const char *what;
            NSDictionary *info;
            bool list, rows;
        };
        const Row table[] = {
            {"List's", @{SimPlaylistColumnsChangedSetKey: SimPlaylistColumnsChangedList}, true, false},
            {"Rows'", @{SimPlaylistColumnsChangedSetKey: SimPlaylistColumnsChangedRows}, false, true},
            {"no user info", nil, true, true},
            {"no key", @{@"other": @"rows"}, true, true},
            {"a set not known here", @{SimPlaylistColumnsChangedSetKey: @"grid"}, true, true},
            {"not a string", @{SimPlaylistColumnsChangedSetKey: @1}, true, true},
        };
        for (const Row &row : table) {
            g_context = row.what;
            NSNotification *post = [NSNotification notificationWithName:SimPlaylistColumnsChangedNotification
                                                                 object:nil
                                                               userInfo:row.info];
            CHECK_EQ((bool)SimPlaylistColumnsChangedIn(post, SimPlaylistColumnsChangedList), row.list, "about List");
            CHECK_EQ((bool)SimPlaylistColumnsChangedIn(post, SimPlaylistColumnsChangedRows), row.rows, "about Rows");
        }
    }
    TEST_MAIN_END();
}
