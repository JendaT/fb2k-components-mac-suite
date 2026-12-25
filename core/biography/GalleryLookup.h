#pragma once
#include "biography/ArtistSources.h"
#include "biography/GalleryCache.h"
JL_COMPONENT_BEGIN(biography)
// Hears of a gallery's lookup, on the main thread, never inside a call.
struct GalleryListener {
    virtual ~GalleryListener() = default;
    virtual void galleryStarted() = 0;
    virtual void galleryFinished() = 0;                            // before the images, and also if it is cancelled
    virtual void galleryChanged(const std::vector<ArtistImage>& images) = 0;   // maybe none
    virtual void galleryFailed(const Error& why) = 0;              // all sources did, and there was nothing to step in
};

// Finds the images of an artist: a gallery of today, else what Fanart.tv, TheAudioDB and Deezer have, asked at once. Main thread.
class GalleryLookup {
public:
    // Of the sources and the cache there is one for all. The listener has to outlive this.
    GalleryLookup(GalleryListener& listener, std::shared_ptr<ArtistSources> sources, std::shared_ptr<GalleryCache> cache, std::shared_ptr<Executor> executor,
                  std::shared_ptr<Clock> clock, std::shared_ptr<Log> log);
    ~GalleryLookup();                                              // cancels; the listener hears nothing more
    GalleryLookup(const GalleryLookup&) = delete;
    GalleryLookup& operator=(const GalleryLookup&) = delete;

    // Does nothing while the same artist is being looked up. Without an id Fanart.tv isn't asked. The fallback is Last.fm's picture.
    void start(const std::string& artist, const std::optional<std::string>& mbid, const std::optional<std::string>& fallbackUrl);
    void cancel();                                                 // what was found before stays

    bool loading() const { return loading_; }
    const std::string& artist() const { return artist_; }          // the last one that was asked for
    const std::optional<ArtistGallery>& gallery() const { return gallery_; }   // the last one that was found

private:
    void finish(const GalleryFetch& fetch, const std::optional<std::string>& fallbackUrl);
    template <class F> void tell(F f);                             // f(listener), soon
    void say(const std::string& what) const { log_->line("[Gallery/Coordinator] " + what); }

    GalleryListener& listener_;
    const std::shared_ptr<ArtistSources> sources_;
    const std::shared_ptr<GalleryCache> cache_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Clock> clock_;
    const std::shared_ptr<Log> log_;
    std::string artist_;
    bool loading_ = false;
    std::optional<ArtistGallery> gallery_;
    CancelToken request_;
    TimerToken limit_;
    LifeToken life_, current_;                                     // current_: renewed with each lookup, so that old answers are dropped
};
JL_COMPONENT_END
