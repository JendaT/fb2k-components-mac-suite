//
//  SimPlaylistNotificationsTests.mm
//  foo_simplaylist_mac
//
//  Which column set a ColumnsChanged post is about (SimPlaylistColumnsChangedIn, K3): the one it names, and both when it
//  names none, or one this build doesn't know. Run by Scripts/build.sh.
//

#import "../src/Core/SimPlaylistNotifications.h"
#import "TestHarness.h"

int main() {
    @autoreleasepool {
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
