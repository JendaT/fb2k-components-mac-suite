#pragma once

#include "album_art/ArtMenu.h"
#include "album_art/HeroImageSet.h"
#include "album_art/HeroText.h"
#include "album_art/PanelOptions.h"
#include "common/Executor.h"
#include "common/Observers.h"
#include "common/ShutdownGate.h"

JL_COMPONENT_BEGIN(album_art)

// A track of the host: the same one if the pointers are equal. The last copy lets go of it.
using PanelTrack = std::shared_ptr<const void>;

struct ClassicArt { std::vector<int> types; SharedBytes picture; };   // the types the track has, in the order of the enum, and one of them, or null

// One fetch, with its place in the shutdown gate and its hold on the track, which both go with the last reference. Worker.
struct PanelFetch {
    virtual ~PanelFetch() = default;
    virtual bool over() const = 0;                                 // a newer fetch or the quit has taken over: no more calls
    virtual ClassicArt classic(ArtworkType type) = 0;
    virtual void hero(ArtworkType start, int keepType, const OnHeroImage& onImage) = 0;   // heroFetchInOrder, with all types
    virtual bool driveThere() = 0;                                 // asked if no picture came: whether the track has none, or its drive has gone
};

// What foobar2000 gives a panel. Main thread, but for run.
struct PanelHost {
    virtual ~PanelHost() = default;
    virtual PanelTrack trackFor(TrackSource source) = 0;           // null: none
    virtual HeroText text(const PanelTrack& track) = 0;
    virtual std::shared_ptr<PanelFetch> fetch(const PanelTrack& track) = 0;   // null once the shutdown has begun
    virtual void stop(std::shared_ptr<PanelFetch> fetch) = 0;
    // On a worker, side by side with others: a slow read must not hold up the next track. What the host left to be released
    // later goes before the task does, and so while the task's fetch still has its place.
    virtual void run(Task task) = 0;
    virtual AlbumNote note(const PanelTrack& track) = 0;
    virtual void undoSaved(const PanelTrack& track) = 0;           // the picture that note() names
    virtual std::string selectedCovers() const = 0;                // AutoCovers::selected
    virtual void stopSelectedCovers() = 0;
};

// What the platform makes of the bytes. Any thread; null if they are broken.
struct PanelPictures {
    virtual ~PanelPictures() = default;
    virtual AnyPicture whole(SharedBytes bytes) = 0;                  // for Classic, ready to be drawn: nothing is left to decode on the main thread
    virtual AnyPicture decode(SharedBytes bytes, int most) = 0;       // upright, and no side longer than this
    virtual AnyPicture art(const AnyPicture& sample) = 0;                // palette and backdrops, from a decoded one
};

// The two views and what is around them. Main thread.
struct PanelView {
    virtual ~PanelView() = default;
    virtual void installHero(Slideshow slideshow) = 0;             // over an empty Classic
    virtual void removeHero() = 0;
    virtual void clearSearch() = 0;                                // another track: what was found for the last one goes
    virtual void fetchMissing() = 0;
    virtual void openPreferences() = 0;

    virtual bool showable() const = 0;                             // the panel is in a window and not hidden
    virtual void setDriveMissing(bool on) = 0;                     // the placeholder says kDriveNotAvailable. Off in a newly installed view

    virtual void setSlideshow(Slideshow slideshow) = 0;
    virtual void restartSlideshow() = 0;
    virtual void stopSlideshow() = 0;
    virtual bool slideshowMayStep() const = 0;
    virtual bool heroShowsTrack() const = 0;                       // and not "Not Playing"
    virtual void setHeroText(const HeroText& text) = 0;
    virtual void setHeroPages(const std::vector<std::string>& names, std::size_t current) = 0;
    // null, null: the placeholder. HeroViewModel then drops the pages by itself; no setHeroPages comes.
    virtual void showHeroArt(const AnyPicture& art, const AnyPicture& cover, HeroTransition transition) = 0;
    virtual void showHeroCover(const AnyPicture& cover, HeroTransition transition) = 0;
    // The placeholder and the text "Not Playing", without pages: HeroViewModel's too. Neither setHeroText nor setHeroPages comes.
    virtual void showNoTrack(HeroTransition transition) = 0;

    virtual void showImage(const AnyPicture& picture) = 0;            // null: none
    virtual void setTypeName(const char* name) = 0;
    virtual void setArrows(bool on) = 0;
    virtual void redraw() = 0;
};

struct PanelParts {
    std::shared_ptr<PanelHost> host;
    std::shared_ptr<PanelPictures> pictures;
    std::shared_ptr<PanelView> view;
    std::shared_ptr<Executor> executor;
    std::shared_ptr<SettingsStore> settings;
    const ShutdownGate& gate;
    ObserverList<>& settingsChanged;                               // told by every panel that writes a setting; all read theirs again
};

