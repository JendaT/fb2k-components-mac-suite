#pragma once
#include "biography/ArtistChoices.h"
#include "biography/ArtistSources.h"
#include "biography/ArtistStore.h"
JL_COMPONENT_BEGIN(biography)
// Finds out who a track's artist is. The first of these that has an answer counts:
//   1. the user's choice, or else the ID in the tags
//   2. what was found before for the name and the album
//   3. the release's ID in the tags, and the artist of that name on it
//   4. MusicBrainz's artists of that name. If there are several, the album decides, else the best one is a guess
//   5. if there are none, the same for the first part of the credit
// Any thread.
class ArtistFinder {
public:
    // Called one or more times, never inside find(), on a thread of its own: with what is known so far, and with last for the
    // final answer. An error is always the last one, and what was told before it still holds. NotFound: the name stands for nobody.
    using Found = std::function<void(const Result<ArtistIdentity>& who, bool last)>;

    ArtistFinder(std::shared_ptr<ArtistSources> sources, std::shared_ptr<ArtistStore> store, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock,
                 std::shared_ptr<Log> log);
    ArtistFinder(const ArtistFinder&) = delete;                    // when it ends, nobody hears anything more
    ArtistFinder& operator=(const ArtistFinder&) = delete;

    // An older guess than keepFor is told and then looked at again; 0: whatever was found before, too.
    void find(const ArtistQuery& query, std::chrono::hours keepFor, const CancelToken& cancel, Found found, const ArtistChoices::Choice& choice = {});
    // For ten minutes after a failure MusicBrainz isn't asked for that name, and the same error is given at once. This ends it.
    void forgetFailures();

private:
    struct Request;
    struct State;
    const std::shared_ptr<State> state_;
};
JL_COMPONENT_END
