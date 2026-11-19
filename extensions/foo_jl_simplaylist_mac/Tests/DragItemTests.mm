//
//  DragItemTests.mm
//  foo_simplaylist_mac
//
//  What a reader gets from a track on a drag's pasteboard, directly and through a private pasteboard:
//  a promise asks what its URL is only when a URL type is read, and only once, and a write or a read
//  of the internal type doesn't ask. One drag's promises stop asking after a slow answer or none. With
//  no answer, the text path goes only if it names the track's file, and otherwise the track has no URL.
//  The resolver and that check are injected, so no host; the check a drag start makes is tested on a real file, past
//  the scope of the stats it was made from. A drag's one item, wrapped from its first file's writer, the archived
//  payload and the JL entity list (W10: kEntities only when set, never promised, read with no ask and no promise read,
//  on the plain item too when no file goes, K5), and the source the delegate gives a drag start. Run by Scripts/build.sh.
//
// TEST_DEPS: src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_FRAMEWORKS: AppKit
// By itself, after the other suites (run_tests.sh): an answer slower than 20 ms ends a drag's asking, so a quick one
// has to come in under that.
// TEST_RUN: alone

#import "../src/UI/SimPlaylistDragItem.h"
#include "../../../shared/jl_pasteboard.h"
#import "TestHarness.h"

#include <vector>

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

// FX5: with no answer, the text path is held to the track's file (dragPromise's textIsTheTrack, on the host's stats).
struct Checks {
    int count = 0;
    NSURL *lastAsked = nil;
};

SimPlaylistDragItem *promiseChecking(NSString *answer, BOOL isTheTrack, Asks *asks, Checks *checks) {
    SimPlaylistDragItem *item = promiseAnswering(answer, asks);
    item.textIsTheTrack = ^BOOL(NSURL *textURL) {
        checks->count++;
        checks->lastAsked = textURL;
        return isTheTrack;
    };
    return item;
}