// A panel without its drawing: which view and track it shows, when it fetches, and which result still counts. Main thread.
//
// - Classic shows one type; the arrows and the menu change it, for this panel's session, and each change fetches.
// - Hero fetches all types of a track once. Steps change only which one is shown: they write no setting and fetch nothing.
//   The same track again does nothing.
// - A fetch for a hidden panel waits until it is shown.
// - The previous track's picture stays until the new one's is there, but not longer than kSlowAnswer.
// - A track whose drive has gone is fetched again when a drive comes or the computer wakes up.
// - Every fetch stops the one before it, and has a number: a result with another number than the latest came too late.
class PanelModel final : public std::enable_shared_from_this<PanelModel>, private HeroImageSet::Client {
public:
    static std::shared_ptr<PanelModel> create(PanelParts parts, PanelOptions options);
    ~PanelModel();
    static constexpr Millis kSlowAnswer{1000};
    PanelModel(const PanelModel&) = delete;
    PanelModel& operator=(const PanelModel&) = delete;

    // Once, in this order.
    void viewMade();
    void showFirstTrack();

    // From foobar2000.
    void trackSourceChanged();
    void playingTrackInfoChanged();                                // or another tag of the shown track
    void drivesChanged();
    void releaseTracks();                                          // the gate is closed

    void visibilityChanged();                                      // from either view

    // From the Hero view.
    void step(int by) { images_.step(by); }
    void showPage(std::size_t page) { images_.showPage(page); }
    void slideshowTick() { images_.slideshowTick(); }

    void stepType(int by);                                         // Classic's arrows
    void refresh();
    void showSaved(const AnyPicture& picture) { if (!hero_) parts_.view->showImage(picture); }   // Hero shows it once a fetch has brought it
    std::vector<MenuItem> menu(bool online) const;
    void choose(int menuId);

    const PanelTrack& track() const { return track_; }
    bool isHero() const { return hero_; }
    bool showsTrackArt() const;                                    // Hero, and the track's fetch has answered: only then its text follows the tags

private:
    PanelModel(PanelParts parts, PanelOptions options);

    void decode(int type, SharedBytes bytes) override;
    void typesChanged() override { availableTypes_ = images_.types(); }
    void showPages() override;
    void showCover(const AnyPicture& picture, HeroTransition transition) override { parts_.view->showHeroCover(picture, transition); }
    void restartSlideshow() override { if (hero_) parts_.view->restartSlideshow(); }
    bool slideshowMayStep() const override { return parts_.view->slideshowMayStep(); }

    bool closing() const { return parts_.gate.isShuttingDown(); }
    std::optional<std::string> storedChoice() const { return storedView(*parts_.settings, options_.slot); }
    void readSettings();
    void requestView(ViewChoice view);
    void switchTo(ViewChoice view);
    void chooseView(ViewChoice view);

    PanelTrack hostTrack() { return parts_.host->trackFor(trackSourceFor(options_.slot, view_)); }
    void showTrack(const PanelTrack& track);
    void noTrack();
    void updateText();
    void changeType(int type);

    std::shared_ptr<PanelFetch> beginFetch();                      // null: refused
    void stopFetch();
    void nextGeneration();
    void hold();                                                   // no fetch while the panel is hidden
    void slowAnswer();
    void answered();
    void setDriveMissing(bool on);
    void fetchClassic();
    void heroShow(const PanelTrack& track, bool forced, bool keepType);
    void fetchHero(bool keepType);
    void heroStarted(const std::vector<int>& available, int type, const SharedBytes& bytes, const AnyPicture& cover, const AnyPicture& art, bool driveThere);

    PanelParts parts_;
    const PanelOptions options_;
    const std::shared_ptr<Lane> decodes_;                          // never the host: no place in the gate
    ObserverList<>::Token settingsToken_;

    ViewChoice view_ = ViewChoice::Hero;
    bool sessionView_ = false;                                     // chosen in the menu while the layout decides
    bool made_ = false, hero_ = false;                             // the views
    Slideshow slideshow_;

    PanelTrack track_;
    ArtworkType type_;                                             // Classic's
    std::vector<int> availableTypes_;

    std::uint64_t generation_ = 0;                                 // another one with each fetch and each stop
    const std::shared_ptr<std::atomic<std::uint64_t>> latest_ = std::make_shared<std::atomic<std::uint64_t>>(0);   // the same, for workers
    std::weak_ptr<PanelFetch> running_;                            // its task alone owns it
    std::uint64_t heroGeneration_ = 0;                             // of images_' fetch
    HeroImageSet images_;
    bool pending_ = false, pendingKeepType_ = false;               // a fetch waits for the panel to be shown
    bool othersPicture_ = false;                                   // on screen, of the track before this one
    TimerToken slow_;                                              // until it goes
    bool driveMissing_ = false;
};

JL_COMPONENT_END
