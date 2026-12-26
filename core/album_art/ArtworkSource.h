#pragma once

#include "album_art/RemoteArtwork.h"
#include "album_art/TrackInfo.h"
#include "common/Http.h"
#include "common/Json.h"

JL_COMPONENT_BEGIN(album_art)

struct SourceError {
    ArtworkError code = ArtworkError::ApiError;
    std::string message;                                           // for the log
    std::string service = {};                                      // that is to blame, if it isn't the source itself
};

// A service that is asked for the pictures of an album. Each search makes its own. Main thread only.
struct ArtworkSource {
    // Once, on the main thread, maybe before search returns, and not at all after a cancel. No error and no pictures: it
    // has none. With an error, what it had found until then.
    using Done = std::function<void(std::vector<RemoteArtwork> artwork, std::optional<SourceError> error)>;

    virtual ~ArtworkSource() = default;
    virtual const char* id() const = 0;                            // "caa"
    virtual const char* name() const = 0;                          // "Cover Art Archive"
    virtual bool configured() const { return true; }               // false: it isn't asked
    // One at a time. budget: for all its requests and their repeats; then it ends with Timeout.
    virtual void search(const TrackInfo& track, Millis budget, Done done) = 0;
    // The whole track list of an album, by AlbumClaim::id of what the last search has found. After that search has ended, and
    // within its budget. Called as Done. Nothing: it isn't known, or may be incomplete.
    using TracksDone = std::function<void(std::optional<TrackList> tracks, std::optional<SourceError> error)>;
    virtual void tracks(const std::string& albumId, TracksDone done) { (void)albumId; done(std::nullopt, std::nullopt); }
    virtual void cancel() = 0;                                     // of both
};

// What came back for a request.
struct SourceReply {
    std::optional<SourceError> error;                              // there was no answer
    int status = 0;
    Bytes body;
    std::optional<Millis> retryAfter = {};                         // the server's wish. Nothing also if it named a date

    bool busy() const { return error ? error->code == ArtworkError::RateLimited : status == 429 || status == 503; }
    std::string_view text() const { return {reinterpret_cast<const char*>(body.data()), body.size()}; }
};
SourceReply sourceReply(Result<HttpResponse> response);
// Why a reply can't be used: anything but 200.
std::optional<SourceError> failureOf(const SourceReply& reply, std::string_view service);

inline constexpr Millis kSourceTimeout{10000};                     // without a sign of the server. A repeat still fits into kSourceBudget
SourceError missingNames();                                        // the track has no artist or no album

// A source over http.
class HttpSource : public ArtworkSource, public std::enable_shared_from_this<HttpSource> {
public:
    HttpSource(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock)
        : http_(std::move(http)), executor_(std::move(executor)), clock_(std::move(clock)) {}
    void search(const TrackInfo& track, Millis budget, Done done) final;
    void tracks(const std::string& albumId, TracksDone done) final;
    void cancel() final;

protected:
    virtual void begin(const TrackInfo& track) = 0;                // asks, and calls end in the end
    virtual std::optional<SourceError> refusalIn(const SourceReply& reply) const { (void)reply; return std::nullopt; }   // an error that comes with status 200
    virtual void beginTracks(const std::string& albumId) { (void)albumId; endTracks({}); }   // asks, and calls endTracks in the end
    void end(std::optional<SourceError> error = {});               // with found_. The last call of whoever makes it

    void endTracks(std::optional<TrackList> tracks, std::optional<SourceError> error = {});

    // One request at a time, sent again as Retry says. The answer comes on the main thread, unless the search has ended.
    void ask(HttpRequest request, std::function<void(const SourceReply&)> answer);
    Millis left() const;
    const CancelToken& running() const { return running_; }        // cancelled when the search or the track list ends, however it does

    std::string waitingFor_;                                       // the service, if it isn't the source itself. To blame when the time is up
    std::vector<RemoteArtwork> found_;
    const std::shared_ptr<HttpClient> http_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Clock> clock_;

private:
    struct Request;
    void send(std::shared_ptr<Request> request);
    void stop();
    void limit(Millis budget);

    CancelToken running_;
    Done done_;                                                    // of these two, one at most
    TracksDone tracksDone_;
    MonoTime until_{};
    TimerToken budget_, repeat_;
};

// One reply about an album's tracks. No tracks: it can't be used.
struct TrackPage {
    std::optional<TrackList> tracks;
    std::size_t total = 0;                                         // of the album, as the service says. 0: it doesn't
    std::string next;                                              // the address of the next page, or empty
};

// A service that has front covers only and answers an album search with them.
struct AlbumSearch {
    const char *id, *name;
    std::string (*url)(const TrackInfo& track);
    std::vector<RemoteArtwork> (*artwork)(std::string_view reply);
    std::string (*tracksUrl)(std::string_view albumId);
    TrackPage (*tracks)(std::string_view reply);
    std::optional<SourceError> (*refusal)(std::string_view reply) = nullptr;   // if it sends its errors with status 200
    std::string (*widerUrl)(const TrackInfo& track) = nullptr;     // asked too if url's reply doesn't have the album; both count
};
class AlbumSearchSource final : public HttpSource {
public:
    AlbumSearchSource(const AlbumSearch& service, std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock)
        : HttpSource(std::move(http), std::move(executor), std::move(clock)), service_(service) {}
    const char* id() const override { return service_.id; }
    const char* name() const override { return service_.name; }

private:
    static constexpr std::size_t kMostPages = 3;

    std::optional<SourceError> refusalIn(const SourceReply& reply) const override { return service_.refusal ? service_.refusal(reply.text()) : std::nullopt; }
    void begin(const TrackInfo& track) override;
    void beginTracks(const std::string& albumId) override;
    void askPage(std::string url, TrackList before, std::size_t page);

    const AlbumSearch service_;
};

// For the parsers. A reply that isn't a JSON object is null.
Json jsonObject(std::string_view reply);
const Json::Array& arrayIn(const Json& object, std::string_view key);   // empty if it is something else
std::optional<std::string> textOf(const Json& value);              // nothing if it isn't text. As NSJSONSerialization, without one U+FEFF in front
std::optional<std::string> textIn(const Json& object, std::string_view key);   // nothing also if it is empty
int countIn(const Json& object, std::string_view key);             // a whole number, or 0
std::string idIn(const Json& object, std::string_view key);        // a number above 0 as text, or empty
int yearIn(const Json& object, std::string_view key);              // of a date that begins with it, or 0
// Whether an earlier result has the same picture for the same album. For services that send one twice.
bool isRepeated(const std::vector<RemoteArtwork>& earlier, const RemoteArtwork& artwork);

// stringByReplacingOccurrencesOfString: leaves a character alone if a combining mark follows it.
std::string replacedText(std::string_view s, std::string_view from, std::string_view to);
// For RemoteArtwork::largerUrls: larger, if it differs from given, whose name then has the size in it.
std::vector<std::string> largerLink(std::string_view given, std::string_view larger);

JL_COMPONENT_END