void testNoAnswerChecksTheText() {
    g_context = "no answer, the text path checked";
    Asks asks;
    Checks checks;
    SimPlaylistDragItem *item = promiseChecking(nil, YES, &asks, &checks);
    NSString *text = urlOf(kTextPath).absoluteString;
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:text], "the track's file: the text path stands");
    CHECK_EQ(checks.count, 1, "checked once");
    CHECK([checks.lastAsked isEqual:urlOf(kTextPath)], "the text path is what's checked");
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:text], "the same again");
    CHECK_EQ(checks.count, 1, "and not checked again");
    CHECK_EQ(asks.count, 1, "nor asked");

    g_context = "no answer, the text path names another file";
    Asks asksOther;
    Checks checksOther;
    SimPlaylistDragItem *other = promiseChecking(nil, NO, &asksOther, &checksOther);
    other.internalData = [@"rows" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK([other pasteboardPropertyListForType:NSPasteboardTypeFileURL] == nil, "no URL for the track");
    CHECK([other pasteboardPropertyListForType:NSPasteboardTypeURL] == nil, "of any URL type");
    CHECK_EQ(checksOther.count, 1, "checked once");
    CHECK_EQ(asksOther.count, 1, "and asked once: no URL is remembered as an answer too");
    CHECK([[other pasteboardPropertyListForType:SimPlaylistPasteboardType] isEqual:other.internalData],
          "the internal type is still there, for a drop in the app");

    g_context = "an answer, the text path not checked";
    Asks asksAnswered;
    Checks checksAnswered;
    SimPlaylistDragItem *answered = promiseChecking(kRealPath, NO, &asksAnswered, &checksAnswered);
    CHECK([[answered pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:urlOf(kRealPath).absoluteString],
          "the resolver's path, as before");
    CHECK_EQ(checksAnswered.count, 0, "with nothing checked");
}

void testAPasteboardLeavesOutWhatIsNotTheTrack() {
    g_context = "through a pasteboard: a track whose text isn't its file is left out";
    __block int asked = 0;
    __block int checked = 0;
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    NSString *(^resolver)(void) = ^NSString * {
        asked++;
        return nil;
    };
    // After a remount, the text of every other track names a file that isn't the track's.
    NSMutableArray *writers = [NSMutableArray array];
    for (int i = 0; i < 10; i++) {
        SimPlaylistDragItem *item = [[SimPlaylistDragItem alloc] init];
        item.fileURL = urlOf([NSString stringWithFormat:@"/Volumes/name-1/%d.flac", i]);
        item.promisesFileURL = YES;
        item.pathAtRead = resolver;
        item.reads = reads;
        const BOOL isTheTrack = i % 2 == 0;
        item.textIsTheTrack = ^BOOL(NSURL *) {
            checked++;
            return isTheTrack;
        };
        [writers addObject:item];
    }
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    CHECK([board writeObjects:writers], "ten");
    // An item with no URL has empty data for its URL type: a reader gets an empty URL for it, which names no file. (AppKit's
    // list of file names leaves such an item out, and logs "An invalid URL was found on the pasteboard"; what Finder does
    // with it is untested.)
    NSArray *read = [board readObjectsForClasses:@[[NSURL class]] options:nil];
    CHECK_EQ((int)read.count, 10, "a reader gets an entry for each item");
    int files = 0;
    BOOL onlyEven = YES;
    for (NSURL *url in read) {
        if (!url.isFileURL || url.path.length == 0) continue;
        files++;
        if (url.lastPathComponent.stringByDeletingPathExtension.intValue % 2 != 0) onlyEven = NO;
    }
    CHECK_EQ(files, 5, "and a file for the five whose text is the track's file");
    CHECK(onlyEven, "and none of the others");
    NSArray<NSPasteboardItem *> *items = board.pasteboardItems;
    CHECK(items.count == 10 && [items[1] dataForType:NSPasteboardTypeFileURL].length == 0,
          "the second, whose text isn't the track's file, has no data for its URL");
    CHECK_EQ(asked, 1, "the host asked once, as the drag stops asking after no answer");
    CHECK_EQ(checked, 10, "each text checked, once");
    [board releaseGlobally];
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

void testWhenPromisesGo() {
    g_context = "when a drag's promises go";
    const double end = 1000;
    const struct {
        double now;
        double lastRead;
        double wait;
        const char *what;
    } rows[] = {
        {end, 0, 5, "no read: the grace, from the session's end"},
        {end + 5, 0, 0, "and then they go"},
        {end, end - 2, 5, "a read before the end changes nothing"},
        {end + 5, end + 3, 3, "a read after the end: the grace, from that read"},
        {end + 8, end + 3, 0, "and then they go"},
        {end + 110, end + 109, 4, "reads going on keep them"},
        {end + 119, end + 118, 1, "up to the limit"},
        {end + 120, end + 119.9, 0, "where they go, with a read just gone"},
        {end + 400, end + 399, -280, "and past it"},
    };
    for (const auto &row : rows) {
        CHECK_DOUBLE_EQ(dragPromiseRetractWait(row.now, end, row.lastRead), row.wait, row.what);
    }
}

// A read that took this long after the writer had answered: what AppKit's stat of the URL does on this thread.
void waitOnThisThread(double seconds) {
    usleep((useconds_t)(seconds * 1000 * 1000));
}

void drainMainQueue() {
    CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, false);
}

void testAReadRefreshesTheGrace() {
    g_context = "a read refreshes the grace";
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    NSString *(^resolver)(void) = ^NSString * { return nil; };
    SimPlaylistDragItem *first = promiseFrom(reads, @"/Volumes/name-1/1.flac", resolver);
    SimPlaylistDragItem *second = promiseFrom(reads, @"/Volumes/name-1/2.flac", resolver);
    first.internalData = [@"rows" dataUsingEncoding:NSUTF8StringEncoding];
    NSProcessInfo *process = [NSProcessInfo processInfo];

    CHECK_DOUBLE_EQ(reads.lastReadAt, 0.0, "nothing read");
    [first pasteboardPropertyListForType:SimPlaylistPasteboardType];
    drainMainQueue();
    CHECK_DOUBLE_EQ(reads.lastReadAt, 0.0, "and the internal type doesn't count, as it reaches no file");

    const double before = process.systemUptime;
    readPath(first);
    CHECK(reads.lastReadAt >= before, "a read counts when it's made");
    const double atRead = reads.lastReadAt;
    waitOnThisThread(0.03);
    CHECK_DOUBLE_EQ(reads.lastReadAt, atRead, "off the run loop, nothing has moved it");
    const double afterTheStat = process.systemUptime;
    drainMainQueue();
    CHECK(reads.lastReadAt >= afterTheStat, "and it counts from when main is free again, with AppKit's stat over");

    // With the drag asking nothing any more: a read still reaches the file.
    waitOnThisThread(0.01);
    const double later = process.systemUptime;
    readPath(second);
    drainMainQueue();
    CHECK(reads.lastReadAt >= later, "a read with the resolver out of it counts too");

    // The drag's item for the first track.
    SimPlaylistDragReads *other = [[SimPlaylistDragReads alloc] init];
    SimPlaylistDragItem *list = promiseFrom(other, @"/Volumes/name-1/1.flac", resolver);
    SimPlaylistDragItem *writer = [[SimPlaylistDragItem alloc] init];
    writer.fileURL = list.fileURL;
    writer.promisesFileURL = YES;
    writer.sameTrack = list;
    writer.reads = other;
    readPath(writer);
    CHECK(other.lastReadAt > 0, "the drag's own item counts");
}

// The check dragPromise gives a promise, made from stats whose scope ends before the read, as a drag start's local is gone
// by a drop. A block that kept a reference to them would read a dead stack slot, which this suite's ASan stops at.
void testTheTextCheckKeepsItsOwnStats() {
    g_context = "the text check keeps its own stats";
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
    CHECK([[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil],
          "the test's folder");
    NSString *file = [dir stringByAppendingPathComponent:@"track.flac"];
    const int64_t at = 1700000000;
    const long nanoseconds = 500000000;
    CHECK([[NSData dataWithBytes:std::string(100, 'x').data() length:100] writeToFile:file atomically:NO], "the test's file");
    const struct timespec times[2] = {{(time_t)at, nanoseconds}, {(time_t)at, nanoseconds}};
    CHECK_EQ(utimensat(AT_FDCWD, file.fileSystemRepresentation, times, 0), 0, "its time set");
    const uint64_t seenAt = simplaylist::kHostTimeAtUnixEpoch + (uint64_t)at * simplaylist::kHostTimeSecond + nanoseconds / 100;

    BOOL (^isTheTrack)(NSURL *) = nil;
    BOOL (^isAnother)(NSURL *) = nil;
    {
        const simplaylist::HostFileStats seen{100, seenAt};
        isTheTrack = simplaylist::textIsTheTrackByStats(seen);
    }
    {
        const simplaylist::HostFileStats other{101, seenAt};
        isAnother = simplaylist::textIsTheTrackByStats(other);
    }
    CHECK(isTheTrack(urlOf(file)), "the file the host saw, with the stats it was made from gone");
    CHECK(!isAnother(urlOf(file)), "and one made from another size isn't it: each has its own");
    CHECK(!isTheTrack(urlOf([dir stringByAppendingPathComponent:@"gone.flac"])), "nothing there isn't either");

    // As a drop has it: no answer, and the text read.
    Asks asks;
    SimPlaylistDragItem *item = promiseAnswering(nil, &asks);
    item.fileURL = urlOf(file);
    item.textIsTheTrack = isTheTrack;
    CHECK([readPath(item) isEqualToString:file], "a read with no answer has the text path");
    SimPlaylistDragItem *other = promiseAnswering(nil, &asks);
    other.fileURL = urlOf(file);
    other.textIsTheTrack = isAnother;
    CHECK([other pasteboardPropertyListForType:NSPasteboardTypeFileURL] == nil, "and with the other's, no URL");

    [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
}

// A drag's entity list as the drag source writes it (DragSourceBuilder.mm): one track per location, in order, from 0.
NSArray *entitiesFor(NSArray<NSString *> *locations, NSArray<NSNumber *> *subsongs) {
    std::vector<jl_pb::Entity> entities;
    for (NSUInteger at = 0; at < locations.count; at++) {
        jl_pb::Entity entity;
        entity.source = @"writer";
        entity.kind = @"track";
        entity.location = locations[at];
        entity.subsong = subsongs[at].unsignedIntValue;
        entity.ordinal = at;
        entities.push_back(entity);
    }
    return jl_pb::entitiesPlist(@"drag", entities);
}

// A payload as a drag start archives it (SimPlaylistDropPayload), and what a reader of the internal type gets back.
NSDictionary *aDragData() {
    return [SimPlaylistDropPayload dragDataWithSourcePlaylist:2
                                                    sourceRef:@"ref"
                                                      indices:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(3, 2)]
                                                        paths:@[@"/Volumes/name/3.flac", @"/Volumes/name/4.flac"]];
}

NSDictionary *payloadIn(NSData *data) {
    if (!data) return nil;
    NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSNumber class], [NSString class], nil];
    return [SimPlaylistDropPayload validatedInternalData:[NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:nil]];
}

