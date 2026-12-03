#import <Foundation/Foundation.h>
#include "TestHarness.h"
#include "../src/Core/AlbumItem.h"

static AlbumItem *Make(NSString *artist, NSString *name, NSString *year, NSArray<NSString *> *paths) {
    AlbumItem *a = [[AlbumItem alloc] init];
    a.artistName = artist; a.albumName = name; a.year = year;
    for (NSString *p in paths) {
        AlbumTrack *t = [[AlbumTrack alloc] init];
        t.path = p; t.title = @"t";
        [a.tracks addObject:t];
    }
    return a;
}

int main() {
    @autoreleasepool {
        g_context = "same album";
        AlbumItem *local  = Make(@"A", @"X", @"2020", @[@"/l/1.mp3", @"/l/2.mp3"]);
        AlbumItem *remote = Make(@"A", @"X", @"2020", @[@"bandcamp://track/1"]);
        AlbumItem *other  = Make(@"B", @"Y", @"2020", @[@"/o.mp3"]);

        CHECK_EQ(AlbumItemsIndexOfSameAlbum(@[other, local], local), 1, "finds itself");
        CHECK_EQ(AlbumItemsIndexOfSameAlbum(@[remote, local], local), 1, "same identity: shared path wins over first");
        CHECK_EQ(AlbumItemsIndexOfSameAlbum(@[local, remote], remote), 1, "remote edition found by its path");
        AlbumItem *copy = Make(@"A", @"X", @"2020", @[@"/l/1.mp3", @"bandcamp://track/2", @"/l/2.mp3"]);
        CHECK_EQ(AlbumItemsIndexOfSameAlbum(@[remote, copy], local), 1, "grown copy still shares paths");
        AlbumItem *noPaths = Make(@"A", @"X", @"2020", @[@"/z.mp3"]);
        CHECK_EQ(AlbumItemsIndexOfSameAlbum(@[remote, noPaths], local), 0, "no shared path: first with identity");
        CHECK_EQ(AlbumItemsIndexOfSameAlbum(@[other], local), NSNotFound, "not found");
        CHECK_EQ(AlbumItemsIndexOfSameAlbum(@[local], nil), NSNotFound, "nil target");
    }
    TEST_MAIN_END();
}
