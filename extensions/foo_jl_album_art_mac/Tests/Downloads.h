//
//  Downloads.h
//  foo_jl_album_art_mac
//
//  The lightbox's downloads in PanelSaveTests, which the test answers.
//

#pragma once

#include "PanelUnderTest.h"
#include "ViewStory.h"

namespace downloads {

inline std::deque<std::string> urls;                               // of what waits, in step with http->waiting

inline std::vector<std::string> take() {
    std::vector<std::string> asked;
    for (const std::string &url : newRequests()) urls.push_back(asked.emplace_back(url.substr(1, url.size() - 2)));
    return asked;
}
inline void deliver(size_t n, const jl::SharedBytes &bytes, int status = 200) {
    answerRequest(bytes, n, status);
    urls.erase(urls.begin() + (long)n);
    fakes::settle();
}

// What has happened since. A download that is cancelled ends by itself, as in the system's client.
inline void write() {
    fakes::settle();
    std::vector<std::string> asked = take();
    for (size_t n = 0; n < http->waiting.size();) {
        if (!http->waiting[n].cancelled()) {
            ++n;
            continue;
        }
        fakes::note("ended: " + urls[n]);
        deliver(n, nullptr);
        for (std::string &url : take()) asked.push_back(std::move(url));
    }
    for (const std::string &url : asked) fakes::note("asks for " + url);
}

// The last one asked for. No bytes: it fails.
inline void answer(const jl::SharedBytes &bytes, int status = 200) {
    if (urls.empty()) printf("FAIL [%s] nothing was asked for\n", fakes::story.back().c_str()), exit(1);
    deliver(urls.size() - 1, bytes, status);
    write();
}

// The small pictures of a search, all of this width.
inline void answerThumbnails(int width) {
    const size_t before = urls.size();
    take();
    while (urls.size() > before) deliver(before, fakes::picture(width));
}

}  // namespace downloads
