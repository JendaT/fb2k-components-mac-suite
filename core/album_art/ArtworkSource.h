#pragma once

#include "album_art/RemoteArtwork.h"
#include "album_art/TrackInfo.h"
#include "common/Http.h"
#include "common/Json.h"

#include <atomic>

JL_COMPONENT_BEGIN(album_art)

struct SourceError {
    ArtworkError code = ArtworkError::ApiError;
    std::string message;
};

// A service that is asked for the pictures of an album. Main thread only.
struct ArtworkSource {
    // On the main thread, maybe before search returns, and not at all after a cancel. No error and no pictures: it has none.
    using Done = std::function<void(std::vector<RemoteArtwork> artwork, std::optional<SourceError> error)>;

    virtual ~ArtworkSource() = default;
    virtual const char* id() const = 0;                            // "caa"
    virtual const char* name() const = 0;                          // "Cover Art Archive"
    virtual bool configured() const { return true; }               // false: it isn't asked
    virtual void search(const TrackInfo& track, Done done) = 0;
    // Everyone's searches, not only the caller's: a source is shared by all panels. A new search takes the cancel back,
    // so the answer to an older one may still come.
    virtual void cancel() = 0;
};

// What came back for a request.
struct SourceReply {
    std::optional<SourceError> error;                              // there was no answer
    int status = 0;
    Bytes body;

    std::string_view text() const { return {reinterpret_cast<const char*>(body.data()), body.size()}; }
};
SourceReply sourceReply(Result<HttpResponse> response);

inline constexpr Millis kSourceTimeout{30000};                     // without a sign of the server
SourceError missingNames();                                        // the track has no artist or no album

// A source over http.
class HttpSource : public ArtworkSource, public std::enable_shared_from_this<HttpSource> {
public:
    HttpSource(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor) : http_(std::move(http)), executor_(std::move(executor)) {}
    void cancel() override;

protected:
    using Parser = std::vector<RemoteArtwork> (*)(std::string_view reply);

    bool cancelled() const { return cancelled_; }
    void renew() { cancelled_ = false; }
    // The answer comes on the main thread, unless the source is cancelled when the reply arrives. The slot takes what
    // cancels the request.
    void send(HttpRequest request, CancelToken& slot, std::function<void(const SourceReply&)> answer);
    void send(HttpRequest request, std::function<void(const SourceReply&)> answer) { send(std::move(request), request_, std::move(answer)); }
    static void finish(const SourceReply& reply, std::string_view service, Parser artwork, const Done& done);

    const std::shared_ptr<HttpClient> http_;
    const std::shared_ptr<Executor> executor_;

private:
    std::atomic<bool> cancelled_ = false;                          // read where the replies arrive
    CancelToken request_;
};

// A service that has front covers only and answers an album search with them.
struct AlbumSearch {
    const char *id, *name;
    std::string (*url)(const TrackInfo& track);
    std::vector<RemoteArtwork> (*artwork)(std::string_view reply);
};
class AlbumSearchSource final : public HttpSource {
public:
    AlbumSearchSource(const AlbumSearch& service, std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor)
        : HttpSource(std::move(http), std::move(executor)), service_(service) {}
    const char* id() const override { return service_.id; }
    const char* name() const override { return service_.name; }
    void search(const TrackInfo& track, Done done) override;

private:
    const AlbumSearch service_;
};

// For the parsers. A reply that isn't a JSON object is null.
Json jsonObject(std::string_view reply);
const Json::Array& arrayIn(const Json& object, std::string_view key);   // empty if it is something else
std::optional<std::string> textOf(const Json& value);              // nothing if it isn't text. As NSJSONSerialization, without one U+FEFF in front
std::optional<std::string> textIn(const Json& object, std::string_view key);   // nothing also if it is empty

// stringByReplacingOccurrencesOfString: leaves a character alone if a combining mark follows it.
std::string replacedText(std::string_view s, std::string_view from, std::string_view to);
// For RemoteArtwork::largerUrls: larger, if it differs from given, whose name then has the size in it.
std::vector<std::string> largerLink(std::string_view given, std::string_view larger);

JL_COMPONENT_END
