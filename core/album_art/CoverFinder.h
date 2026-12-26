#pragma once

#include "album_art/AlbumProof.h"
#include "album_art/OnlineSources.h"
#include "album_art/PictureLoader.h"
#include "common/Log.h"

JL_COMPONENT_BEGIN(album_art)

struct FoundCover { RemoteArtwork artwork; Picture picture; };
struct RejectedCover { RemoteArtwork artwork; std::string why; };
struct FinderResult {
    std::optional<FoundCover> cover;
    bool everySourceAnswered = false;                              // false also if a cover was proved but couldn't be loaded: another day may bring it
    std::optional<Match> best;                                     // of all that was offered, the cover included
    std::vector<RejectedCover> rejected;                           // of each source that had none to take, its best one
};

// Why a picture isn't good enough as a cover, or nothing. smallest: of the shorter side.
std::optional<std::string> coverFlaw(const Picture& picture, int smallest);

// Finds a front cover that nobody has to look at: only of an album that is Exact or Proved. Asks one source after the other and
// stops at the first cover of kLarge. If there is none, it is the largest one. Owned by a shared_ptr; main thread.
class CoverFinder final : public std::enable_shared_from_this<CoverFinder> {
public:
    static constexpr double kLarge = 1000;                         // pixels of the shorter side
    static constexpr Millis kSourceTime{90000};                    // for each source, with its track lists and pictures
    using MakeSources = std::function<ArtworkSources()>;           // new ones for each album
    using Done = std::function<void(FinderResult result)>;

    CoverFinder(MakeSources makeSources, std::shared_ptr<PictureLoader> loader, std::shared_ptr<ImageCodec> codec, std::shared_ptr<Executor> executor,
                std::shared_ptr<Clock> clock, std::shared_ptr<Log> log)
        : makeSources_(std::move(makeSources)), loader_(std::move(loader)), codec_(std::move(codec)), executor_(std::move(executor)), clock_(std::move(clock)), log_(std::move(log)) {}
    ~CoverFinder() { cancel(); }

    // Ends the one before without a word. done: once, never inside the call, and not at all after a cancel.
    void find(const AlbumFacts& album, int smallest, Done done);
    void cancel();

private:
    template <class F> auto current(F f);                          // f, unless another step has begun since
    void askNext();
    void judge(std::vector<RemoteArtwork> artwork);
    void tryNext();
    void tried(const RemoteArtwork& artwork, const Result<Picture>& picture, bool decoded);
    void failed(const SourceError& error);
    void finish();

    const MakeSources makeSources_;
    const std::shared_ptr<PictureLoader> loader_;
    const std::shared_ptr<ImageCodec> codec_;                      // used on a worker
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Clock> clock_;
    const std::shared_ptr<Log> log_;

    std::uint64_t step_ = 0;                                       // goes up with each: what belongs to an older one is dropped
    AlbumFacts album_;
    int smallest_ = 0;
    Done done_;
    ArtworkSources sources_;
    std::size_t asked_ = 0;                                        // of them; the last one is at work
    MonoTime until_{};
    std::vector<RemoteArtwork> candidates_;                        // of the source at work, the best first
    std::optional<RejectedCover> rejected_;
    bool sourceHadOne_ = false;                                    // that would do
    TimerToken limit_;
    CancelToken loading_;
    FinderResult result_;
};

JL_COMPONENT_END
