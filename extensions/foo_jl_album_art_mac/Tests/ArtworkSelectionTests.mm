//
//  ArtworkSelectionTests.mm
//  foo_jl_album_art_mac
//
//  Unit tests for ArtworkSelection: "Save Selected" must save the picture the
//  user sees or ticked, never the one shown before it.
//

#import "TestHarness.h"
#import "../src/Core/ArtworkSelection.h"

static ArtworkResult *MakeResult(NSString *name, RemoteArtworkType type) {
    NSString *base = [@"https://x/" stringByAppendingString:name];
    return [[ArtworkResult alloc] initWithSourceIdentifier:@"test"
                                                sourceName:@"Test"
                                              thumbnailURL:[NSURL URLWithString:[base stringByAppendingString:@"-t.jpg"]]
                                         fullResolutionURL:[NSURL URLWithString:[base stringByAppendingString:@".jpg"]]
                                                resolution:CGSizeZero
                                               artworkType:type];
}

static NSNumber *const kFront = @(RemoteArtworkTypeFront);
static NSNumber *const kBack = @(RemoteArtworkTypeBack);

static void testTickBeforeLoading(void) {
    TEST_CONTEXT("tick before the picture has loaded");
    ArtworkResult *a = MakeResult(@"a", RemoteArtworkTypeFront);
    ArtworkResult *b = MakeResult(@"b", RemoteArtworkTypeFront);
    ArtworkSelection *s = [[ArtworkSelection alloc] init];
    [s showResult:a];
    [s setShownImage:@"A"];
    [s tickShown:NO];
    [s showResult:b];
    CHECK_NIL(s.shownImage, "the previous picture is gone at once");
    [s tickShown:YES];
    CHECK_EQ(s.chosenResults.count, 0u, "nothing to tick yet");
    [s setShownImage:@"B"];
    [s tickShown:YES];
    CHECK_STR_EQ(s.chosenImages[kFront], @"B", "B's own picture");
}

static void testTickFollowsTheScreen(void) {
    TEST_CONTEXT("the first tick follows the screen");
    ArtworkResult *a = MakeResult(@"a", RemoteArtworkTypeFront);
    ArtworkResult *b = MakeResult(@"b", RemoteArtworkTypeFront);
    ArtworkSelection *s = [[ArtworkSelection alloc] init];
    [s showResult:a];
    CHECK_TRUE(s.shownIsTicked, "the picture opened first is ticked");
    CHECK_EQ(s.chosenResults.count, 0u, "but not saved before it has loaded");
    [s setShownImage:@"A"];
    CHECK_STR_EQ(s.chosenImages[kFront], @"A", "A on screen");
    [s showResult:b];
    CHECK_TRUE(s.shownIsTicked, "B ticked");
    CHECK_EQ(s.chosenResults.count, 0u, "A isn't saved while B loads");
    [s setShownImage:nil];
    CHECK_EQ(s.chosenResults.count, 0u, "nor when B fails");
    [s setShownImage:@"B"];
    CHECK_TRUE([s.chosenResults[kFront] isEqual:b], "B on screen, B saved");
    CHECK_STR_EQ(s.chosenImages[kFront], @"B", "with its picture");
}

static void testHandPickedStays(void) {
    TEST_CONTEXT("a tick by hand stays");
    ArtworkResult *a = MakeResult(@"a", RemoteArtworkTypeFront);
    ArtworkResult *b = MakeResult(@"b", RemoteArtworkTypeFront);
    ArtworkSelection *s = [[ArtworkSelection alloc] init];
    [s showResult:a];
    [s setShownImage:@"A"];
    [s tickShown:NO];
    [s tickShown:YES];
    [s showResult:b];
    [s setShownImage:@"B"];
    CHECK_FALSE(s.shownIsTicked, "browsing doesn't tick B");
    CHECK_STR_EQ(s.chosenImages[kFront], @"A", "A stays");
    [s tickShown:YES];
    CHECK_STR_EQ(s.chosenImages[kFront], @"B", "until B is ticked");
    [s tickShown:NO];
    CHECK_EQ(s.chosenImages.count, 0u, "unticked, nothing is left");
}

static void testTypes(void) {
    TEST_CONTEXT("one per type");
    ArtworkResult *front = MakeResult(@"front", RemoteArtworkTypeFront);
    ArtworkResult *back = MakeResult(@"back", RemoteArtworkTypeBack);
    ArtworkSelection *s = [[ArtworkSelection alloc] init];
    [s showResult:front];
    [s setShownImage:@"F"];
    [s showResult:back];
    [s setShownImage:@"K"];
    CHECK_FALSE(s.shownIsTicked, "another type isn't ticked by looking at it");
    [s tickShown:YES];
    CHECK_EQ(s.chosenResults.count, 2u, "front and back");
    CHECK_STR_EQ(s.chosenImages[kFront], @"F", "front");
    CHECK_STR_EQ(s.chosenImages[kBack], @"K", "back");
    [s showResult:front];
    CHECK_STR_EQ(s.chosenImages[kFront], @"F", "still there while it loads again");
    [s showResult:nil];
    CHECK_FALSE(s.shownIsTicked, "nothing shown");
    CHECK_EQ(s.chosenResults.count, 2u, "an empty filter keeps the ticks");
}

int main(void) {
    @autoreleasepool {
        testTickBeforeLoading();
        testTickFollowsTheScreen();
        testHandPickedStays();
        testTypes();
    }
    return test_summary("ArtworkSelectionTests");
}
