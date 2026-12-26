//
//  PanelController.h
//
//  A playlist panel behind PanelView.h: it holds what the panel shows and does what its input asks for. The parts with rules
//  of their own are the models it is made of; what is here is which of them hears of what, and in which order.
//
//  PanelController.cpp has its life, frames, settings and the host's events, PanelControllerList.cpp the rows, painting and
//  the mouse and keys, and the others what they are named after. Main thread.
//

#pragma once

#include "common/Collections.h"
#include "simplaylist/ColumnSort.h"
#include "simplaylist/DecorationCache.h"
#include "simplaylist/GridViewModel.h"
#include "simplaylist/HeadingText.h"
#include "simplaylist/KindStyle.h"
#include "simplaylist/KnobWatch.h"
#include "simplaylist/LinkSession.h"
#include "simplaylist/ListInput.h"
#include "simplaylist/NoteLook.h"
#include "simplaylist/NotePapers.h"
#include "simplaylist/PanelColumns.h"
#include "simplaylist/PanelCommands.h"
#include "simplaylist/PanelCovers.h"
#include "simplaylist/PanelDecorations.h"
#include "simplaylist/PanelHostParams.h"
#include "simplaylist/PanelQuit.h"
#include "simplaylist/PanelSide.h"
#include "simplaylist/PanelTargets.h"
#include "simplaylist/PlaylistFind.h"
#include "simplaylist/PlaylistViewportSession.h"
#include "simplaylist/RoleBandText.h"
#include "simplaylist/RowPaintPlan.h"
#include "simplaylist/StyleMenu.h"
#include "simplaylist/StylePreview.h"
#include "simplaylist/TagEditSession.h"
#include "simplaylist/TextPlaces.h"
#include "simplaylist/fb2k/ColumnTexts.h"
#include "simplaylist/FindIndexBuild.h"
#include "simplaylist/fb2k/ConfigAnchorStore.h"
#include "simplaylist/fb2k/LayoutDetection.h"
#include "simplaylist/fb2k/OpenPanels.h"
#include "simplaylist/fb2k/PanelParts.h"
#include "simplaylist/fb2k/PanelSelection.h"
#include "simplaylist/fb2k/PanelTrackMenu.h"
#include "simplaylist/fb2k/PanelView.h"
#include "simplaylist/fb2k/RowDecorators.h"

#include <atomic>
#include <unordered_map>

JL_COMPONENT_BEGIN(simplaylist)

