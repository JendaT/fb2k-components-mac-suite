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
std::shared_ptr<jl::Executor> AlbumArtSharedExecutor(void) { return {std::shared_ptr<void>(), &fakes::executor()}; }
std::shared_ptr<jl::HttpClient> AlbumArtOnlineHttp(void) { return http; }

static void waitForDecodes() {
    for (const auto &lane : fakes::executor().lanes) {
        if (lane->waitIdle(jl::Millis(60000))) continue;
        printf("FAIL a decode never ends\n");
        exit(1);
    }
}

static std::vector<std::string> newRequests() { return std::exchange(http->asked, {}); }
static size_t cancelledRequests() { return std::ranges::count_if(http->waiting, [](const auto &token) { return token.cancelled(); }); }
static void answerRequest(const jl::SharedBytes &bytes) {
    http->fake.setAnswer([bytes](const jl::HttpRequest &) -> jl::Result<jl::HttpResponse> {
        if (!bytes) return jl::Error{jl::ErrorKind::Timeout, 0, ""};
        return jl::HttpResponse{.status = 200, .headers = {}, .finalUrl = {}, .body = *bytes};
    });
    if (!http->fake.deliver()) printf("FAIL no thumbnail was asked for\n"), exit(1);
    http->waiting.pop_front();
}
