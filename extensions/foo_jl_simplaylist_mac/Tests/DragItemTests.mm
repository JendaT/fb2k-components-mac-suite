//
//  DragItemTests.mm
//  foo_simplaylist_mac
//
//  What a reader gets from a track on a drag's pasteboard, directly and through a private pasteboard:
//  a promise asks what its URL is only when a URL type is read, and only once, and a write or a read
//  of the internal type doesn't ask. One drag's promises stop asking after a slow answer or none. The
//  resolver is injected, so no host. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm
// TEST_FRAMEWORKS: AppKit

#import "../src/UI/SimPlaylistDragItem.h"
#import "TestHarness.h"

namespace {

NSString *const kTextPath = @"/Volumes/name-1/Album 100%/a#1.flac";
NSString *const kRealPath = @"/Volumes/name/Album 100%/a#1.flac";

NSURL *urlOf(NSString *path) {
    return [NSURL fileURLWithPath:path isDirectory:NO];
}

struct Asks {
    int count = 0;
};

SimPlaylistDragItem *promiseAnswering(NSString *answer, Asks *asks) {
    SimPlaylistDragItem *item = [[SimPlaylistDragItem alloc] init];
    item.fileURL = urlOf(kTextPath);
    item.promisesFileURL = YES;
    item.pathAtRead = ^NSString * {
        asks->count++;
        return answer;
    };
    return item;
}

void testTypes() {
    g_context = "types and options";
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    Asks asks;
    SimPlaylistDragItem *item = promiseAnswering(kRealPath, &asks);
    NSArray *types = [item writableTypesForPasteboard:board];
    CHECK([types containsObject:NSPasteboardTypeFileURL], "the URL type is on offer");
    CHECK(![types containsObject:SimPlaylistPasteboardType], "and without its data, not the internal one");
    CHECK([item writingOptionsForType:NSPasteboardTypeFileURL pasteboard:board] == NSPasteboardWritingPromised, "a promise");
    CHECK_EQ(asks.count, 0, "asking for them doesn't ask for the path");

    item.internalData = [@"rows" dataUsingEncoding:NSUTF8StringEncoding];
    types = [item writableTypesForPasteboard:board];
    CHECK([types containsObject:NSPasteboardTypeFileURL], "with its data, the URL type still");
    CHECK([types containsObject:SimPlaylistPasteboardType], "and the internal one");
    CHECK([item writingOptionsForType:SimPlaylistPasteboardType pasteboard:board] == 0, "which isn't promised");
    [board releaseGlobally];
}

void testRead() {
    g_context = "a read, asked directly";
    Asks asks;
    SimPlaylistDragItem *item = promiseAnswering(kRealPath, &asks);
    NSData *rows = [@"rows" dataUsingEncoding:NSUTF8StringEncoding];
    item.internalData = rows;
    CHECK([[item pasteboardPropertyListForType:SimPlaylistPasteboardType] isEqual:rows], "the internal type is the data");
    CHECK_EQ(asks.count, 0, "and doesn't ask, so an in-app drop touches nothing");
    NSString *expected = urlOf(kRealPath).absoluteString;
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:expected], "the URL type is what the path turned out to be");
    CHECK_EQ(asks.count, 1, "asked once");
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:expected], "the same again");
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeURL] isEqual:expected], "and for another URL type");
    CHECK_EQ(asks.count, 1, "and remembered");
    CHECK([item.fileURL isEqual:urlOf(kTextPath)], "the types' URL stays");
}

void testNoAnswer() {
    g_context = "no answer";
    Asks asks;
    SimPlaylistDragItem *item = promiseAnswering(nil, &asks);
    NSString *text = urlOf(kTextPath).absoluteString;
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:text], "the text path stands");
    CHECK_EQ(asks.count, 1, "asked");
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:text], "the same again");
    CHECK_EQ(asks.count, 1, "and it isn't asked again");
}

void testPlain() {
    g_context = "not a promise";
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    SimPlaylistDragItem *item = [[SimPlaylistDragItem alloc] init];
    item.fileURL = urlOf(kTextPath);
    CHECK([item writingOptionsForType:NSPasteboardTypeFileURL pasteboard:board] == 0, "written as it is");
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:urlOf(kTextPath).absoluteString], "with its own URL, and nothing to ask");
    [board releaseGlobally];
}

