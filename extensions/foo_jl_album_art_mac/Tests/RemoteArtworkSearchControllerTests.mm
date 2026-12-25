//
//  RemoteArtworkSearchControllerTests.mm
//  foo_jl_album_art_mac
//
//  What RemoteArtworkSearchController adds to jl::album_art::ArtworkSearch: the
//  values as Objective-C objects, a weak delegate and its own end. The search
//  itself is tested in core/album_art/tests/ArtworkSearchTests.cpp.
//

#import "TestHarness.h"
#import "../src/Core/RemoteArtworkSearchController.h"
#include "common/tests/Fakes.h"

using namespace jl::album_art;

namespace {

struct FakeSource final : ArtworkSource {
    const char *id() const override { return "alpha"; }
    const char *name() const override { return "Älpha"; }
    void search(const TrackInfo &track, Done done) override { asked = track; end = std::move(done); }
    void cancel() override { ++cancels; }
    TrackInfo asked;
    Done end;
    int cancels = 0;
};

struct NoLog final : jl::Log {
    void line(std::string_view) override {}
};

}  // namespace

@interface LoggingDelegate : NSObject <RemoteArtworkSearchDelegate>
@property (nonatomic, strong) NSMutableArray<NSString *> *log;
@property (nonatomic, strong) NSArray<ArtworkResult *> *results;
@property (nonatomic, strong) NSError *error;
@end

@implementation LoggingDelegate
- (instancetype)init { if ((self = [super init])) _log = [NSMutableArray array]; return self; }
- (void)searchDidStart { [self.log addObject:@"start"]; }
- (void)searchDidUpdateProgress:(NSString *)message { [self.log addObject:message]; }
- (void)searchDidFindResults:(NSArray<ArtworkResult *> *)results { [self.log addObject:@"found"]; self.results = results; }
- (void)searchDidFailWithError:(NSError *)error { [self.log addObject:@"failed"]; self.error = error; }
- (void)searchDidComplete { [self.log addObject:@"complete"]; }
- (NSString *)text { return [self.log componentsJoinedByString:@"|"]; }
@end

static TrackMetadata *TestMetadata(NSString *album) {
    return [[TrackMetadata alloc] initWithArtist:@"Artist" albumArtist:@"" album:album title:@"Title" musicBrainzReleaseID:@"id"
                       musicBrainzReleaseGroupID:nil discogsReleaseID:nil trackPath:nil];
}

static void testCallbacks(void) {
    TEST_CONTEXT("callbacks");
    const auto source = std::make_shared<FakeSource>();
    const auto executor = std::make_shared<jl::ManualExecutor>();
    RemoteArtworkSearchController *controller = [[RemoteArtworkSearchController alloc] initWithSources:{source} executor:executor online:[] { return true; } log:std::make_shared<NoLog>()];
    LoggingDelegate *delegate = [[LoggingDelegate alloc] init];
    controller.delegate = delegate;

    [controller searchForArtworkWithMetadata:TestMetadata(@"Album")];
    CHECK_TRUE(source->asked.albumArtist == "Artist" && source->asked.album == "Album" && source->asked.releaseId == "id", "the track");
    source->end({{.sourceId = "alpha", .sourceName = "Älpha", .thumbnailUrl = "https://x/t%20.jpg", .fullUrl = "https://x/f%20.jpg", .resolution = {1200, 1100},
                  .type = RemoteType::Back, .imageHash = {}, .variants = {"Vinyl"}}}, std::nullopt);
    executor->runMain();
    CHECK_STR_EQ(delegate.text, @"start|Searching Älpha|found|1 images found|complete", "in order");
    ArtworkResult *result = delegate.results.firstObject;
    CHECK_STR_EQ(result.sourceIdentifier, @"alpha", "source");
    CHECK_STR_EQ(result.fullResolutionURL.absoluteString, @"https://x/f%20.jpg", "full link");
    CHECK_STR_EQ(result.thumbnailURL.absoluteString, @"https://x/t%20.jpg", "thumbnail link");
    CHECK_STR_EQ(result.typeDescription, @"Back Cover (Vinyl)", "type");
    CHECK_STR_EQ(result.resolutionDescription, @"1200x1100", "resolution");
    CHECK_NIL(delegate.error, "no error");

    [delegate.log removeAllObjects];
    [controller searchForArtworkWithMetadata:TestMetadata(@"")];
    executor->runMain();
    CHECK_STR_EQ(delegate.text, @"failed", "refused");
    CHECK_STR_EQ(delegate.error.domain, ArtworkFetchErrorDomain, "domain");
    CHECK_EQ(delegate.error.code, ArtworkFetchErrorInvalidMetadata, "code");
    CHECK_STR_EQ(delegate.error.localizedDescription, @"Missing artist or album", "text");

    [delegate.log removeAllObjects];
    [controller searchForArtworkWithMetadata:TestMetadata(@"Album")];
    [controller cancel];
    executor->runMain();
    CHECK_EQ(source->cancels, 1, "cancelled");
    CHECK_STR_EQ(delegate.text, @"", "silent after a cancel");
}

static void testLifetimes(void) {
    TEST_CONTEXT("lifetimes");
    const auto source = std::make_shared<FakeSource>();
    const auto executor = std::make_shared<jl::ManualExecutor>();
    __weak RemoteArtworkSearchController *weakController = nil;
    __weak LoggingDelegate *weakDelegate = nil;
    @autoreleasepool {
        RemoteArtworkSearchController *controller = [[RemoteArtworkSearchController alloc] initWithSources:{source} executor:executor online:[] { return true; } log:std::make_shared<NoLog>()];
        weakController = controller;
        @autoreleasepool {
            LoggingDelegate *delegate = [[LoggingDelegate alloc] init];
            weakDelegate = delegate;
            controller.delegate = delegate;
            [controller searchForArtworkWithMetadata:TestMetadata(@"Album")];
        }
        CHECK_NIL(weakDelegate, "the delegate isn't kept");
        executor->runMain();
    }
    CHECK_NIL(weakController, "a running search doesn't keep the controller");
    source->end({}, std::nullopt);
    executor->advance(jl::Millis(60000));
}

int main(void) {
    @autoreleasepool {
        testCallbacks();
        testLifetimes();
    }
    return test_summary("RemoteArtworkSearchControllerTests");
}
