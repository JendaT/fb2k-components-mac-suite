//
//  LinkEngine.h
//  foo_plorg
//
//  Keeps foobar2000 playlists in step with the Traktor playlists they are
//  linked to. A change made in foobar2000 is written to Traktor by itself once
//  Traktor is closed; anything else becomes a review the user decides about.
//  See FOUNDATION.md, "Playlist links".
//
//  Playlists are named by their foobar2000 (path-encoded) names. Main thread
//  only. Answers don't come any more once links were switched off or
//  foobar2000 quits.
//

#pragma once

#include "plorg/LinkRemote.h"
#include "plorg/PlaylistRoles.h"
#include "plorg/PlorgDisk.h"

#include <atomic>
#include <deque>
#include <set>

JL_COMPONENT_BEGIN(plorg)

class LinkEngine final : public PlaylistLinks {
public:
    struct Services {
        PlaylistTree &tree;
        std::shared_ptr<OrganizerHost> playlists;
        std::shared_ptr<PlaylistIds> ids;
        std::shared_ptr<LinkHub> hub;
        std::function<std::shared_ptr<LinkRemote>()> makeRemote;  // each time links are switched on
        std::shared_ptr<SettingsStore> settings;
        std::shared_ptr<Files> files;
        std::shared_ptr<PlorgDisk> disk;
        std::shared_ptr<Log> log;
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Clock> clock;
        MakeNode make = makeNode;  // the tree's
    };
    explicit LinkEngine(Services services);

    ObserverList<> changed;          // links, their state, the reviews or the status text
    // There is something new to review: right after a playlist was linked, or
    // after Traktor was closed (if the user wants that).
    ObserverList<> reviewSuggested;

    void start(std::string storePath, std::string profile);  // where links are kept, and foobar2000's profile as it names it
    void stop();                     // foobar2000 quits
    void settingsChanged();          // after a traktor_* or mirror_* setting changed

    // Cheap enough for drawing a row.
    std::optional<LinkInfo> linkOf(const std::string &playlistName);
    WhyNot whyNotLinkable(const std::string &playlistName);  // to Traktor
    // One or two sentences: the collection that was found, whether Traktor runs.
    std::string statusText();
    void refreshStatus();            // looks at the collection for statusText, if it has not been read yet

    // foobar2000's callbacks. Those for a playlist return at once unless it is linked.
    bool isLinked(size_t playlist) { return linkedAt(playlist).has_value(); }
    void playlistEdited(size_t playlist);
    void itemsReplaced(size_t playlist, const Replacements &replaced);
    void playlistRenamed(size_t playlist, const std::string &name);
    void playlistsRemoved();
    void libraryChanged();           // tracks came or went
    void libraryTagsChanged() { libraryGeneration_++; }
    void libraryLoaded();

    // PlaylistLinks
    bool active() override { return active_; }
    WhyNot problem() override { return problem_; }
    std::vector<LinkInfo> links() override;
    LinkLines waitingLines(const std::string &linkId) override;
    std::vector<LinkReviewPtr> reviews() override;
    void apply(std::vector<LinkChoice> choices, std::function<void(const std::vector<LinkResult> &)> done) override;
    void skip(const std::string &linkId) override;
    void checkNow() override { requestRun(true, Suggest::No); }
    void loadRemote(std::function<void(std::shared_ptr<const RemoteNode>, const std::optional<std::string> &)> done) override;
    WhyNot whyNotName(const std::string &name) override { return remote_ ? remote_->whyNotName(name) : std::nullopt; }
    WhyNot link(const std::string &playlistName, const RemoteNode &playlist, LinkStart start) override;
    WhyNot linkToNew(const std::string &playlistName, const std::string &name, const std::vector<std::string> &folder) override;
    WhyNot relink(const std::string &linkId, const RemoteNode &playlist, LinkStart start) override;
    void unlink(const std::string &linkId) override;
    void import(const RemoteNode &playlist, const std::vector<std::string> &folder, bool linked,
                std::function<void(const std::optional<std::string> &, const std::string &)> done) override;
    std::optional<std::vector<FolderRule>> savedRules() override;
    void saveRules(const std::vector<FolderRule> &rules) override;
    void suggestRules(std::function<void(const std::vector<FolderRule> &, const std::optional<std::string> &)> done) override;

private:
    // What is known about a link besides what is stored.
    struct Status {
        LinkState state = LinkState::NotChecked;
        std::string sentence = "Not checked yet.";
        bool forRemote = false;  // Waiting: until the remote can be written
        bool retry = false;      // something may turn up that it waits for
        bool edited = false;     // since it was last compared
        LinkLines waitingLines;
        Status();
    };
    // A link whose remote is being written.
    struct InFlight {
        LinkPlan plan;
        LinkItems hub;  // what the foobar2000 playlist held then
    };
    enum class Suggest { No, IfWanted, Yes };
    using Results = std::vector<LinkResult>;
    using Finish = std::function<void(const Results &)>;