void testTheFirstItemFromAURL() {
    g_context = "a drag's one item, from a URL";
    NSDictionary *dragData = aDragData();
    NSData *internal = [SimPlaylistDropPayload internalDataForDragData:dragData error:nil];
    CHECK(internal != nil, "the payload archives");
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    NSURL *first = urlOf(@"/Volumes/name/3.flac");
    NSArray *writers = @[first, urlOf(@"/Volumes/name/4.flac")];
    id<NSPasteboardWriting> made = [SimPlaylistDragItem firstItemForWriters:writers internalData:internal entitiesPlist:nil reads:reads];
    CHECK([(NSObject *)made isKindOfClass:[SimPlaylistDragItem class]], "a drag item");
    SimPlaylistDragItem *item = (SimPlaylistDragItem *)made;
    CHECK([item.fileURL isEqual:first], "with the first file's URL");
    CHECK(!item.promisesFileURL, "written as it is");
    CHECK(item.sameTrack == nil, "with no other writer to read");
    CHECK(item.reads == nil, "and no reads, as there's nothing to ask");
    CHECK([item.internalData isEqual:internal], "the internal data, as given");
    CHECK([[item pasteboardPropertyListForType:NSPasteboardTypeFileURL] isEqual:first.absoluteString], "the URL type is the first file's");

    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    CHECK([board writeObjects:@[item]], "written");
    CHECK([[board dataForType:SimPlaylistPasteboardType] isEqual:internal], "the internal type is the archive");
    CHECK([payloadIn([board dataForType:SimPlaylistPasteboardType]) isEqual:dragData], "which reads back as the payload");
    [board releaseGlobally];
}

