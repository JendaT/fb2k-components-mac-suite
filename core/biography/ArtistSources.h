#pragma once
#include "biography/ArtistIdentity.h"
#include "biography/ArtistImage.h"
#include "biography/Biography.h"
#include "common/Http.h"
#include "common/Log.h"
JL_COMPONENT_BEGIN(biography)
struct ServiceKeys { std::string lastFm, fanartTv, audioDb; };

// Error.code of what a service couldn't answer. The message may be shown and never holds an address, since there are keys in
// some. Busy: too many requests, or out of service for the moment.
enum class Problem { Other, Network, InvalidReply, NotFound, Busy, Cancelled, Timeout, OtherArtist, NoId };

// What a service that is asked by name has, and whose it is, if it says so.
struct NamedImages { std::vector<ArtistImage> images; std::optional<std::string> mbid; };

// Asks the six services. Done is called once: at once if there is nothing to ask for, else on any thread. A busy service and a
// lost connection are asked again before that, see RetryRule.
// When this is destroyed, what has been sent goes on, and what still waits ends as Cancelled when its turn comes.
class ArtistSources {
public:
    template <class T> using Done = std::function<void(Result<T>)>;

    // The client sends the user agent; it is asked for by name in MusicBrainz's rules.
    ArtistSources(std::shared_ptr<HttpClient> http, Executor& executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, ServiceKeys keys);

    void lastFmBiography(const std::string& artist, const CancelToken& cancel, Done<Biography> done);
    // At MusicBrainz. What comes is described in MusicBrainzReply.h.
    void namesakes(const std::string& name, const CancelToken& cancel, Done<std::vector<Namesake>> done);
    void artistsOnRelease(const std::string& releaseId, const CancelToken& cancel, Done<std::vector<Namesake>> done);
    void artistsByAlbum(const std::string& name, const std::string& album, const CancelToken& cancel, Done<std::vector<Namesake>> done);
    void lookUpWikidataId(const std::string& mbid, const CancelToken& cancel, Done<std::optional<std::string>> done);
    void wikipediaText(const std::string& wikidataId, const CancelToken& cancel, Done<std::string> done);                 // never empty
    void imagesFromFanartTv(const std::string& mbid, const CancelToken& cancel, Done<std::vector<ArtistImage>> done);
    void imagesFromAudioDb(const std::string& artist, const CancelToken& cancel, Done<NamedImages> done);
    void imagesFromDeezer(const std::string& artist, const CancelToken& cancel, Done<std::vector<ArtistImage>> done);     // none found is no error

private:
    struct State;
    std::shared_ptr<State> state_;
};
JL_COMPONENT_END
