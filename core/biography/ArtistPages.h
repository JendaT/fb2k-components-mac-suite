#pragma once
#include "biography/ArtistFinder.h"
#include "biography/ArtistPage.h"
#include "biography/BiographyRules.h"
JL_COMPONENT_BEGIN(biography)
// Puts an artist's page together: what is kept at once, then what each source answers. One for all panels, which share the lookup
// of an artist that several show. Main thread.
//
// The sources that know IDs are asked once it is known who the artist is: TheAudioDB, Fanart.tv and, on the way over MusicBrainz's
// links and Wikidata, Wikipedia and Wikimedia Commons. Last.fm and Deezer are asked by the name at once, but what they say waits
// until MusicBrainz has said whether several artists share the name, for three seconds at most; TheAudioDB is asked by the name
// if there is no ID by then, or nothing under it. MusicBrainz's links also tell which of Last.fm's and Deezer's pages it is. Then:
//   nobody shares it   it shows
//   several do         only Last.fm's text, as the last resort and with a note; no pictures
//   not known          it shows with a note, pictures only while there are none that were found by ID
// Last.fm's text may say itself that several share it. Pictures by name wait for it, within the same three seconds.
// What was found by the ID of a near miss (ArtistIdentity) has that note too.
// Failures are never kept. What failed is asked again when the network is back, now and then while the page is shown, and
// after ten minutes if it is shown anew.
class ArtistPages {
public:
    using Told = std::function<void(const ArtistPage&)>;           // each time the page is another one, never inside a call

    ArtistPages(std::shared_ptr<ArtistSources> sources, std::shared_ptr<ArtistStore> store, std::shared_ptr<ArtistChoices> choices, std::shared_ptr<Reachability> network,
                std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log, Rules rules = {});
    ~ArtistPages();
    ArtistPages(const ArtistPages&) = delete;
    ArtistPages& operator=(const ArtistPages&) = delete;

    // Resetting the token ends the interest, and the lookup with the last one. The token may outlive this.
    [[nodiscard]] TimerToken show(const ArtistQuery& query, Told told);
    void setRules(const Rules& rules);                             // for the pages that are shown, too: asks only for what is new
    ArtistChoices& choices() const;
    void choicesChanged();                                         // after a change of them: finds out anew who it is where that was chosen
    // Those that MusicBrainz knows by this name, or by the first part of it that is somebody's. told is called once, never inside
    // the call; resetting the token ends it.
    [[nodiscard]] TimerToken namesakes(const std::string& name, std::function<void(const Result<std::vector<Namesake>>&)> told);
    void refresh(const std::string& artistKey);                    // asks everybody again about an artist that is shown: ArtistPage::who.key()

private:
    struct Entry;
    struct State;
    const std::shared_ptr<State> state_;
};
JL_COMPONENT_END
