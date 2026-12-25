//
//  Scrobbler.h
//  foo_jl_scrobble_mac
//
//  The whole component without its views, made once by the platform
//

#pragma once

#include <algorithm>

#include "common/Services.h"
#include "scrobble/ArtistImages.h"
#include "scrobble/PlaybackWatcher.h"
#include "scrobble/StreakCache.h"
#include "scrobble/StreakDiscovery.h"
#include "scrobble/WidgetPictures.h"

JL_COMPONENT_BEGIN(scrobble)

class Scrobbler {
public:
    /// The client it wants. Requests to Last.fm's API and pages name their user agent themselves.
    static HttpClientOptions httpOptions() { return {.userAgent = {}, .connectionsPerHost = 0, .cookies = true, .diskCache = true}; }
    struct Parts {
        std::shared_ptr<HttpClient> serviceHttp;    // with ServiceHttp::httpOptions(), for the services other than Last.fm's kind
        std::function<std::shared_ptr<QueueFile>(const std::string& name)> queueFile;
        ApiKeys keys;                               // for Last.fm
        AuthFlow::Host host;
        ClientInfo client;
    };
    /// Of the services: clock, calendar, executor, http, settings, secrets, prompts and log
    Scrobbler(const Services& s, const Parts& p)
        : settings(s.settings), api(s.http, s.executor, LastFmEndpoint::lastFm(p.keys)), artistImages(s.http, s.executor),
          streaks(api, settings, s.clock, s.calendar, s.executor), auth(api, s.http, s.executor, s.secrets, p.host),
          serviceHttp(p.serviceHttp, s.executor),
          accounts({settings, serviceHttp, s.http, s.secrets, s.clock, s.executor, s.prompts, s.log, p.host, p.client, api, auth}, p.queueFile),
          playback(accounts, s.clock, s.executor, s.log), log(s.log), clock(s.clock), calendar(s.calendar), executor(s.executor) {}
    Scrobbler(const Scrobbler&) = delete;
    Scrobbler& operator=(const Scrobbler&) = delete;

    ScrobbleSettings settings;
    LastFmApi api;                                  // this and what follows, up to auth: Last.fm's, for the widget too
    ArtistImages artistImages;
    StreakDiscovery streaks;
    AuthFlow auth;
    ServiceHttp serviceHttp;
    Accounts accounts;
    PlaybackWatcher playback;
    std::shared_ptr<Log> log;
    std::shared_ptr<Clock> clock;
    std::shared_ptr<LocalCalendar> calendar;
    std::shared_ptr<Executor> executor;

    /// The streak as all widgets show it
    StreakCache streak;
    /// The pictures of all widgets. The platform makes them before its first widget.
    std::shared_ptr<WidgetPictures> pictures;
    /// The preferences have stored one of Settings::kShownAtOnce: its key
    ObserverList<std::string_view> settingChanged;
    /// For every key that the preferences have stored. The widgets are told of those they show.
    void settingStored(std::string_view key) {
        if (std::ranges::any_of(Settings::kShownAtOnce, [key](const char* one) { return key == one; })) settingChanged.notify(key);
    }
};

/// The one of this process. The platform's side defines it and makes the object at the first call, on the main thread.
Scrobbler& scrobbler();

JL_COMPONENT_END
