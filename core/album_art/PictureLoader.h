#pragma once

#include "album_art/Picture.h"
#include "album_art/RemoteArtwork.h"
#include "common/Http.h"

JL_COMPONENT_BEGIN(album_art)

struct PictureAddress { std::string url; bool thumbnail = false; };
// Where the whole picture may be, the largest first. The thumbnail is the last resort. Maybe empty.
std::vector<PictureAddress> pictureAddresses(const RemoteArtwork& artwork);

// The pictures of the results.
class PictureLoader {
public:
    static constexpr std::uint64_t kMostBytes = 30 * 1024 * 1024;
    static constexpr Millis kSmallIdleTimeout{15000};
    // Once, on the main thread, and not inside the call. After a cancel too, maybe late: Cancelled, or the picture if it had come.
    // Malformed: what came last is no picture. NotFound: there is no address.
    using Done = std::function<void(Result<Picture>)>;

    // The codec is used where the client answers, on any thread.
    PictureLoader(std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<ImageCodec> codec)
        : http_(std::move(http)), executor_(std::move(executor)), codec_(std::move(codec)) {}

    void load(const RemoteArtwork& artwork, CancelToken cancel, Done done) const;        // the first of pictureAddresses that gives one
    void loadSmall(const RemoteArtwork& artwork, CancelToken cancel, Done done) const;   // the thumbnail, or without a link for it the whole

private:
    struct Job;
    static void ask(std::shared_ptr<const Job> job, std::size_t at);
    void start(Job job) const;

    const std::shared_ptr<HttpClient> http_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<ImageCodec> codec_;
};

JL_COMPONENT_END
