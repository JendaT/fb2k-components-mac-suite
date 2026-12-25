#pragma once
#include "biography/ArtistSources.h"
#include "biography/BiographyStore.h"
#include <mutex>
JL_COMPONENT_BEGIN(biography)
// Finds an artist's biography: a kept one, else Last.fm's, with the id from MusicBrainz and the text from Wikipedia if they are missing.
// One at a time: the next lookup cancels the one before. Any thread.
class BiographyLookup {
public:
    // Errors: NotFound without a name, Cancelled, and Unreachable for all that Last.fm may answer, an unknown artist included.
    using Done = std::function<void(Result<Biography>)>;

    BiographyLookup(std::shared_ptr<ArtistSources> sources, std::shared_ptr<BiographyStore> store, std::shared_ptr<Executor> executor, std::shared_ptr<Log> log);
    ~BiographyLookup();                                            // on the main thread. Cancels; what has no answer yet gets none, even if it is on its way
    BiographyLookup(const BiographyLookup&) = delete;
    BiographyLookup& operator=(const BiographyLookup&) = delete;

    void start(const std::string& artist, bool renew, Done onMain);   // renew: Last.fm is asked even if a fresh one is kept. Never answered inside the call
    void cancel();

private:
    struct Request;
    struct State;
    const std::shared_ptr<State> state_;
    std::mutex mutex_;
    CancelToken current_;
};
JL_COMPONENT_END
