#pragma once
#include "biography/ArtistPages.h"
#include "biography/ChooserPage.h"
#include "biography/PanelMenu.h"
JL_COMPONENT_BEGIN(biography)
// The native panel: a page, a message or a spinner, of which it shows the one it was told last. Main thread.
struct PanelView {
    virtual ~PanelView() = default;
    virtual void showPage(const ArtistPage& page) = 0;             // comes again with each change. The text keeps its place if it is the same
    virtual void showMessage(const std::string& text, bool retry) = 0;   // retry: with a button for BiographyPanel::retry()
    virtual void showLoading(const std::string& text) = 0;
    // May be modal: the pictures stay valid until it returns, even if the artist changes or the panel goes.
    virtual void openLightbox(const std::vector<ArtistImage>& images, std::size_t index) = 0;
    virtual void showChooser(const ChooserPage& page) = 0;         // opens it, or changes the one that is open
    virtual void closeChooser() = 0;
    virtual void showBack(const std::string& title) = 0;           // a line above all of it that calls goBack(); empty: none
    virtual void openPage(const std::string& url) = 0;             // in the browser
    virtual void openPreferences() = 0;
    virtual void copyText(const std::string& text) = 0;
    virtual void copyPicture(const ArtistImage& image) = 0;        // the whole one
};

// A panel that shows the page of the first artist of the track it is told. The user can go on from there to the track's other
// artists and to similar ones; the next track ends that, unless the panel is to stay on the artist. Main thread.
class BiographyPanel {
public:
    BiographyPanel(PanelView& view, std::shared_ptr<ArtistPages> pages, std::shared_ptr<Executor> executor);   // the view has to outlive this
    BiographyPanel(const BiographyPanel&) = delete;                // when it ends, the view hears nothing more
    BiographyPanel& operator=(const BiographyPanel&) = delete;

    void open();                                                   // the first message, once the view is there
    // Looked up a moment later, if no other comes. Nothing, if there is no track, and a track without an artist show at once.
    void setTrack(const std::optional<ArtistQuery>& track);
    // While the panel can't be seen, the track is only noted and nothing is asked. It can at first.
    void setVisible(bool on);
    void showAgain();                                              // the page, if there is one: the view looks different now
    void retry();                                                  // asks everybody again
    void pickImage(std::size_t index);                             // a click in the strip
    void pickText(BiographySource source);                         // shown first until another artist comes, if the source has a text

    void pickSimilar(std::size_t index);                           // of the page that is shown
    void goBack();                                                 // to whom one came from
    void stay(bool on);                                            // meanwhile the track is only noted

    std::vector<MenuItem> menu();                                  // run() does what the last one says, also if the page has changed since
    std::vector<MenuItem> pictureMenu(std::size_t index);          // the same of a picture
    void run(int command);

    void openChooser();                                            // of the artist that is shown, and stays with it if another one comes
    void retryChooser();
    void choose(std::size_t row, bool onlyAlbum);                  // of the ChooserPage told last
    void chooserClosed();

private:
    bool shows(const std::optional<ArtistQuery>& track) const;     // whether it would be the same lookup as track_'s
    void start(std::optional<ArtistQuery> track);
    void visit(ArtistQuery query);
    void askNamesakes();
    void showChooser();
    void lookUp();
    void ask();
    void told(const ArtistPage& page);
    void showPage();
    void showLoading();
    void showMessage(const std::string& text, bool retry);

    PanelView& view_;
    const std::shared_ptr<ArtistPages> pages_;
    const std::shared_ptr<Executor> executor_;
    std::string artist() const { return query_ && !query_->artists.empty() ? query_->artists.front().name : std::string(); }
    std::optional<ArtistQuery> track_;                             // the one that counts
    std::optional<ArtistQuery> query_;                             // what is shown or looked up: track_, unless the user went on from there
    std::vector<ArtistQuery> back_;                                // the way he came
    std::optional<std::optional<ArtistQuery>> next_;               // a track that waits for its moment, or until the panel no longer stays and is visible
    bool stays_ = false, visible_ = true;
    bool resumes_ = false;                                         // what is shown is complete and stays until this lookup is, too
    MenuFacts menu_;                                               // of the last one
    struct MenuPicture { ArtistImage image; ArtistIdentity who; bool main = false; };
    std::optional<MenuPicture> menuPicture_;
    std::string key_;                                              // as pages_ knows it, empty until it has told something
    enum class Shown { Before, Loading, Page, Message } shown_ = Shown::Before;   // of this artist. Before: what was there still is
    std::optional<ArtistPage> page_;                               // while one is shown, as pages_ told it
    std::optional<ArtistPage> told_;                               // the last one of this artist, shown or not
    struct Chooser {
        ArtistQuery query;
        ArtistIdentity who;
        std::optional<Result<std::vector<Namesake>>> found;
        std::vector<ChooserRow> rows;
        TimerToken asking;
    };
    std::optional<Chooser> chooser_;                               // while it is open
    std::optional<ArtistIdentity> who_;                            // the artist told last, with the ID if it was ever known
    BiographySource textOf_ = BiographySource::Unknown;            // which the user picked for this artist
    TimerToken settle_, spinner_, interest_;
};
JL_COMPONENT_END
