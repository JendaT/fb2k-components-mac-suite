#include "biography/GalleryLookup.h"
#include <atomic>
JL_COMPONENT_BEGIN(biography)
namespace { constexpr Millis kLongest{15000}; }                    // then what there is will do

GalleryLookup::GalleryLookup(GalleryListener& listener, std::shared_ptr<ArtistSources> sources, std::shared_ptr<GalleryCache> cache,
                             std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log)
    : listener_(listener), sources_(std::move(sources)), cache_(std::move(cache)), executor_(std::move(executor)), clock_(std::move(clock)),
      log_(std::move(log)) {}

GalleryLookup::~GalleryLookup() { request_.cancel(); }

template <class F> void GalleryLookup::tell(F f) { executor_->postMain(life_.guard([this, f = std::move(f)] { f(listener_); })); }

void GalleryLookup::start(const std::string& artist, const std::optional<std::string>& mbid, const std::optional<std::string>& fallbackUrl) {
    if (artist.empty()) return;
    if (loading_ && artist == artist_) { say("Already loading " + artist + ", skipping"); return; }
    cancel();
    artist_ = artist;
    request_ = CancelToken();
    say("Fetching for " + artist + " (mbid: " + mbid.value_or("nil") + ", fallback: " + (fallbackUrl ? "yes" : "no") + ")");

    if (auto kept = cache_->find(artist); kept && !kept->images.empty()) {
        say("Using cached gallery data (" + std::to_string(kept->images.size()) + " images)");
        gallery_ = std::move(kept);
        tell([images = gallery_->images](GalleryListener& l) { l.galleryChanged(images); });
        return;
    }
    loading_ = true;
    tell([](GalleryListener& l) { l.galleryStarted(); });

    const auto fetch = std::make_shared<GalleryFetch>(artist, mbid);
    const Task done = current_.guard([this, fetch, fallbackUrl] { if (fetch->tryComplete()) finish(*fetch, fallbackUrl); });
    limit_ = executor_->after(kLongest, [this, done] { say("Overall timeout reached"); done(); });

    const bool withId = mbid && !mbid->empty();
    if (!withId) say("Skipping FanartTV (no MBID)");
    const auto left = std::make_shared<std::atomic<int>>(withId ? 3 : 2);
    const auto record = [fetch, left, done, executor = executor_](const Result<std::vector<ArtistImage>>& found) {   // any thread
        if (found) fetch->record(found.value());
        else fetch->record({}, found.error());
        if (--*left == 0) executor->postMain(done);
    };
    if (withId) sources_->imagesFromFanartTv(*mbid, request_, record);
    sources_->imagesFromAudioDb(artist, request_, record);
    sources_->imagesFromDeezer(artist, request_, record);
}

void GalleryLookup::cancel() {
    request_.cancel();
    limit_.reset();
    current_.renew();
    if (std::exchange(loading_, false)) tell([](GalleryListener& l) { l.galleryFinished(); });
}

void GalleryLookup::finish(const GalleryFetch& fetch, const std::optional<std::string>& fallbackUrl) {
    loading_ = false;
    limit_.reset();
    gallery_ = fetch.gallery(fallbackUrl, clock_->wall());
    const auto error = fetch.firstError();
    say("Fetch complete: " + std::to_string(gallery_->images.size()) + " images" + (error ? " (first error: " + error->message + ")" : ""));

    if (!gallery_->images.empty()) cache_->keep(*gallery_);
    tell([](GalleryListener& l) { l.galleryFinished(); });
    if (gallery_->images.empty() && fetch.allFailed()) tell([why = *error](GalleryListener& l) { l.galleryFailed(why); });
    else tell([images = gallery_->images](GalleryListener& l) { l.galleryChanged(images); });
}
JL_COMPONENT_END