class PanelController final : public PanelInput,
                              public OpenPanel,
                              public std::enable_shared_from_this<PanelController>,
                              private PanelSidePort,
                              private ViewportProbe,
                              private StyleMenuPreview::Panel,
                              private TrackMenuPort {
public:
    PanelController(PanelView &view, std::shared_ptr<const PanelParts> parts, const HostParameters &words);
    ~PanelController() override;

    // PanelInput
    void opened() override;
    void firstDrawn() override;
    void resized() override;
    void sceneChanged() override;
    void focusChanged(bool focused) override;
    void themeChanged() override;
    void quitting() override;
    void closed() override;
    HostParameters configuration() const override { return m_words; }
    void configure(const HostParameters &words) override;

    PanelLook look() const override;
    RowPaintPlan listPlan(const Rect &visible, const Rect &dirty) override;
    std::string_view rowText(std::int64_t track, int place) const override;
    std::string_view rowGlyph(std::int64_t track) const override;
    std::vector<HeadingRun> heading(std::int64_t group, std::int64_t subgroup, bool caption) const override;
    art::ArtPicturePtr cover(std::int64_t track) const override;
    bool coverComes(std::int64_t track) const override;
    HeaderPlan headerPlan(Size size, const Rect &dirty) const override;
    BandButton bandButton() const override { return m_bandButton; }
    BandBack bandBack() const override { return m_bandBack; }
    RoleBandPlan bandPlan(Size size, std::optional<Rect> button) const override;
    status::PillPlan pillPlan(Size size) const override;
    FindBarState findBar() const override;
    ToolTip listToolTip(Point at) const override;
    std::string spoken(PanelPart part) const override;

    double lineHeight() const override;
    void scrolled(Point offset) override;
    void scrollHeldChanged(bool held) override;
    void pressed(PanelPart part, const PanelPointer &p) override;
    void dragged(PanelPart part, const PanelPointer &p) override;
    void released(PanelPart part, const PanelPointer &p) override;
    void pressCancelled(PanelPart part) override;
    void hovered(PanelPart part, std::optional<Point> at) override;
    bool cursorWanted(PanelPart part, Point at) override;
    bool wheel(const WheelInput &w, WheelPhase phase) override;
    bool shortcut(const KeyInput &k) override;
    bool wantsKey(const KeyInput &k) const override;
    bool key(const KeyInput &k) override;
    void sawInput(InputSeen what, unsigned modifiers) override;

    void menuWanted(PanelPart part, std::optional<Point> at) override;
    void bandPressed() override;
    void bandBackPressed() override { goBackInBrowser(); }
    bool pillPressed() override;
    bool can(PanelCommand c) const override;
    void run(PanelCommand c) override;
    std::optional<std::size_t> playlist() const override { return shownPlaylist(); }
    metadb_handle_list selectedTracks() const override;
    GUID selectionType() const override;

    DropEffect dragOver(PanelDrop &drop, Point at, bool copy) override;
    void dragLeft() override;
    bool dropped(PanelDrop &drop, Point at, bool copy) override;
    void dragEnded(DropEffect effect) override;

    void tagFieldEnded(TagFieldEnd how) override;
    void findEdited(std::string_view typed) override;
    void findStepped(bool backward) override;
    void findClosed(bool selectsMatch) override;
    void statusListClosed(std::optional<double> pressTime) override;

    // OpenPanel
    void playlistSwitched() override;
    void playlistSetChanged() override;
    void changesCame(const PlaylistChangesPtr &changes, const ChangedTracksPtr &tracks) override;
    void selectionChanged(const std::optional<PlaylistRef> &playlist, bool bound) override;
    void focusChanged(std::optional<size_t> from, std::optional<size_t> to, const std::optional<PlaylistRef> &playlist, bool bound) override;
    void playlistRenamed(const PlaylistRef &playlist) override;
    void newTrack() override;
    void playbackStopped() override;
    void queueChanged() override;
    void saveForQuit() override { m_quit.save(); }
    void stopForQuit() override { m_quit.stop(); }
    status::PanelFacts statusFacts(const std::optional<PlaylistRef> &active) const override;
    void showLine(const status::Line &line, bool stale) override;
    void hidePill() override;
    void setStatusItems(const std::vector<status::Item> &items) override;
    void closeStatusList() override;
    GroupSpec buildSpec() const override;
    bool idleForBuild() const override;
    bool showsBrowserOnScreen() const override;
    void previewLook(const PreviewLook &look) override;
    void endLook(bool keep) override;
    void notesChanged(const PlaylistRef &playlist) override;

    // For a note's dialog that ends, while the panel is there: nothing if it shows another playlist, or no header known.
    void revealNote(uint64_t id, const PlaylistRef &playlist);
    HasHeader headersIn(const PlaylistRef &playlist);   // good until the panel's next call

private:
    friend class PanelAccess;
    class HeaderSide;
    class ColumnsSide;
    class CoverSide;
    class Answers;
    template <class Host>
    class RowsSide;
    class ListSide;
    class GridSide;
    class Source;

    // PanelSidePort
    void setLayout(const DisplayLayout &layout) override { setLayout(layout, readNotes()); }
    size_t groupCount() override { return m_rows.groupStarts().size(); }
    IndexRange detectedGroups() override { return m_rows.detectedGroups; }
    void setDurations(const std::optional<SharedList<double>> &seconds) override;
    void reload() override;
    void redraw() override { m_view->redraw(PanelPart::List); }
    void setSelection(const IndexSet &selection) override;
    void setFocus(int64_t track) override;
    void setPlaying(int64_t track) override;
    void setEcho(int64_t track) override;
    void tracksMayHaveChanged() override;
    void closeTagEdit() override { endTagEdit(false); }
    void setPlaylist(const std::optional<PlaylistRef> &ref) override;
    void refreshNotes() override;
    void rowsGroupsChanged() override;
    void rowsReplaced() override;
    void rowsMayHaveMoved() override;
    void rowsEdited() override;
    void rowsLeft() override;
    void rowsAtPlace() override;
    void rowsTagged(const TrackList &tracks, const std::vector<IndexRange> &positions, bool byTrack) override;
    void adoptStyle(const std::optional<PlaylistRef> &ref) override;
    void headerSortShows(const std::optional<PlaylistRef> &ref) override;
    void linksShow(const std::optional<PlaylistRef> &ref) override;
    void findShows() override;
    void boundShows(const std::optional<PlaylistRef> &ref) override;
    void openWillBegin() override;
    void openBegan(const std::optional<PlaylistRef> &ref) override;
    void landed() override;
    void flushNoted() override;
    void watchKnobRelease() override { m_knob->start(); }
    std::optional<size_t> playing(const PlaylistRef &ref) override { return m_host->playingItem(ref); }
    std::optional<size_t> echo(const PlaylistRef &ref) override;
    void followSelection(SelectionMoment moment) override { m_holder->follow(moment); }

    // ViewportProbe
    std::optional<ScrollAnchor> capture() override;
    void apply(const ScrollAnchor &anchor) override;
    void center(size_t index) override;
    double viewportHeight() override { return m_laid.h; }
    double screenHeight() override { return m_view->screenHeight(); }
    double rowHeight() override;
    bool isDragSession() override { return m_dragging; }
    bool frameIsReal() override { return m_view->scene().inWindow; }
    bool isKnobHeld() override { return m_view->scrollHeld(); }
    std::optional<double> offsetOf(size_t index) override;

    // StyleMenuPreview::Panel
    bool styleFixed() override { return m_params.style.has_value(); }
    void beginPreview() override;
    void preview(std::int64_t choice) override;
    void revertPreview() override;
    void endPreview() override;

    // TrackMenuPort
    bool linksLive() override;
    std::optional<search::TrackSource> sourceOf(const std::string &location, uint32_t subsong, const std::vector<SourceRelations::Relation> &asked) override;
    void navigate(BrowserLinks::Navigation go) override;
    bool browserVisible() override;
    std::optional<std::vector<MenuItem>> styles() override;
    RowDecorators *decorators() override { return m_decorators.get(); }
    void askText(TextPrompt prompt, std::function<void(std::optional<std::string>)> onMain) override { m_view->askText(std::move(prompt), std::move(onMain)); }
    void showSelectionInBrowser() override;
    void removeSelection() override;

    // Life
    enum class Life { New, Open, Closed };
    bool open() const { return m_life == Life::Open; }
    bool closing() const { return m_parts->closing->isShuttingDown(); }
    void begin();
    void end();
    void leaveWindow();
    void decorate(bool on);
    void observe();
    void saveState();
    void stopState();
    Executor &executor() const { return *m_parts->services.executor; }
    SettingsStore &store() const { return *m_parts->services.settings; }
    double now() const;
    void say(std::string_view line) const;
    void hop(Task task);
    void flush() { flushNoted(); }

    // Frames and look
    ui::SizeVariant headerSize() const { return static_cast<ui::SizeVariant>(m_settings.headerBarSize); }
    bool hasBand() const { return showsBand(m_params); }
    bool headerShownFor(const SimPlaylistSettings &settings) const;
    double headerTopFor(const SimPlaylistSettings &settings) const;
    void placeParts();
    void placePill();
    void metrics();

    // Settings and styles
    SimPlaylistSettings read() const;
    SimPlaylistSettings storedSettings();
    std::optional<PlaylistRef> kindShown() const;
    KindRoleBind kindRole() const;
    KindPin kindPinFor(const std::optional<PlaylistRef> &shown) const;
    void settingsChanged();
    unsigned foldStored();   // the classes that differed (SettingsReader.h)
    void applySettings(const SimPlaylistSettings &next, unsigned classes);
    void applySettings(const SimPlaylistSettings &next, unsigned classes, const std::optional<ScrollAnchor> &anchor);
    void takeSettings(const SimPlaylistSettings &next);
    void loadRowsIfShown();
    void refreshBrowserKind();
    void browsingChanged();
    ViewportMark mark() const;
    StylePin previewPin();
    std::optional<ScrollAnchor> selectedInView();
    std::optional<double> offsetAfter(const ScrollAnchor &anchor);
    bool previewInSamePlaylist() const { return m_previewPlaylist == m_shownRef; }
    void applyStep(const StylePreviewStep &step, StylePreviewKind kind, std::int64_t choice = -1);
    void beginPreview(StylePreviewOwner owner);
    void revertPreview(StylePreviewOwner owner);
    void followLook();
    bool endLookIfPinnedAway();
    void commitStyle(std::int64_t choice);
    void toggleAlbumColors();
    void tellSettings();
    std::vector<MenuItem> styleItems();
    void pinAt(Point at);
    void showStyleMenu(PanelPart part, Point at);
    void withStyleMenu(PanelMenu &menu, int submenu, std::function<void(int id)> chosen);
    bool styleChosen(int id);

    // The playlist
    std::optional<size_t> shownPlaylist() const;
    std::optional<size_t> textPlaylist() const;
    void playlistOpened();
    void roleTargetChanged();

    // Rows
    DisplayStyle style() const { return acceptedDisplayStyle(m_settings.displayStyle); }
    const GridLayout *grid() const;
    const Size &visible() const { return m_laid; }
    Rect visibleRect() const;
    Size contentSize() const;
    void document() { document(m_offset); }
    void document(Point offset);
    void scrollTo(double top) { document({m_offset.x, top}); }
    void reveal(const Rect &item);          // scrolls as little as it takes
    void revealInMiddle(const Rect &item);
    ListMetrics listMetrics() const;
    PaintState paintState() const;
    const columns::Columns &shownColumns() const;
    int64_t rowAt(Point at) const;
    Rect rowBox(int64_t row) const;
    int64_t indexAt(Point at) const;
    void forgetTexts();
    using Texts = std::shared_ptr<const std::vector<std::string>>;
    Texts textsOf(int64_t index) const;
    double lineOf(const Font &font) const;
    std::string headingTitle(int64_t group) const;
    double shownSeconds(int64_t group) const;
    std::string artCaption(int64_t row) const;
    void prepareCovers();
    void prepareCoversIfOpen() { if (m_view->scene().inWindow) prepareCovers(); }
    bool redrawCovers();
    void markCoversOutside();
    int coverPixels() const;
    void takeListSize();
    void viewportMoved();
    void pushSelection();
    void selectionMayServe();
    void selectAndShow(int64_t index);

    // Keys and what they do
    void activate(int64_t index);
    void playPause();
    bool takesDelete(const KeyInput &k);
    bool showInBrowser();
    void undo();

    // Columns
    void columnsShown();
    void updateHeader();
    std::optional<std::string> sortPatternOf(const columns::Column &column) const;
    void sortColumn(const columns::ColumnPtr &column, std::optional<bool> descending);
    void sortEnded(ColumnSortEnd end, const PlaylistRef &ref, const std::string &key, bool descending);
    void showColumnMenu(int column, Point at);
    void columnsReplaced(DisplayStyle in, columns::Columns &shown, columns::Columns next);

    // Menus, drags
    metadb_handle_list tracksAt(const IndexSet &indices) const;
    metadb_handle_ptr trackAt(int64_t index) const;
    void leaveForInput();
    PanelMenu trackMenu(metadb_handle_list_cref tracks, int64_t clicked);
    PanelMenu columnMenu(int column);
    PanelDragContent dragContent(const IndexSet &indices, const std::optional<DragCapture> &capture) const;   // no capture: they couldn't be read
    PanelDragContent takeForDrag(const IndexSet &indices);   // kept as well, for a drop in this process
    void startDrag();
    bool receive(PanelDrop &drop, int64_t index, bool copy, bool captured);
    bool canStepFind() const { return m_find.open && m_find.model.model().count() > 0; }
    std::optional<Point> focusPoint() const;
    int64_t dropRowAt(Point at);
    void dropMark(int64_t row);
    bool browserList() const;
    void insertTracks(metadb_handle_list_cref tracks, int64_t index);
    bool movesAreCopies();
    static void letGoOfDrag();

    // Links
    bool showsBrowser() const { return m_linksOffered && m_showsBrowser; }
    void offerLinks();
    void endLinks();
    void goToLink(const BrowserLinks::Link &link);
    metadb_handle_ptr linkTrack(int64_t index) const;
    BrowserLinks::LinkKind headingLink(IndexRange tracks) const;

    // Notes
    static constexpr uint64_t kNoNote = 0;   // no note has this id
    struct NotePlace;
    std::vector<ShownNote> readNotes() const;
    bool showsNotes() const;
    void setLayout(const DisplayLayout &layout, std::vector<ShownNote> notes);
    void setNotes(std::vector<ShownNote> notes);
    void placeNotes();
    int64_t rowOfNote(uint64_t id) const;    // -1: it isn't shown
    std::optional<uint64_t> noteAt(Point inDocument) const;   // whose press it is: kNoNote for nobody's, none for a track's or an album's
    NotePapers papers() const;                // only while showsNotes
    const ShownNote *noteOverTrackAt(Point inDocument) const;
    void showLook(uint64_t id, const NoteLook &look);
    void dragCorner(Point at);
    void releaseNote(const PanelPointer &p);
    void changeLook(uint64_t id, const NoteLook &look);
    std::optional<Cursor> cornerCursor(Point at) const;
    bool showCornerCursor(std::optional<Point> at);   // true: the pointer is on a corner
    void recheckCornerCursor();
    void editNote(uint64_t id);
    void showNoteMenu(uint64_t id, Point at);
    std::shared_ptr<NotePlace> notePlace(int64_t index, std::optional<std::vector<MenuItem>> &items);   // for Add Note on this track
    bool addNote(int id, const std::shared_ptr<NotePlace> &place);

    // Tag editing
    struct TagCheck;
    struct TagRequest;
    struct TagToken;
    void askForTag(const std::string &columnId, const std::string &pattern, int64_t index, uint64_t serial);
    void tagRead(uint64_t request, const std::optional<std::vector<std::string>> &raw);
    void answerTag(std::shared_ptr<TagToken> token);
    void openTagField(const TextPlace &place, std::shared_ptr<TagToken> token);
    void placeTagField();
    void endTagEdit(bool focusAtOnce);
    void leaveTagField();
    void saveLeftTag();
    bool tagIsAt(int64_t index) const;
    bool saveTag(TagToken &token, const std::string &typed);
    void releaseTags();

    // Find
    void openFind();
    void buildFindIndex();
    void findIndexReady(FindIndexPtr index, uint64_t generation);
    bool stepFind(bool backward);
    void showMatches();
    void revealMatch();
    void closeFind(bool selectsMatch);

    // Band
    void refreshBand();
    void refreshRoleBand();
    void showBand(RoleBandState state, std::string_view label, bool canSave);
    size_t bandPlaylist() const;
    void createRolePlaylist();
    void goBackInBrowser();
    bool backInBrowser();
    RolePanelPlan rolePlan();
    void saveRolePlaylist();
    void scheduleRoleEnsure();
    void ensureRole();

    // Status
    void openStatusList();
    void tellPillTip();
    void panelWentAway();
    void statusPanelsChanged();

    PanelView *m_view;               // from closed() on one that isn't there, so nothing asks the window any more
    PanelView *const m_window;
    const std::shared_ptr<const PanelParts> m_parts;
    HostParameters m_words;
    PanelHostParams m_params;
    Life m_life = Life::New;
    PanelQuit m_quit{[this] { saveState(); }, [this] { stopState(); }};
    bool m_stopped = false;

    SimPlaylistSettings m_settings;
    SimPlaylistSettings m_styled;    // m_settings as its style draws them
    KindPin m_kind;
    PanelFrames m_frames;
    bool m_placed = false;
    Size m_laid;                     // the list's visible part, as the rest here goes by it
    double m_lineHeight = 0;

    // What is shown
    std::optional<PlaylistRef> m_shownRef;
    LayoutModel m_rows;
    SelectionModel m_selection{m_rows};
    bool m_anySelected = false;   // as the window was told last
    std::vector<std::string> m_headings;
    std::vector<ShownNote> m_notes;       // Grid's too, which doesn't show them
    std::vector<ShownNote> m_rowNotes, m_overNotes;   // those shown: with a row, as m_rows numbers them, and over a track
    std::optional<SharedList<double>> m_durations;
    uint64_t m_generation = 0;
    int64_t m_playing = -1, m_echo = -1;
    Point m_offset;
    Size m_documentSize;
    double m_groupWidth = 0;
    double m_gutter = 0;
    int64_t m_dropRow = -1;
    bool m_dragging = false;
    std::optional<bool> m_takesCopies;   // of the drag that is over it
    std::optional<Point> m_pressed;      // in the view: a correction or the wheel moves the rows under a mouse that hasn't moved
    std::optional<uint64_t> m_notePress;  // as noteAt says; it selects, drags and plays nothing
    NotePress m_noteHold;                 // what it does to a sticky note
    std::optional<Point> m_pointer;       // over the list, as heard last; kept only for the corners' cursor
    bool m_cornerCursor = false;          // it's the one shown
    bool m_focusRingHidden = false;

    // Each with the panel, from opened() on
    std::shared_ptr<SdkPlaylists> m_host;
    PanelTarget m_target;
    ConfigAnchorStore m_anchors;
    std::unique_ptr<ProfileLayoutStore> m_layouts;
    std::unique_ptr<LayoutDetection> m_detector;
    PanelSide m_side;
    std::unique_ptr<PlaylistViewportSession> m_session;
    std::shared_ptr<PanelCommands> m_commands;
    std::unique_ptr<PanelSelection> m_holder;
    std::unique_ptr<KnobWatch> m_knob;
    std::unique_ptr<PanelTrackMenu> m_trackMenu;

    std::unique_ptr<ListSide> m_list;
    std::unique_ptr<GridSide> m_gridHost;
    ListInput m_input;
    mutable GridViewModel m_grid;
    LinkSession m_links;
    TagEditSession m_edit;

    std::unique_ptr<HeaderSide> m_headerEvents;
    std::unique_ptr<HeaderBarModel> m_header;
    std::unique_ptr<ColumnsSide> m_columnsHost;
    std::unique_ptr<PanelColumns> m_columns;
    std::unique_ptr<ColumnTexts> m_texts;
    columns::Columns m_drawn;
    columns::Columns m_rowsColumns = columns::defaultRowsColumns();
    SortMarkKeeper m_sortMark;
    mutable BoundedCache<int64_t, Texts> m_textCache{1000, 0};   // of the style that is shown
    std::unique_ptr<Source> m_source;                            // what the last plan was made from

    DecorationCache<> m_decorationCache;
    std::unique_ptr<Answers> m_answers;
    std::unique_ptr<RowDecorators> m_decorators;
    std::unique_ptr<PanelDecorations> m_decorations;
    std::unique_ptr<CoverSide> m_coverView;
    std::unique_ptr<art::PanelCovers> m_covers;

    // Styles
    StylePreview m_preview;
    StyleSwitchPin m_switchPin;
    std::unique_ptr<StyleMenuPreview> m_styleMenu;
    std::optional<PlaylistRef> m_previewPlaylist;
    ViewportMark m_previewMark;
    bool m_pinHeldAtPreview = false;
    enum class PinFrom { Selection, Track, Capture } m_pinFrom = PinFrom::Selection;
    int64_t m_pinTrack = -1;

    // Links and tags
    bool m_linksOffered = false, m_showsBrowser = false;
    uint64_t m_listSerial = 0;
    TimerToken m_linkTimer;
    std::shared_ptr<TagRequest> m_tagRequest;
    std::shared_ptr<TagToken> m_tag;
    struct LeftTag {
        std::shared_ptr<TagToken> token;
        std::string typed;
        uint64_t away = 0;           // m_away then
    };
    std::optional<LeftTag> m_leftTag;   // of a field the focus has left, until it is saved
    Rect m_field;                    // where the tag field is
    uint64_t m_tagSerial = 0, m_away = 0;

    // Find
    struct Find {
        bool open = false;
        std::string text;
        find::PlaylistFind model;
        std::shared_ptr<Lane> lane;
        std::shared_ptr<std::atomic<bool>> cancel;
        uint64_t generation = 0;
        bool revealOnReady = false;
        std::optional<PlaylistRef> builtFor;
        TimerToken rebuild;
        IndexSet matches;
        int64_t current = -1;
    } m_find;

    // Band
    RoleBandState m_band = RoleBandState::Waiting;
    std::string m_bandText, m_bandNote;
    BandButton m_bandButton;
    BandBack m_bandBack;
    TimerToken m_bandNoteEnd;

    // Status
    status::PillModel m_pill;
    std::optional<Rect> m_pillFrame;
    ToolTip m_pillTip;               // as the window was told last
    std::vector<status::Item> m_statusItems;
    bool m_listOpen = false;
    bool m_inPlace = false, m_windowActive = false;   // the scene's, as it was last
    const void *m_inWindow = nullptr;
    status::PanelId m_drawOrder = status::kNoPanel;

    TimerToken m_focusRing;
    std::vector<Notices::Token> m_heard;
    LifeToken m_alive;
};

JL_COMPONENT_END