void testTheFirstItemFromAPromise() {
    g_context = "a drag's one item, from a promise";
    NSData *internal = [SimPlaylistDropPayload internalDataForDragData:aDragData() error:nil];
    __block int asked = 0;
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    SimPlaylistDragItem *promise = promiseFrom(reads, kTextPath, ^NSString * {
        asked++;
        return kRealPath;
    });
    NSArray *writers = @[promise, urlOf(@"/Volumes/name/4.flac")];
    id<NSPasteboardWriting> made = [SimPlaylistDragItem firstItemForWriters:writers internalData:internal entitiesPlist:nil reads:reads];
    CHECK([(NSObject *)made isKindOfClass:[SimPlaylistDragItem class]], "a drag item");
    SimPlaylistDragItem *item = (SimPlaylistDragItem *)made;
    CHECK(item != promise, "of its own, beside the list's writer");
    CHECK([item.fileURL isEqual:promise.fileURL], "with the promise's text URL, for its types");
    CHECK(item.promisesFileURL, "a promise too");
    CHECK(item.sameTrack == promise, "that reads the promise's URL");
    CHECK(item.reads == reads && promise.reads == reads, "one reads instance for the drag");
    CHECK([item.internalData isEqual:internal], "the internal data, as given");
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    CHECK([item writingOptionsForType:NSPasteboardTypeFileURL pasteboard:board] == NSPasteboardWritingPromised, "its URL promised");
    CHECK([item writingOptionsForType:SimPlaylistPasteboardType pasteboard:board] == 0, "and the internal type not");

    [board clearContents];
    CHECK([board writeObjects:@[item]], "written");
    CHECK_EQ(asked, 0, "a write doesn't ask");
    CHECK([payloadIn([board dataForType:SimPlaylistPasteboardType]) isEqual:aDragData()], "the internal type reads back as the payload");
    CHECK_EQ(asked, 0, "and doesn't ask");
    CHECK([readPath(item) isEqualToString:kRealPath], "the URL is what the promise's path turned out to be");
    CHECK([readPath(promise) isEqualToString:kRealPath], "and the list's writer has the same");
    CHECK_EQ(asked, 1, "asked once between them");
    drainMainQueue();
    CHECK(reads.lastReadAt > 0, "and the drag's reads saw it");
    [board releaseGlobally];
}

