#pragma once
#include "biography/ImageReplies.h"
#include "biography/MusicBrainzReply.h"
#include "biography/WikimediaReply.h"
#include "common/Http.h"
#include "common/Log.h"
JL_COMPONENT_BEGIN(biography)
struct ServiceKeys { std::string lastFm, fanartTv, audioDb; };

// Error.code of what a service couldn't answer. The message may be shown and never holds an address, since there are keys in
// some. Busy: too many requests, or out of service for the moment.
enum class Problem { Other, Network, InvalidReply, NotFound, Busy, Cancelled, Timeout, OtherArtist, NoId };

// Asks Last.fm, MusicBrainz, Wikimedia, Fanart.tv, TheAudioDB and Deezer. Done is called once: at once if there is nothing to ask for, else on any thread. A busy service and a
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
    void links(const std::string& mbid, const CancelToken& cancel, Done<ArtistLinks> done);

    void wikidata(const std::string& id, const CancelToken& cancel, Done<WikidataEntry> done);
    // NotFound if the article is about something else than this entry of Wikidata.
    void wikipediaIntro(const std::string& language, const std::string& title, const std::string& wikidataId, const CancelToken& cancel, Done<ArtistText> done);
    void commonsImages(const WikidataEntry& entry, const CancelToken& cancel, Done<std::vector<ArtistImage>> done);      // none found is no error

    void imagesFromFanartTv(const std::string& mbid, const CancelToken& cancel, Done<std::vector<ArtistImage>> done);
    void audioDb(const ArtistIdentity& who, const CancelToken& cancel, Done<AudioDbArtist> done);                        // by the ID, else by the name
    void deezer(const std::vector<std::string>& ids, const std::string& name, const CancelToken& cancel, Done<DeezerArtist> done);   // the first of these IDs, else by the name. Nobody found is no error

private:
    struct State;
    std::shared_ptr<State> state_;
};
JL_COMPONENT_END
