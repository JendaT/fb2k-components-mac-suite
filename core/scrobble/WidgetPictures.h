//
//  WidgetPictures.h
//  foo_jl_scrobble_mac
//
//  Covers and artists' pictures, downloaded and decoded for all widgets. Main thread.
//

#pragma once

#include "common/Collections.h"
#include "common/Geometry.h"
#include "common/Http.h"

JL_COMPONENT_BEGIN(scrobble)

/// The platform's own has the picture in it
struct WidgetPicture {
    explicit WidgetPicture(Size s) : size(s) {}
    virtual ~WidgetPicture() = default;
    const Size size;
};
using WidgetPicturePtr = std::shared_ptr<const WidgetPicture>;

class WidgetPictures {
public:
    /// The client it wants, for itself alone
    static HttpClientOptions httpOptions() { return {.userAgent = {}, .connectionsPerHost = 4, .cookies = true, .diskCache = true}; }
    static constexpr Millis kIdleTimeout{15000};

    /// On a worker thread. Nothing if the platform can't show it.
    using Decode = std::function<WidgetPicturePtr(const Bytes& file)>;
    WidgetPictures(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, Decode decode)
        : http_(std::move(http)), executor_(std::move(executor)), decode_(std::move(decode)) {}

    /// Null as long as there is none
    WidgetPicturePtr cached(const std::string& url);
    /// `done` comes later, and only if there is a picture. Two for one address are two downloads.
    void load(const std::string& url, std::function<void(const WidgetPicturePtr&)> done);

private:
    std::shared_ptr<HttpClient> http_;
    std::shared_ptr<Executor> executor_;
    Decode decode_;
    BoundedCache<std::string, WidgetPicturePtr> loaded_{100, 0};
    LifeToken life_;
};

JL_COMPONENT_END