void testThroughAPasteboard() {
    g_context = "through a pasteboard";
    Asks asks;
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    SimPlaylistDragItem *item = promiseAnswering(kRealPath, &asks);
    item.internalData = [@"rows" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([board writeObjects:@[item]], "written");
    CHECK_EQ(asks.count, 0, "a write doesn't ask");
    CHECK([[board dataForType:SimPlaylistPasteboardType] isEqual:item.internalData], "the internal type");
    CHECK_EQ(asks.count, 0, "and reading it doesn't either");
    NSURL *read = [board readObjectsForClasses:@[[NSURL class]] options:nil].firstObject;
    CHECK([read.path isEqualToString:kRealPath], "a reader gets the path it turned out to be");
    CHECK_EQ(asks.count, 1, "asked once");
    CHECK([[board stringForType:NSPasteboardTypeFileURL] isEqualToString:urlOf(kRealPath).absoluteString], "the same as a string");
    NSArray *names = [board propertyListForType:@"NSFilenamesPboardType"];
    CHECK([names.firstObject isEqual:kRealPath], "and for the type AppKit makes from it");
    CHECK_EQ(asks.count, 1, "with no more asking");

    // Several on one pasteboard, as a drag of several tracks has: each asks for its own.
    Asks first;
    Asks second;
    [board clearContents];
    NSArray *two = @[promiseAnswering(@"/Volumes/name/1.flac", &first), promiseAnswering(@"/Volumes/name/2.flac", &second)];
    CHECK([board writeObjects:two], "two");
    NSArray *both = [board readObjectsForClasses:@[[NSURL class]] options:nil];
    CHECK_EQ((int)both.count, 2, "two read");
    if (both.count == 2) {
        CHECK([[both[0] path] isEqualToString:@"/Volumes/name/1.flac"], "the first's");
        CHECK([[both[1] path] isEqualToString:@"/Volumes/name/2.flac"], "the second's");
    }
    CHECK_EQ(first.count, 1, "one ask each");
    CHECK_EQ(second.count, 1, "and for the other");
    [board releaseGlobally];
}

// A resolver for one drag, as the tests' promises share it: answers from a list, and can be slow at one of them.
SimPlaylistDragItem *promiseFrom(SimPlaylistDragReads *reads, NSString *text, NSString *_Nullable (^ask)(void)) {
    SimPlaylistDragItem *item = [[SimPlaylistDragItem alloc] init];
    item.fileURL = urlOf(text);
    item.promisesFileURL = YES;
    item.pathAtRead = ask;
    item.reads = reads;
    return item;
}

NSString *readPath(SimPlaylistDragItem *item) {
    NSString *string = [item pasteboardPropertyListForType:NSPasteboardTypeFileURL];
    return [NSURL URLWithString:string].path;
}

void testADragStopsAskingAfterNoAnswer() {
    g_context = "a drag's memory: no answer";
    __block int asked = 0;
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    NSString *(^resolver)(void) = ^NSString * {
        asked++;
        return nil;
    };
    SimPlaylistDragItem *one = promiseFrom(reads, @"/Volumes/name-1/1.flac", resolver);
    SimPlaylistDragItem *two = promiseFrom(reads, @"/Volumes/name-1/2.flac", resolver);
    CHECK([readPath(one) isEqualToString:@"/Volumes/name-1/1.flac"], "the first reads its text");
    CHECK_EQ(asked, 1, "and asked");
    CHECK([readPath(two) isEqualToString:@"/Volumes/name-1/2.flac"], "the second reads its own text");
    CHECK_EQ(asked, 1, "with nothing asked");
}

void testADragStopsAskingAfterASlowAnswer() {
    g_context = "a drag's memory: a slow answer";
    __block int asked = 0;
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] initWithSlowAfter:0.02];
    NSString *(^fast)(void) = ^NSString * {
        asked++;
        return [NSString stringWithFormat:@"/Volumes/name/fast%d.flac", asked];
    };
    NSString *(^slow)(void) = ^NSString * {
        asked++;
        usleep(40 * 1000);
        return @"/Volumes/name/slow.flac";
    };
    SimPlaylistDragItem *first = promiseFrom(reads, @"/Volumes/name-1/first.flac", fast);
    SimPlaylistDragItem *second = promiseFrom(reads, @"/Volumes/name-1/second.flac", fast);
    SimPlaylistDragItem *third = promiseFrom(reads, @"/Volumes/name-1/third.flac", slow);
    SimPlaylistDragItem *fourth = promiseFrom(reads, @"/Volumes/name-1/fourth.flac", fast);
    CHECK([readPath(first) isEqualToString:@"/Volumes/name/fast1.flac"], "a quick answer is used");
    CHECK([readPath(second) isEqualToString:@"/Volumes/name/fast2.flac"], "and the next is asked too");
    CHECK_EQ(asked, 2, "both asked");
    CHECK([readPath(third) isEqualToString:@"/Volumes/name/slow.flac"], "a slow answer is still an answer");
    CHECK_EQ(asked, 3, "asked");
    CHECK([readPath(fourth) isEqualToString:@"/Volumes/name-1/fourth.flac"], "the next reads its text");
    CHECK_EQ(asked, 3, "with nothing asked");
    CHECK([readPath(first) isEqualToString:@"/Volumes/name/fast1.flac"], "what was read stays");

    // Another drag starts over.
    SimPlaylistDragReads *next = [[SimPlaylistDragReads alloc] initWithSlowAfter:0.02];
    SimPlaylistDragItem *again = promiseFrom(next, @"/Volumes/name-1/again.flac", fast);
    CHECK([readPath(again) isEqualToString:@"/Volumes/name/fast4.flac"], "another drag asks");
}

