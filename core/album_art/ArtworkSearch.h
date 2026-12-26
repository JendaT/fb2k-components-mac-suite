#pragma once

#include "album_art/OnlineSources.h"
#include "common/Log.h"

#include <set>

JL_COMPONENT_BEGIN(album_art)

// What a search tells, always from the main thread and never from inside a call.
struct SearchEvents {
    std::function<void()> started;
    std::function<void(const std::string& text)> progress;         // "Searching iTunes, Deezer", then "3 images found"
    std::function<void(const std::vector<RemoteArtwork>& artwork)> found;   // all so far, in order; again after each source
    // The last event, in words for the user: nothing was found, or the search couldn't start, or some of the sources didn't
    // answer. Then there may be pictures all the same.
    std::function<void(const SourceError& error)> failed;
};

inline constexpr Millis kSearchTimeout{45000}, kSourceBudget{35000};   // for all, and for each source

struct OnlineSearch {
    virtual ~OnlineSearch() = default;
    virtual void search(const TrackInfo& track) = 0;               // ends the one before without a word
    virtual void cancel() = 0;                                     // no event comes after it
};

// Asks all sources at once and puts together what they find. Owned by a shared_ptr; main thread.
class ArtworkSearch final : public OnlineSearch, public std::enable_shared_from_this<ArtworkSearch> {
public:
    using MakeSources = std::function<ArtworkSources()>;           // new ones for each search
    ArtworkSearch(MakeSources makeSources, std::shared_ptr<Executor> executor, std::function<bool()> online, std::shared_ptr<Log> log, SearchEvents events);
    ~ArtworkSearch() override { cancel(); }

    void search(const TrackInfo& track) override;
    void cancel() override;
    bool searching() const { return searching_; }

private:
    void post(Task t);
    void postIfCurrent(Task t);
    void refuse(ArtworkError code, const char* message);
    void take(const std::string& source, const std::vector<RemoteArtwork>& artwork, const std::optional<SourceError>& error);
    void timeOut();
    void end();
    std::optional<SourceError> verdict() const;
    std::vector<RemoteArtwork> sorted() const;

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
    std::vector<RemoteArtwork> artwork_;                           // in the order of arrival
    std::set<std::string> links_;
    TimerToken timeout_;
};

JL_COMPONENT_END
