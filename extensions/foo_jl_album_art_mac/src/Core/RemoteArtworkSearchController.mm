//
//  RemoteArtworkSearchController.mm
//  foo_jl_album_art_mac
//

#import "RemoteArtworkSearchController.h"
#include "Bridge.h"

using namespace jl::album_art;

@implementation RemoteArtworkSearchController {
    std::shared_ptr<ArtworkSearch> _search;
}

- (instancetype)initWithSources:(ArtworkSources)sources
                       executor:(std::shared_ptr<jl::Executor>)executor
                         online:(std::function<bool()>)online
                            log:(std::shared_ptr<jl::Log>)log {
    self = [super init];
    if (self) {
        __weak RemoteArtworkSearchController *weakSelf = self;
        _search = std::make_shared<ArtworkSearch>(std::move(sources), std::move(executor), std::move(online), std::move(log), SearchEvents{
            .started = [weakSelf] { [weakSelf.delegate searchDidStart]; },
            .progress = [weakSelf](const std::string &text) { [weakSelf.delegate searchDidUpdateProgress:jl::ns(text)]; },
            .found = [weakSelf](const std::vector<RemoteArtwork> &artwork) {
                NSMutableArray<ArtworkResult *> *results = [NSMutableArray arrayWithCapacity:artwork.size()];
                for (const RemoteArtwork &a : artwork) [results addObject:[[ArtworkResult alloc] initWithArtwork:a]];
                [weakSelf.delegate searchDidFindResults:results];
            },
            .failed = [weakSelf](const SourceError &error) {
                [weakSelf.delegate searchDidFailWithError:[NSError errorWithDomain:ArtworkFetchErrorDomain
                                                                              code:(NSInteger)error.code
                                                                          userInfo:@{NSLocalizedDescriptionKey: jl::ns(error.message)}]];
            },
            .completed = [weakSelf] { [weakSelf.delegate searchDidComplete]; }});
    }
    return self;
}

- (void)searchForArtworkWithMetadata:(TrackMetadata *)metadata { _search->search(metadata.info); }
- (void)cancel { _search->cancel(); }

@end