void testTheFirstItemWithNoFile() {
    g_context = "a drag's one item, with no file";
    NSDictionary *dragData = aDragData();
    NSData *internal = [SimPlaylistDropPayload internalDataForDragData:dragData error:nil];
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    id<NSPasteboardWriting> made = [SimPlaylistDragItem firstItemForWriters:@[] internalData:internal entitiesPlist:nil reads:reads];
    CHECK([(NSObject *)made isKindOfClass:[NSPasteboardItem class]], "the internal data alone");
    CHECK([[(NSPasteboardItem *)made dataForType:SimPlaylistPasteboardType] isEqual:internal], "under the internal type");
    CHECK([payloadIn([(NSPasteboardItem *)made dataForType:SimPlaylistPasteboardType]) isEqual:dragData], "reading back as the payload");
    CHECK_EQ((int)[(NSPasteboardItem *)made types].count, 1, "and nothing else");

    CHECK([SimPlaylistDragItem firstItemForWriters:@[] internalData:nil entitiesPlist:nil reads:reads] == nil,
          "nothing when the payload didn't archive either: no drag");

    g_context = "a drag's one item, with no internal data";
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    id<NSPasteboardWriting> bare = [SimPlaylistDragItem firstItemForWriters:@[urlOf(kRealPath)] internalData:nil entitiesPlist:nil reads:reads];
    CHECK([(NSObject *)bare isKindOfClass:[SimPlaylistDragItem class]], "a file still goes");
    CHECK(![[bare writableTypesForPasteboard:board] containsObject:SimPlaylistPasteboardType], "with no internal type");
    [board releaseGlobally];
}

