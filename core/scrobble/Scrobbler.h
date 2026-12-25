//
//  Scrobbler.h
//  foo_jl_scrobble_mac
//
//  The whole component without its views, made once by the platform
//

#pragma once

#include "common/Services.h"
#include "scrobble/ArtistImages.h"
#include "scrobble/PlaybackWatcher.h"
#include "scrobble/StreakDiscovery.h"

JL_COMPONENT_BEGIN(scrobble)

class Scrobbler {
public:
    /// Of the services: clock, calendar, executor, http, settings, secrets and log
    Scrobbler(const Services& s, std::shared_ptr<QueueFile> queueFile, ApiKeys keys, AuthFlow::Host host)
        : settings(s.settings), api(s.http, s.executor, std::move(keys)), artistImages(s.http, s.executor),
          streaks(api, settings, s.clock, s.calendar, s.executor), auth(api, s.http, s.executor, s.secrets, std::move(host)),
          queue(s.clock, s.executor, std::move(queueFile)), submitter(api, auth, queue, settings, s.clock, s.executor, s.log),
          playback(submitter, s.clock, s.executor, s.log), log(s.log) {}
    Scrobbler(const Scrobbler&) = delete;
    Scrobbler& operator=(const Scrobbler&) = delete;

    ScrobbleSettings settings;
    LastFmApi api;
    ArtistImages artistImages;
    StreakDiscovery streaks;
    AuthFlow auth;
    QueueStore queue;
    Submitter submitter;
    PlaybackWatcher playback;
    std::shared_ptr<Log> log;
};

/// The one of this process. The platform's side defines it and makes the object at the first call, on the main thread.
Scrobbler& scrobbler();

JL_COMPONENT_END
