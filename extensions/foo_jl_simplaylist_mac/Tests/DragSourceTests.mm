//
//  DragSourceTests.mm
//  foo_simplaylist_mac
//
//  What a drag of tracks carries (Integration/DragSourceBuilder.h), against a foobar2000 of the test's own: which tracks have
//  a path, which files go as they are, as promises or not at all, and the entity list for another component's drop.
//
// TEST_CFLAGS: -I@PROJECT@/Tests/FakeSdkHost
// TEST_DEPS: src/Integration/DragSourceBuilder.mm src/UI/SimPlaylistDragItem.mm src/UI/SimPlaylistDropPayload.mm
// TEST_DEPS: ../../core/simplaylist/fb2k/SDKGuard.cpp ../../core/simplaylist/fb2k/SdkPlaylists.cpp ../../core/simplaylist/fb2k/TitleFormatHelper.cpp ../../core/simplaylist/fb2k/TrackImport.cpp
// TEST_FRAMEWORKS: AppKit
//

#import "../src/Core/PlaylistCommands.h"
#import "../src/Integration/DragSourceBuilder.h"
#import "../src/UI/SimPlaylistDragItem.h"
#include "../src/fb2k_sdk.h"
#include "../../../shared/jl_pasteboard.h"
#include "common/tests/Fakes.h"
#include "fb2k/SdkServices.h"
#include "simplaylist/ComponentNames.h"
#include "simplaylist/fb2k/SdkPlaylists.h"
#include "../src/Core/CoreNames.h"
#import "TestHarness.h"

#include <sys/stat.h>

using namespace simplaylist;

void fake_host::called(const char *) {}
namespace {
std::vector<std::string> g_console;
}
void fake_host::console(const std::string &line) { g_console.push_back(line); }
JL_BEGIN
namespace fb2kx {
bool guarded(const char *where, const std::function<void()> &f) noexcept {
    try {
        f();
        return true;
    } catch (...) {
        g_console.push_back(where);
        return false;
    }
}
}  // namespace fb2kx
JL_END

@implementation SimPlaylistDragCapture {
    simplaylist::DragCapture _capture;
}
- (instancetype)initWithCapture:(simplaylist::DragCapture)capture {
    self = [super init];
    if (self) _capture = std::move(capture);
    return self;
}
- (const simplaylist::DragCapture &)capture { return _capture; }
@end

namespace {

struct Host final : SdkPlaylists {
    using SdkPlaylists::SdkPlaylists;
    bool browsingOn() override { return false; }
    PlaylistRole roleAt(t_size) override { return PlaylistRole::None; }
    bool playFromBrowserAt(t_size, size_t) override { return false; }
    void queueTracksAt(t_size, const std::vector<size_t> &) override {}
    bool showAt(t_size, const std::vector<size_t> &) override { return false; }
};

SimPlaylistDragCapture *captureOf(const std::vector<std::string> &paths, const std::vector<uint32_t> &subsongs) {
    static jl::ManualExecutor executor;
    static jl::ShutdownGate gate;
    static QuitGateOf<jl::ShutdownGate> quit(gate);
    static SortJobs sorts(executor, quit, nullptr);
    static const SdkPlaylists::Services services{quit, sorts, [] { return false; }, nullptr, nullptr};
    DragCapture capture;
    capture.tracks = Host(services).tracksFromLocations(paths, subsongs);
    return [[SimPlaylistDragCapture alloc] initWithCapture:std::move(capture)];
}
NSURL *urlOf(id writer) {
    return [writer isKindOfClass:NSURL.class] ? writer : ((SimPlaylistDragItem *)writer).fileURL;
}

}  // namespace

