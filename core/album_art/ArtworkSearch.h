#pragma once

#include "album_art/AlbumProof.h"
#include "album_art/OnlineSources.h"
#include "common/Log.h"

JL_COMPONENT_BEGIN(album_art)

// What a search tells, always from the main thread and never from inside a call.
struct SearchEvents {
    std::function<void()> started;
    std::function<void(const std::string& text)> progress;         // "Searching iTunes, Deezer", then "3 images found"
    // All so far, in order, those of other albums last. Again after each source and after a comparison that changed something.
    // Nothing but other albums is told only at the end.
    std::function<void(const std::vector<RemoteArtwork>& artwork)> found;
    // In words for the user: nothing was found, or the search couldn't start, or some of the sources didn't answer. Then there
    // may be pictures all the same, and only found may come after it.
    std::function<void(const SourceError& error)> failed;
};

inline constexpr Millis kSearchTimeout{45000}, kSourceBudget{35000};   // for all, and for each source

struct OnlineSearch {
    virtual ~OnlineSearch() = default;
    virtual void search(const TrackInfo& track) = 0;               // ends the one before without a word
    // The album of the track that is searched for, once, whenever it is known; without it nothing is proved. None: it isn't
    // known what the album is. Nothing happens if no search is on.
    virtual void setAlbum(std::optional<AlbumFacts> album) = 0;
    virtual void cancel() = 0;                                     // no event comes after it
};

// Asks all sources at once and puts together what they find. Owned by a shared_ptr; main thread.
class ArtworkSearch final : public OnlineSearch, public std::enable_shared_from_this<ArtworkSearch> {
public:
    using MakeSources = std::function<ArtworkSources()>;           // new ones for each search
    ArtworkSearch(MakeSources makeSources, std::shared_ptr<Executor> executor, std::function<bool()> online, std::shared_ptr<Log> log, SearchEvents events);
    ~ArtworkSearch() override { cancel(); }

    void search(const TrackInfo& track) override;
    void setAlbum(std::optional<AlbumFacts> album) override;
    void cancel() override;
    bool searching() const { return searching_; }

private:
    void post(Task t);
    void postIfCurrent(Task t);
    void refuse(ArtworkError code, const char* message);
    void take(std::size_t source, std::vector<RemoteArtwork> artwork, const std::optional<SourceError>& error);
    void prove(std::size_t answer);
    void replace(std::size_t answer, std::vector<RemoteArtwork> artwork);
    void timeOut();
    void postSettle();
    void settle();
    void tell();
    std::optional<SourceError> verdict() const;
    std::vector<RemoteArtwork> sorted() const;

    struct Answer { std::size_t source; std::vector<RemoteArtwork> artwork; };
    struct Failure { std::string service; ArtworkError code; };

    const MakeSources makeSources_;
    const std::shared_ptr<Executor> executor_;
    const std::function<bool()> online_;
    const std::shared_ptr<Log> log_;
    const SearchEvents events_;

    ArtworkSources sources_;                                       // that this search asks
    bool searching_ = false;
    std::uint64_t generation_ = 0;                                 // goes up with each start and cancel: what belongs to an older one is dropped
    std::vector<std::string> pending_;                             // names of the sources that haven't answered
    std::vector<Failure> failures_;
    std::vector<Answer> answers_;                                  // in the order of arrival
    AlbumFacts album_;                                             // at first from the track alone
    bool albumKnown_ = false;                                      // or known that it isn't
    std::size_t proofs_ = 0;                                       // under way
    std::uint64_t settles_ = 0;                                    // posted
    std::optional<bool> told_;                                     // once it is told how it ended: whether there were only other albums
    TimerToken timeout_;
};

JL_COMPONENT_END