    void switchOn();
    void switchOff();
    void save();
    void saveSoon();  // once for a series of small changes
    void writeStore();
    void linksChanged();
    void writeKinds();
    LinkRecord *record(const std::string &linkId);

    void enqueue(Task job);
    void nextJob();
    void jobDone();
    void requestRun(bool force, Suggest suggest);
    LinkReadJobPtr newReadJob();

    std::optional<Uuid> linkedAt(size_t playlist);
    std::optional<size_t> playlistOf(const std::string &id);
    void edited(const Uuid &playlist);
    void runAfterEdits();
    void waitForEdits(MonoTime delay);
    void lookForPlaylists();
    void remoteClosed(int64_t openedAt);
    bool someLinkRetries() const;
    std::vector<std::string> nativesOf(size_t playlist);

    void wait(Status &status, std::string sentence, bool forRemote);
    void setState(const LinkRecord &link, LinkState state, std::string sentence);
    void markPlaylistGone(const LinkRecord &link);
    void markInSync(const LinkRecord &link, const LinkLines &waitingLines);

    void run(std::vector<LinkChoice> choices, bool force, Suggest suggest, Finish finish);
    void finishRun(const LinkReadJob &job, const LinkReadResultPtr &read, const std::vector<LinkChoice> &choices, Suggest suggest,
                   std::shared_ptr<Results> results, Finish finish);
    LinkPlanInput inputFor(const LinkRecord &link, const LinkRead &read);
    LinkOutcome handle(LinkRecord &link, const LinkReadRequest &request, const LinkRead &read, const LinkChoice *choice,
                       std::vector<LinkWrite> &writes, std::string &message);
    void suggest(const LinkReviewPtr &review, const LinkRecord &link);
    std::vector<std::string> notesFor(const LinkRecord &link, const LinkRead &read);
    void finishWrite(const LinkWriteResult &result, const LinkReadResult &read);
    WhyNot changePlaylist(size_t playlist, LinkItems &items, const LinkPlan &plan, const LinkRead &read, const LinkRecord &link);

    LinkInfo infoOf(const LinkRecord &link);
    WhyNot whyNotUsable(size_t playlist);
    WhyNot whyOff() const;
    WhyNot whyNotReady();
    WhyNot whyNotLinkable(const RemoteNode &playlist);
    LinkRecord newLink();
    void setPlaylist(LinkRecord &link, size_t playlist);
    void addLink(LinkRecord link);
    std::string importRead(LinkRecord link, const LinkRead &read, const std::string &leafName, const std::vector<std::string> &folder,
                           bool linked, std::optional<std::string> &newName);
    std::optional<std::string> newPlaylist(const std::string &leafName, const std::vector<std::string> &folder);

    Services services_;
    bool started_ = false, stopped_ = false, active_ = false;
    WhyNot problem_;
    LifeToken activation_;  // from when links are switched on until they are switched off
    LifeToken alive_;

    std::shared_ptr<LinkRemote> remote_;
    LinkStoreData store_;
    std::string storePath_, profile_;
    std::shared_ptr<Lane> storeLane_;
    std::shared_ptr<std::atomic<bool>> stored_ = std::make_shared<std::atomic<bool>>(true);  // the last save worked
    std::set<Uuid> linked_;  // what the callbacks look at first; empty unless links are on
    uint64_t libraryGeneration_ = 1;

    std::map<std::string, Status> status_;         // by link ID
    std::set<std::string> untrusted_;              // link IDs: foobar2000 was not quit properly
    std::map<std::string, LinkReviewPtr> reviews_;  // by link ID

    // One job runs at a time.
    std::deque<Task> jobs_;
    bool busy_ = false, runQueued_ = false, runForced_ = false;
    Suggest runSuggest_ = Suggest::No;
    std::string editing_;                       // ID of the link whose playlist is being changed here
    std::map<std::string, InFlight> inFlight_;  // by link ID

    MonoTime lastEdit_{};
    TimerToken editTimer_, saveTimer_;
};

JL_COMPONENT_END
