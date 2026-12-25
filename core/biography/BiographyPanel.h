#pragma once
#include "biography/BiographyLookup.h"
#include "biography/GalleryLookup.h"
JL_COMPONENT_BEGIN(biography)
enum class PanelState { Empty, Loading, Content, Offline, Error };   // Offline: an old biography, as no new one could be had

// The native panel: one view for each state, Content and Offline sharing one, of which it shows one at a time. Main thread.
// Texts and contents are set before their view is shown, and may change while another one is. Only the loading text
// follows at once after its view, so a view that paints within showState would show the artist before.
struct PanelView {
    virtual ~PanelView() = default;
    virtual void showState(PanelState state) = 0;                  // another than before
    virtual void setEmptyMessage(const std::string& text) = 0;
    virtual void setLoadingMessage(const std::string& text) = 0;
    virtual void setError(const std::string& title, const std::string& detail) = 0;
    virtual void setBiography(const Biography& biography) = 0;
    // The strip is hidden at first. true shows it with placeholders. false takes these away and brings back the pictures it had,
    // but doesn't hide it: setGallery follows, or true for the next artist. Either may repeat.
    virtual void setGalleryLoading(bool loading) = 0;
    virtual void setGallery(const std::vector<ArtistImage>& images) = 0;   // shows the strip, or hides and empties it if there are none
    // May be modal: the pictures stay valid until it returns, even if the artist changes or the panel goes.
    virtual void openLightbox(const std::vector<ArtistImage>& images, std::size_t index) = 0;
};

// A panel that shows the biography and the pictures of the artist it is told. Main thread.
class BiographyPanel final : GalleryListener {
public:
    // The view has to outlive this. Panels may share the lookup, but then only the one that asked last gets an answer.
    BiographyPanel(PanelView& view, std::shared_ptr<BiographyLookup> lookup, std::shared_ptr<ArtistSources> sources, std::shared_ptr<GalleryCache> cache,
                   std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log);
    ~BiographyPanel();                                             // cancels; the view hears nothing more
    BiographyPanel(const BiographyPanel&) = delete;
    BiographyPanel& operator=(const BiographyPanel&) = delete;

    void open();                                                   // the first state, once the view is there
    void setArtist(const std::string& artist);                     // looked up a moment later, if no other comes. Empty: nothing plays, at once
    void retry();                                                  // asks Last.fm although a biography may be kept
    void pickImage(std::size_t index);                             // a click in the strip

private:
    void show(PanelState state);
    void clear();
    void lookUp(bool renew);
    void found(const Result<Biography>& answer);
    void findGallery(const Biography& biography);
    void say(const std::string& what) const { log_->line("[Gallery] " + what); }

    void galleryStarted() override;
    void galleryFinished() override;
    void galleryChanged(const std::vector<ArtistImage>& images) override;
    void galleryFailed(const Error& why) override;

    PanelView& view_;
    const std::shared_ptr<BiographyLookup> lookup_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Log> log_;
    std::optional<PanelState> state_;                              // none until open()
    std::string artist_;                                           // the one that is shown or looked up; empty if none is
    TimerToken settle_;
    LifeToken request_;                                            // renewed with each lookup, so that old answers are dropped
    GalleryLookup gallery_;
};
JL_COMPONENT_END
