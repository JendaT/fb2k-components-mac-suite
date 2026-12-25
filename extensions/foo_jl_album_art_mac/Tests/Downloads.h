//
//  Downloads.h
//  foo_jl_album_art_mac
//
//  The lightbox's downloads in PanelSaveTests, which the test answers.
//

#pragma once

#include "PanelUnderTest.h"
#include "ViewStory.h"

@interface StoryDownload : NSURLProtocol
@end

namespace downloads {

struct Download {
    std::string url;
    StoryDownload *protocol;
    CFRunLoopRef loop;
    bool answered = false, stopped = false, told = false;
};
inline std::mutex mutex;
inline std::vector<std::shared_ptr<Download>> all;
inline size_t written = 0;

inline void write() {
    fakes::settle();
    story::turnFor(0.15);                                          // the system's threads
    std::lock_guard lock(mutex);
    for (const auto &d : all) if (d->stopped && !std::exchange(d->told, true)) fakes::note("ended: " + d->url);
    for (; written < all.size(); ++written) fakes::note("asks for " + all[written]->url);
}

// The last one asked for. No bytes: it fails.
inline void answer(const jl::SharedBytes &bytes, int status = 200) {
    std::shared_ptr<Download> d;
    {
        std::lock_guard lock(mutex);
        for (const auto &each : all) if (!each->answered && !each->stopped) d = each;
        if (!d) printf("FAIL [%s] nothing was asked for\n", fakes::story.back().c_str()), exit(1);
        d->answered = true;
    }
    CFRunLoopPerformBlock(d->loop, kCFRunLoopCommonModes, ^{
        id<NSURLProtocolClient> client = d->protocol.client;
        if (!bytes) {
            [client URLProtocol:d->protocol didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil]];
            return;
        }
        NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:d->protocol.request.URL statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:@{}];
        [client URLProtocol:d->protocol didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
        [client URLProtocol:d->protocol didLoadData:jl::data(bytes)];
        [client URLProtocolDidFinishLoading:d->protocol];
    });
    CFRunLoopWakeUp(d->loop);
    write();
}

inline void install() { [NSURLProtocol registerClass:StoryDownload.class]; }

}  // namespace downloads

@implementation StoryDownload
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    auto d = std::make_shared<downloads::Download>();
    d->url = jl::str(self.request.URL.absoluteString);
    d->protocol = self;
    d->loop = CFRunLoopGetCurrent();
    std::lock_guard lock(downloads::mutex);
    downloads::all.push_back(d);
}
- (void)stopLoading {
    std::lock_guard lock(downloads::mutex);
    for (const auto &d : downloads::all) if (d->protocol == self && !d->answered) d->stopped = true;
}
@end
