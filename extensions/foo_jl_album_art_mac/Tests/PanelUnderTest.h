//
//  PanelUnderTest.h
//  foo_jl_album_art_mac
//
//  The controller itself for AlbumArtControllerTests, and how the test gets at
//  its decodes, its network and its thumbnails.
//

#pragma once

#include "PanelFakes.h"
#include "../src/Core/ArtFetchQueue.h"
#include "../src/UI/AlbumArtController.mm"
#include "album_art/fb2k/HostPanel.cpp"
#include "common/tests/Fakes.h"

@protocol HasMenu
- (NSMenu *)contextMenu;
@end

JL_COMPONENT_BEGIN(album_art)
// As HostExecutor.mm, whose executor is a fake here
void postFetch(Task fetch) {
    const auto kept = std::make_shared<const Task>(std::move(fetch));
    AlbumArtRunFetch(^{ (*kept)(); });
}
JL_COMPONENT_END

// FakeHttp, which doesn't say what was cancelled
struct ThumbnailHttp final : jl::HttpClient {
    void send(jl::HttpRequest request, jl::CancelToken cancel, jl::HttpDone done) override {
        asked.push_back("'" + request.url + "'");
        waiting.push_back(cancel);
        fake.send(std::move(request), std::move(cancel), std::move(done));
    }
    jl::Result<jl::HttpResponse> sendAndWait(jl::HttpRequest request, const std::function<bool()> &aborted) override { return fake.sendAndWait(std::move(request), aborted); }
    jl::FakeHttp fake;
    std::vector<std::string> asked;
    std::deque<jl::CancelToken> waiting;
};
static const auto http = std::make_shared<ThumbnailHttp>();

bool AlbumArtOnline(void) { return fakes::online; }
inline int preferencesOpened = 0;
void AlbumArtOpenPreferences(void) { ++preferencesOpened; }
std::shared_ptr<jl::album_art::PictureLoader> AlbumArtPictureLoader(void) {
    return std::make_shared<jl::album_art::PictureLoader>(http, std::shared_ptr<jl::Executor>(std::shared_ptr<void>(), &fakes::executor()), jl::makeImageCodec());
}
struct PanelLog final : jl::Log {
    void line(std::string_view text) override { CHECK_TRUE(text.find('/') == text.npos, "no path in the system's log"); }
};
std::shared_ptr<jl::Log> AlbumArtLog(void) { return std::make_shared<PanelLog>(); }

inline void waitForDecodes() {
    for (const auto &lane : fakes::executor().lanes) {
        if (lane->waitIdle(jl::Millis(60000))) continue;
        printf("FAIL a decode never ends\n");
        exit(1);
    }
}

inline std::vector<std::string> newRequests() { return std::exchange(http->asked, {}); }
inline size_t cancelledRequests() { return std::ranges::count_if(http->waiting, [](const auto &token) { return token.cancelled(); }); }
// The nth that waits.
inline void answerRequest(const jl::SharedBytes &bytes, size_t n = 0, int status = 200) {
    http->fake.setAnswer([bytes, status](const jl::HttpRequest &) -> jl::Result<jl::HttpResponse> {
        if (!bytes) return jl::Error{jl::ErrorKind::Timeout, 0, ""};
        return jl::HttpResponse{.status = status, .headers = {}, .finalUrl = {}, .body = *bytes};
    });
    if (!http->fake.deliver(n)) printf("FAIL no picture was asked for\n"), exit(1);
    http->waiting.erase(http->waiting.begin() + (long)n);
}

namespace fakes {

// Until no worker, decode or block for main is under way, but for the fetches
// that wait for their answer. A block may start another, so many times over: a
// save goes from the main thread to its lane and back for each of its steps.
inline void settle() {
    for (int round = 0; round < 16; round++) {
        const auto start = std::chrono::steady_clock::now();
        for (;;) {
            size_t waiting;
            {
                std::lock_guard lock(fetchMutex);
                waiting = inside.size();
            }
            if (executor().posted == 0 && jl::album_art::hostShutdownGate().waitForDrain(jl::Millis(0)) == waiting) break;
            if (std::chrono::steady_clock::now() - start > std::chrono::seconds(60)) {
                printf("FAIL a fetch neither waits nor ends\n");
                exit(1);
            }
            usleep(200);
        }
        waitForDecodes();
        __block BOOL reached = NO;
        dispatch_async(dispatch_get_main_queue(), ^{ reached = YES; });
        while (!reached) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 1, true);
    }
    std::lock_guard lock(fetchMutex);
    for (const std::string &what : std::exchange(arrived, {})) note(what);
}

inline std::shared_ptr<Fetch> fetchAt(size_t n) {
    std::lock_guard lock(fetchMutex);
    if (n >= inside.size()) {
        printf("FAIL [%s] there is no fetch %zu\n", story.back().c_str(), n);
        exit(1);
    }
    return inside[n];
}
inline void end(size_t n = 0) {
    const auto fetch = fetchAt(n);
    {
        std::lock_guard lock(fetchMutex);
        inside.erase(inside.begin() + (long)n);
    }
    fetch->finish();
    settle();
}

}  // namespace fakes