int main() {
    @autoreleasepool {
        char real[PATH_MAX];  // with no link on the way: Foundation gives /var for /private/var
        NSString *folder = [@(realpath(NSTemporaryDirectory().fileSystemRepresentation, real)) stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *there = [folder stringByAppendingPathComponent:@"a b.flac"], *link = [folder stringByAppendingPathComponent:@"link.flac"];
        [[@"x" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:there atomically:NO];
        [NSFileManager.defaultManager createSymbolicLinkAtPath:link withDestinationPath:there error:nil];
        const std::string file = std::string("file://") + there.UTF8String, linked = std::string("file://") + link.UTF8String,
                          missing = std::string("file://") + folder.UTF8String + "/none.flac";
        const std::string volume = "mac-volume://A1/v.flac", unknown = "mac-volume://B2/w.flac", cloud = "tidal://track/7";

        fake_host::displayPaths[volume] = there.UTF8String;
        struct stat info;
        stat(there.fileSystemRepresentation, &info);
        const uint64_t modified = kHostTimeAtUnixEpoch + (uint64_t)info.st_mtimespec.tv_sec * kHostTimeSecond +
                                  (uint64_t)info.st_mtimespec.tv_nsec / 100;
        // After a track that's left out, so a place that slipped would take another's.
        fake_host::stats[volume] = {(uint64_t)info.st_size, modified};
        fake_host::stats[linked] = {999, modified};

        g_context = "a drag";
        SimPlaylistDragCapture *capture =
            captureOf({file, "file:///bad\xff.flac", missing, cloud, linked, unknown, volume}, {0, 1, 2, 3, 4, 5, 6});
        SimPlaylistDragSource *source =
            buildDragSource([NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 7)], capture, 4, @"REF", true, true);
        NSArray *paths = @[@(file.c_str()), @(missing.c_str()), @(cloud.c_str()), @(linked.c_str()), @(unknown.c_str()), @(volume.c_str())];
        CHECK([source.dragData[@"paths"] isEqual:paths], "every path that is text");
        CHECK([source.dragData[@"indices"] count] == 7 && [source.dragData[@"sourcePlaylist"] isEqual:@4] &&
                  [source.dragData[@"sourceRef"] isEqual:@"REF"], "the playlist's part");
        CHECK(source.capture == capture && source.internalData != nil, "the capture and the archive");
        CHECK(g_console == std::vector<std::string>{"[SimPlaylist] DRAG START: sourcePlaylist=4, indices=7, paths=6"}, "its line");

        CHECK_EQ(source.fileWriters.count, 3, "the missing, the cloud and the unplaced one have no file");
        if (source.fileWriters.count == 3) {
            CHECK([source.fileWriters[0] isKindOfClass:NSURL.class] && [urlOf(source.fileWriters[0]).path isEqual:there], "a file as it is");
            SimPlaylistDragItem *second = (SimPlaylistDragItem *)source.fileWriters[1], *third = (SimPlaylistDragItem *)source.fileWriters[2];
            CHECK([second isKindOfClass:SimPlaylistDragItem.class] && second.promisesFileURL && [urlOf(second).path isEqual:link],
                  "one behind a link is promised");
            CHECK([third isKindOfClass:SimPlaylistDragItem.class] && third.promisesFileURL && [urlOf(third).path isEqual:there],
                  "and one by its volume");
            CHECK(source.promised && second.reads == source.reads && third.reads == source.reads, "with the drag's reads");
            CHECK(third.textIsTheTrack(urlOf(third)) && !second.textIsTheTrack(urlOf(second)), "each with its own track's stats");
        }

        g_context = "its entities";
        CHECK_EQ(source.entitiesPlist.count, 6, "one a path");
        const std::string guid = componentGuidText();
        const std::vector<uint32_t> subsongs{0, 2, 3, 4, 5, 6};
        NSMutableSet *drags = [NSMutableSet set];
        for (NSUInteger at = 0; at < source.entitiesPlist.count && at < 6; at++) {
            NSDictionary *entity = source.entitiesPlist[at];
            NSMutableDictionary *rest = [entity mutableCopy];
            for (NSString *key in entity) {
                if ([entity[key] isKindOfClass:NSString.class] && [entity[key] length] == 36 && ![entity[key] isEqual:@(guid.c_str())]) {
                    [drags addObject:entity[key]];
                    [rest removeObjectForKey:key];
                }
            }
            jl_pb::Entity want;
            want.source = @(guid.c_str());
            want.kind = @"track";
            want.location = paths[at];
            want.subsong = subsongs[at];
            want.ordinal = at;
            NSMutableDictionary *expected = [jl_pb::entitiesPlist(drags.anyObject ?: @"", {want})[0] mutableCopy];
            [expected removeObjectsForKeys:[expected allKeysForObject:drags.anyObject ?: @""]];
            CHECK([rest isEqual:expected], "what it says");
        }
        CHECK_EQ(drags.count, 1, "one drag's id");

        g_context = "entities given";
        NSArray *two = @[@"tidal://track/1", @"tidal://track/2"];
        CHECK(dragTrackEntities(@"S", @"track", two, {0, 0}, @[@"", @"id2"]).count == 2, "with ids");
        const auto same = [](NSDictionary *entity, NSString *identifier) { return [entity.allValues containsObject:identifier]; };
        CHECK(same(dragTrackEntities(@"S", @"track", two, {0, 0}, @[@"", @"id2"])[1], @"id2"), "its id");
        CHECK(!dragTrackEntities(@"S", @"track", two, {0}, nil) && !dragTrackEntities(@"S", @"track", two, {0, 0}, @[@"1"]) &&
                  !dragTrackEntities(@"S", @"track", @[], {}, nil), "none if they don't match, or for nothing");

        g_context = "no capture";
        source = buildDragSource([NSIndexSet indexSetWithIndex:1], nil, -1, nil, false, false);
        CHECK(!source.dragData[@"paths"] && [source.dragData[@"indices"] count] == 0 && !source.entitiesPlist &&
                  source.fileWriters.count == 0 && !source.promised && !source.capture, "the playlist's part alone");
        source = buildDragSource([NSIndexSet indexSetWithIndex:1], captureOf({"file:///bad\xff"}, {0}), 0, nil, true, false);
        CHECK(!source.entitiesPlist && source.fileWriters.count == 0, "a capture with no path that is text");
        CHECK_EQ(g_console.size(), 1, "nothing said without its setting");
        [NSFileManager.defaultManager removeItemAtPath:folder error:nil];
    }
    TEST_MAIN_END();
}
