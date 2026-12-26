//
//  ArtLoader.h
//
//  Pictures for the browser's rows, from TIDAL's image server
//

#pragma once

#include "common/Collections.h"
#include "common/Executor.h"
#include "common/Http.h"
#include "tidal/BrowserState.h"
#include "tidal/TidalLog.h"
#include "tidal/TidalSourceMapping.h"
#include <map>
#include <mutex>
#include <set>

JL_COMPONENT_BEGIN(tidal)

/// The size to ask for: TIDAL has some only. Artists and playlists have no
/// 80 x 80, and asking for one gives 403.
constexpr int artSize(int size, ArtKind kind) {
    constexpr int kAlbum[] = {80, 160, 320, 640, 750, 1080}, kOther[] = {160, 320, 480};
    if (kind == ArtKind::Album) {
        for (const int step : kAlbum) {
            if (size <= step) return step;
        }
        return 1280;
    }
    for (const int step : kOther) {
        if (size <= step) return step;
    }
    return 750;
}

/// How long one may take, for clients that have these times of their own, and
/// how many come at once.
inline constexpr Millis kArtIdleTimeout{15000}, kArtTotalTimeout{30000};
inline constexpr int kArtConnections = 4;

/// `Picture` is the platform's, cheap to copy, and false when there is none. Any
/// thread.
template <class Picture> class ArtLoader {
public:
    /// The picture and its size in memory. Runs on the client's threads.
    using Decode = std::function<std::pair<Picture, std::size_t>(ByteView file)>;
    using Done = std::function<void(const Picture &picture)>;

    ArtLoader(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, Decode decode)
        : state_(std::make_shared<State>(std::move(http), std::move(executor), std::move(decode))) {}

    /// `done` runs on the main thread, never inside the call. A picture that
    /// could not be had is not asked for again in this run, and who asks for it
    /// later hears nothing.
    void load(const std::string &id, int size, ArtKind kind, Done done) const {
        const std::shared_ptr<State> &s = state_;
        const auto answer = [&s, &done](Picture picture) { s->executor->postMain([done = std::move(done), picture = std::move(picture)] { done(picture); }); };
        if (id.empty()) return answer(Picture{});
        const std::string key = keyOf(id, size, kind);
        const std::string url = coverUrl(id, artSize(artSize(size, kind), ArtKind::Album));
        if (url.empty()) {
            logDebug("Invalid cover ID rejected: " + id);
            return answer(Picture{});
        }
        {
            const std::lock_guard lock(s->mutex);
            if (const Picture *const kept = s->pictures.get(key)) return answer(*kept);
            if (s->failed.contains(key)) return;
            auto &waiting = s->waiting[key];
            waiting.push_back(std::move(done));
            if (waiting.size() > 1) return;
        }
        logDebug("AlbumArtCache: loading " + url);
        HttpRequest request;
        request.url = url;
        request.idleTimeout = kArtIdleTimeout;
        request.totalTimeout = kArtTotalTimeout;
        s->http->send(std::move(request), {}, [s, key](Result<HttpResponse> r) { s->arrived(key, std::move(r)); });
    }

    /// What load() with the same arguments has got; none if it isn't there yet.
    Picture kept(const std::string &id, int size, ArtKind kind) const {
        const std::lock_guard lock(state_->mutex);
        const Picture *const kept = state_->pictures.get(keyOf(id, size, kind));
        return kept ? *kept : Picture{};
    }

private:
    static std::string keyOf(const std::string &id, int size, ArtKind kind) { return id + "_" + std::to_string(artSize(artSize(size, kind), ArtKind::Album)); }

    struct State {
        State(std::shared_ptr<HttpClient> h, std::shared_ptr<Executor> e, Decode d) : http(std::move(h)), executor(std::move(e)), decode(std::move(d)) {}

        void arrived(const std::string &key, Result<HttpResponse> r) {
            std::pair<Picture, std::size_t> made{};
            if (!r) {
                const std::string_view reason = failureReason(r.error());
                logDebug("AlbumArtCache: download error: " + (reason.empty() ? r.error().message : std::string(reason)));
            } else if (r.value().status == 200) {
                made = decode(r.value().body);
            }
            std::vector<Done> waited;
            {
                const std::lock_guard lock(mutex);
                if (made.first) pictures.put(key, made.first, made.second);
                else failed.insert(key);
                waited = std::move(waiting[key]);
                waiting.erase(key);
            }
            executor->postMain([waited = std::move(waited), picture = std::move(made.first)] {
                for (const Done &done : waited) done(picture);
            });
        }

        const std::shared_ptr<HttpClient> http;
        const std::shared_ptr<Executor> executor;
        const Decode decode;
        std::mutex mutex;
        BoundedCache<std::string, Picture> pictures{500, 50 * 1024 * 1024};
        std::set<std::string> failed;
        std::map<std::string, std::vector<Done>> waiting;
    };
    const std::shared_ptr<State> state_;
};

JL_COMPONENT_END
