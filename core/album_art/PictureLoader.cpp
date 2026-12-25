#include "album_art/PictureLoader.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

std::vector<PictureAddress> pictureAddresses(const RemoteArtwork& artwork) {
    std::vector<PictureAddress> all;
    const auto add = [&all](const std::string& url, bool thumbnail) {
        if (!url.empty() && std::ranges::none_of(all, [&](const PictureAddress& a) { return a.url == url; })) all.push_back({url, thumbnail});
    };
    for (const std::string& url : artwork.largerUrls) add(url, false);
    if (artwork.fullUrl) add(*artwork.fullUrl, false);
    if (artwork.thumbnailUrl) add(*artwork.thumbnailUrl, true);
    return all;
}

struct PictureLoader::Job {
    std::vector<PictureAddress> addresses;
    CancelToken cancel;
    Done done;
    Millis idleTimeout = HttpRequest().idleTimeout;
    std::shared_ptr<HttpClient> http;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<ImageCodec> codec;
};

void PictureLoader::load(const RemoteArtwork& artwork, CancelToken cancel, Done done) const {
    start({.addresses = pictureAddresses(artwork), .cancel = std::move(cancel), .done = std::move(done)});
}

void PictureLoader::loadSmall(const RemoteArtwork& artwork, CancelToken cancel, Done done) const {
    const std::optional<std::string>& url = artwork.thumbnailUrl ? artwork.thumbnailUrl : artwork.fullUrl;
    std::vector<PictureAddress> addresses;
    if (url) addresses.push_back({*url, artwork.thumbnailUrl.has_value()});
    start({.addresses = std::move(addresses), .cancel = std::move(cancel), .done = std::move(done), .idleTimeout = kSmallIdleTimeout});
}

void PictureLoader::start(Job job) const {
    job.http = http_;
    job.executor = executor_;
    job.codec = codec_;
    auto shared = std::make_shared<const Job>(std::move(job));
    if (shared->addresses.empty()) executor_->postMain([job = std::move(shared)] { job->done(Error{ErrorKind::NotFound, 0, "no address"}); });
    else ask(std::move(shared), 0);
}

// The job goes along through each step, to end on the main thread with what done holds.
void PictureLoader::ask(std::shared_ptr<const Job> job, std::size_t at) {
    HttpRequest request;
    request.url = job->addresses[at].url;
    request.idleTimeout = job->idleTimeout;
    request.maxBytes = kMostBytes;
    HttpClient& http = *job->http;
    const CancelToken cancel = job->cancel;
    http.send(std::move(request), cancel, [job = std::move(job), at](Result<HttpResponse> r) mutable {
        const PictureAddress& from = job->addresses[at];
        Result<Picture> picture = Error{};
        if (!r) picture = r.error();
        else if (const int status = r.value().status; status < 200 || status > 299) picture = Error{ErrorKind::Failed, status, "HTTP " + std::to_string(status)};
        else picture = readPicture(std::make_shared<const Bytes>(std::move(r.value().body)), *job->codec);
        if (picture) {
            picture.value().url = from.url;
            picture.value().thumbnail = from.thumbnail;
        }
        const auto executor = job->executor;
        executor->postMain([job = std::move(job), at, picture = std::move(picture)] {
            if (!picture && job->cancel.cancelled()) job->done(Error{ErrorKind::Cancelled, 0, {}});
            else if (!picture && at + 1 < job->addresses.size()) ask(job, at + 1);
            else job->done(picture);
        });
    });
}

JL_COMPONENT_END