void testHowSlowIsTooSlow() {
    g_context = "a drag's memory: by default";
    __block int asked = 0;
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    NSString *(^resolver)(void) = ^NSString * {
        asked++;
        usleep(asked == 1 ? 100 * 1000 : 550 * 1000);
        return @"/Volumes/name/a.flac";
    };
    readPath(promiseFrom(reads, @"/Volumes/name-1/1.flac", resolver));
    readPath(promiseFrom(reads, @"/Volumes/name-1/2.flac", resolver));
    CHECK_EQ(asked, 2, "0.1 s isn't too long");
    readPath(promiseFrom(reads, @"/Volumes/name-1/3.flac", resolver));
    CHECK_EQ(asked, 2, "over 0.5 s is");
}

void testAPasteboardOfPromisesOnAShareThatIsGone() {
    g_context = "a drag's memory: through a pasteboard";
    __block int asked = 0;
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    NSString *(^resolver)(void) = ^NSString * {
        asked++;
        return nil;
    };
    NSMutableArray *writers = [NSMutableArray array];
    for (int i = 0; i < 50; i++) {
        [writers addObject:promiseFrom(reads, [NSString stringWithFormat:@"/Volumes/name-1/%d.flac", i], resolver)];
    }
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    CHECK([board writeObjects:writers], "fifty");
    NSArray *read = [board readObjectsForClasses:@[[NSURL class]] options:nil];
    CHECK_EQ((int)read.count, 50, "fifty read");
    CHECK([[read.lastObject path] isEqualToString:@"/Volumes/name-1/49.flac"], "each with its own text");
    CHECK_EQ(asked, 1, "and the host asked once");
    [board releaseGlobally];
}

void testTheFirstTracksTwoWriters() {
    g_context = "the first track's two writers";
    Asks asks;
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    SimPlaylistDragItem *first = promiseAnswering(kRealPath, &asks);
    SimPlaylistDragItem *writer = [[SimPlaylistDragItem alloc] init];
    writer.fileURL = first.fileURL;
    writer.promisesFileURL = YES;
    writer.sameTrack = first;
    writer.internalData = [@"rows" dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *both = @[writer, first];
    CHECK([board writeObjects:both], "the drag's item, then the list");
    NSArray *read = [board readObjectsForClasses:@[[NSURL class]] options:nil];
    CHECK_EQ((int)read.count, 2, "both read");
    CHECK([[read.firstObject path] isEqualToString:kRealPath], "the drag's item has the path");
    CHECK([[read.lastObject path] isEqualToString:kRealPath], "and so does the list's");
    CHECK_EQ(asks.count, 1, "asked once between them");
    CHECK([[board dataForType:SimPlaylistPasteboardType] isEqual:writer.internalData], "the internal type is the drag's item's");
    [board releaseGlobally];
}

}  // namespace

int main() {
    @autoreleasepool {
        testTypes();
        testRead();
        testNoAnswer();
        testPlain();
        testThroughAPasteboard();
        testADragStopsAskingAfterNoAnswer();
        testADragStopsAskingAfterASlowAnswer();
        testHowSlowIsTooSlow();
        testAPasteboardOfPromisesOnAShareThatIsGone();
        testTheFirstTracksTwoWriters();
    }
    TEST_MAIN_END();
}