// W10 (D219, K5): the entity list on a drag's one item. Declared only when set, never promised, and read without asking
// the resolver or counting as a read of the promise, so it doesn't keep the promises on the pasteboard any longer.
void testEntitiesOnAnItem() {
    g_context = "the entity list on an item";
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    Asks asks;
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    SimPlaylistDragItem *item = promiseAnswering(kRealPath, &asks);
    item.reads = reads;
    item.internalData = [@"rows" dataUsingEncoding:NSUTF8StringEncoding];
    CHECK(![[item writableTypesForPasteboard:board] containsObject:jl_pb::kEntities], "not declared when not set");
    CHECK([item pasteboardPropertyListForType:jl_pb::kEntities] == nil, "nothing for it when not set");
    CHECK_EQ(asks.count, 0, "and nothing asked");

    Asks fresh;
    item = promiseAnswering(kRealPath, &fresh);
    item.reads = reads;
    item.internalData = [@"rows" dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *entities = entitiesFor(@[@"mac-volume://ab/1.flac", @"mac-volume://ab/2.cue"], @[@0, @2]);
    item.entitiesPlist = entities;
    NSArray *types = [item writableTypesForPasteboard:board];
    CHECK([types containsObject:jl_pb::kEntities], "declared when set");
    CHECK([types containsObject:NSPasteboardTypeFileURL] && [types containsObject:SimPlaylistPasteboardType],
          "beside the URL and the internal type, as before");
    CHECK([item writingOptionsForType:jl_pb::kEntities pasteboard:board] == 0, "not promised on a promise");
    CHECK([item writingOptionsForType:NSPasteboardTypeFileURL pasteboard:board] == NSPasteboardWritingPromised,
          "while the URL still is");
    CHECK([[item pasteboardPropertyListForType:jl_pb::kEntities] isEqual:entities], "the list, as set");
    drainMainQueue();
    CHECK_EQ(fresh.count, 0, "with nothing asked");
    CHECK_DOUBLE_EQ(reads.lastReadAt, 0.0, "and no read of the promise counted (K5)");

    SimPlaylistDragItem *plain = [[SimPlaylistDragItem alloc] init];
    plain.fileURL = urlOf(kTextPath);
    plain.entitiesPlist = entities;
    CHECK([plain writingOptionsForType:jl_pb::kEntities pasteboard:board] == 0, "nor on a URL written as it is");
    [board releaseGlobally];
}

// The drag's one item from a promise with the entities, through a pasteboard with the list's writers after it, as a drag
// of several tracks writes them: the item count is what it was, both URL reads hold, and the entities read back in order.
void testTheFirstItemWithEntities() {
    g_context = "a drag's one item with the entity list, from a promise";
    NSData *internal = [SimPlaylistDropPayload internalDataForDragData:aDragData() error:nil];
    __block int asked = 0;
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    SimPlaylistDragItem *promise = promiseFrom(reads, kTextPath, ^NSString * {
        asked++;
        return kRealPath;
    });
    NSURL *second = urlOf(@"/Volumes/name/4.flac");
    NSArray *writers = @[promise, second];
    NSArray *entities = entitiesFor(@[@"mac-volume://ab/3.flac", @"file:///Volumes/name/4.flac"], @[@0, @1]);
    id<NSPasteboardWriting> made = [SimPlaylistDragItem firstItemForWriters:writers
                                                               internalData:internal
                                                              entitiesPlist:entities
                                                                      reads:reads];
    CHECK([(NSObject *)made isKindOfClass:[SimPlaylistDragItem class]], "a drag item");
    SimPlaylistDragItem *item = (SimPlaylistDragItem *)made;
    CHECK([item.entitiesPlist isEqual:entities], "with the entities");
    CHECK(item.sameTrack == promise && item.promisesFileURL && [item.internalData isEqual:internal], "and the rest as before");
    CHECK(promise.entitiesPlist == nil, "on the drag's item only, not the list's writer");

    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    CHECK([board writeObjects:@[item]], "the drag's item written");
    CHECK([board writeObjects:writers], "then the list's");
    CHECK_EQ((int)board.pasteboardItems.count, 3, "the item count unchanged: the drag's item and one per file");
    CHECK([board.pasteboardItems[0].types containsObject:jl_pb::kEntities], "the entities on item 0");
    CHECK(![board.pasteboardItems[1].types containsObject:jl_pb::kEntities] &&
              ![board.pasteboardItems[2].types containsObject:jl_pb::kEntities],
          "and on no other");
    const std::optional<jl_pb::OrderedDrop> drop = jl_pb::readEntities(board);
    CHECK(drop.has_value(), "a reader finds them");
    if (drop) {
        checkArray(drop->locations, @[@"mac-volume://ab/3.flac", @"file:///Volumes/name/4.flac"], "the locations, in order");
        checkArray(drop->subsongs, @[@0, @1], "with their subsongs");
        CHECK(drop->allLocal && drop->rejected == 0, "all local, none left out");
    }
    CHECK_EQ(asked, 0, "reading them asks nothing");
    drainMainQueue();
    CHECK_DOUBLE_EQ(reads.lastReadAt, 0.0, "nor counts as a read of the promise");
    NSArray *read = [board readObjectsForClasses:@[[NSURL class]] options:nil];
    CHECK_EQ((int)read.count, 3, "both URL reads still hold: three entries");
    if (read.count == 3) {
        CHECK([[read[0] path] isEqualToString:kRealPath], "the drag's item has the promise's path");
        CHECK([[read[1] path] isEqualToString:kRealPath], "and so does the list's promise");
        CHECK([[read[2] path] isEqualToString:second.path], "and the URL its own");
    }
    CHECK_EQ(asked, 1, "asked once between them");
    CHECK([payloadIn([board dataForType:SimPlaylistPasteboardType]) isEqual:aDragData()], "the internal type as before");
    [board releaseGlobally];

    g_context = "a drag's one item with the entity list, from a URL";
    made = [SimPlaylistDragItem firstItemForWriters:@[second] internalData:internal entitiesPlist:entities reads:reads];
    CHECK([(NSObject *)made isKindOfClass:[SimPlaylistDragItem class]] &&
              [((SimPlaylistDragItem *)made).entitiesPlist isEqual:entities] && !((SimPlaylistDragItem *)made).promisesFileURL,
          "a drag item written as it is, with the entities");
}

// K5: a selection with no file to offer (remote tracks, or files that are missing) still carries the entity list, on the
// plain item with the internal data.
void testTheFirstItemWithNoFileHasTheEntities() {
    g_context = "a drag's one item with no file, with the entity list (K5)";
    NSData *internal = [SimPlaylistDropPayload internalDataForDragData:aDragData() error:nil];
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    NSArray *entities = entitiesFor(@[@"tidal://track/3", @"tidal://track/1", @"tidal://track/2"], @[@0, @0, @0]);
    id<NSPasteboardWriting> made = [SimPlaylistDragItem firstItemForWriters:@[] internalData:internal entitiesPlist:entities reads:reads];
    CHECK([(NSObject *)made isKindOfClass:[NSPasteboardItem class]], "the plain item");
    NSPasteboardItem *item = (NSPasteboardItem *)made;
    CHECK_EQ((int)item.types.count, 2, "two types");
    CHECK([[item dataForType:SimPlaylistPasteboardType] isEqual:internal], "the internal data");
    CHECK([[item propertyListForType:jl_pb::kEntities] isEqual:entities], "and the entities");

    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    CHECK([board writeObjects:@[item]], "written");
    const std::optional<jl_pb::OrderedDrop> drop = jl_pb::readEntities(board);
    CHECK(drop.has_value(), "a reader finds them");
    if (drop) {
        checkArray(drop->locations, @[@"tidal://track/3", @"tidal://track/1", @"tidal://track/2"], "in the drag's order");
        CHECK(!drop->allLocal, "not local");
    }
    [board releaseGlobally];

    CHECK([SimPlaylistDragItem firstItemForWriters:@[] internalData:nil entitiesPlist:entities reads:reads] == nil,
          "no internal data and no file: still no drag");
}

void testADragSource() {
    g_context = "a drag source";
    NSDictionary *dragData = aDragData();
    NSData *internal = [SimPlaylistDropPayload internalDataForDragData:dragData error:nil];
    SimPlaylistDragReads *reads = [[SimPlaylistDragReads alloc] init];
    NSArray *writers = @[urlOf(kRealPath)];
    NSObject *capture = [[NSObject alloc] init];
    NSArray *entities = entitiesFor(@[@"mac-volume://ab/3.flac"], @[@0]);
    SimPlaylistDragSource *source = [[SimPlaylistDragSource alloc] initWithDragData:dragData
                                                                       internalData:internal
                                                                      entitiesPlist:entities
                                                                        fileWriters:writers
                                                                              reads:reads
                                                                           promised:YES
                                                                            capture:capture];
    CHECK(source.dragData == dragData, "the payload, as given");
    CHECK(source.internalData == internal, "its archive");
    CHECK(source.entitiesPlist == entities, "the entity list");
    CHECK(source.fileWriters == writers, "the writers");
    CHECK(source.reads == reads, "the reads");
    CHECK(source.promised, "promised");
    CHECK(source.capture == capture, "and the capture");

    SimPlaylistDragSource *none = [[SimPlaylistDragSource alloc] initWithDragData:dragData
                                                                     internalData:nil
                                                                    entitiesPlist:nil
                                                                      fileWriters:@[]
                                                                            reads:reads
                                                                         promised:NO
                                                                          capture:nil];
    CHECK(none.internalData == nil && none.entitiesPlist == nil && none.capture == nil && !none.promised,
          "and with none of the optional parts");
}

}  // namespace

int main() {
    @autoreleasepool {
        testTypes();
        testRead();
        testNoAnswer();
        testNoAnswerChecksTheText();
        testAPasteboardLeavesOutWhatIsNotTheTrack();
        testPlain();
        testThroughAPasteboard();
        testADragStopsAskingAfterNoAnswer();
        testADragStopsAskingAfterASlowAnswer();
        testHowSlowIsTooSlow();
        testAPasteboardOfPromisesOnAShareThatIsGone();
        testTheFirstTracksTwoWriters();
        testWhenPromisesGo();
        testAReadRefreshesTheGrace();
        testTheTextCheckKeepsItsOwnStats();
        testTheFirstItemFromAURL();
        testTheFirstItemFromAPromise();
        testTheFirstItemWithNoFile();
        testEntitiesOnAnItem();
        testTheFirstItemWithEntities();
        testTheFirstItemWithNoFileHasTheEntities();
        testADragSource();
    }
    TEST_MAIN_END();
}
