#pragma once

#include "../../../shared/jl_source_api.h"
#include "album_art/AlbumMatch.h"
#include "album_art/TidalRows.h"

JL_COMPONENT_BEGIN(album_art)

// tidal/fb2k/TidalSourceGuid.h's, as one component's core can't include another's. {2C702F34-34C1-4E83-8391-435BC7E8F823}
inline constexpr GUID kSuiteTidalGuid = {0x2c702f34, 0x34c1, 0x4e83, {0x83, 0x91, 0x43, 0x5b, 0xc7, 0xe8, 0xf8, 0x23}};

// Front covers through the suite's Tidal component, with the user's own sign-in. Main thread.
class SuiteTidal final : public ArtworkSource, public std::enable_shared_from_this<SuiteTidal> {
public:
    static constexpr Millis kSearchLimit{20000}, kTracksLimit{60000};   // both cut to the budget
    static constexpr std::uint32_t kRows = 10;

    explicit SuiteTidal(std::shared_ptr<Clock> clock);
    ~SuiteTidal() override;
    SuiteTidal(const SuiteTidal&) = delete;
    SuiteTidal& operator=(const SuiteTidal&) = delete;

    static bool installed();
    static void quit();                                            // ends all that run, without a word. The shutdown gate is closed

    const char* id() const override { return "tidal"; }
    const char* name() const override { return "TIDAL"; }
    bool configured() const override;                              // signed in
    // Asks once more without the words of the edition, if the first answer has no album that is likely.
    void search(const TrackInfo& track, Millis budget, Done done) override;
    // foobar2000's database keeps what it learns of these tracks.
    void tracks(const std::string& albumId, TracksDone done) override;
    void cancel() override;

private:
    using Call = std::function<jl_source_task::ptr(jl_source_provider& provider)>;
    template <class F> auto onMain(F f);                           // the call's answer, for as long as it is wanted
    bool start(const Call& call);
    void ask(const std::string& text, std::optional<std::string> next);
    void stop();
    void end(std::optional<SourceError> error);
    void endTracks(std::optional<TrackList> tracks, std::optional<SourceError> error);

    const std::shared_ptr<Clock> clock_;
    AlbumFacts album_;
    std::vector<RemoteArtwork> found_;
    Done done_;                                                    // of these two, one at most
    TracksDone tracksDone_;
    MonoTime until_{};
    TimerToken limit_;
    jl_source_task::ptr task_;
    std::uint64_t call_ = 0;                                       // goes up with each start and stop: what belongs to an older one is dropped
};

// For the settings. developerKeys: whether TidalArt has its credentials.
TidalState suiteTidalState(bool developerKeys);

JL_COMPONENT_END
