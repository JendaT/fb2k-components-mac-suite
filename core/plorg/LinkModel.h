//
//  LinkModel.h
//  foo_plorg
//
//  What playlist links show the user, and what the dialogs ask of them. A link
//  ties a foobar2000 playlist (the hub) to a playlist of another program (the
//  remote).
//

#pragma once

#include "common/Geometry.h"
#include "plorg/LinkPolicy.h"
#include "plorg/TraktorPathMap.h"
#include "plorg/TreeRow.h"

#include <cstddef>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// One link, as it was when it was asked for.
struct LinkInfo : LinkedPlaylist {
    std::string id;
    std::string playlistId, playlistName;  // foobar2000's: the GUID as text, and the name (path-encoded)
    std::string remoteId;                  // RemoteNode's
};

// A folder or playlist of the remote.
struct RemoteNode {
    std::string name;
    std::vector<std::string> path;       // the folders it is in, outermost first
    bool isFolder = false;
    std::vector<RemoteNode> children;    // folders
    std::string remoteId;                // playlists, as what follows
    size_t trackCount = 0;
    std::optional<std::string> problem;  // why it can't be linked
};

// The tracks a new link starts with.
enum class LinkStart { Both, Remote, Foobar };

// One line of a review.
struct LinkLine {
    LinkRow::Kind kind = LinkRow::Kind::Added;
    bool inFoobar = false;  // the side it happens on, or waits to be added to
    std::string text;       // "Artist - Title"
    std::string reason;     // waiting: why
};
using LinkLines = std::shared_ptr<const std::vector<LinkLine>>;  // never null

// What an update would do, with one choice of mode and order.
struct LinkPreview {
    LinkLines lines;
    std::string summary;                        // "Traktor +3 -1, foobar2000 +2"
    bool orderConflict = false;                 // ask for an order
    std::optional<std::string> removalWarning;  // when much would be removed
};

// A link the user has to decide about. It keeps what was read, so it can show
// any choice without reading again.
struct LinkReview {
    std::string linkId;
    std::string remoteName;          // "Traktor"
    std::vector<std::string> notes;  // sentences, e.g. "This is the first sync."
    LinkMode suggestedMode = LinkMode::Merge;

    LinkPlanInput input;             // its mode and order are not used
    std::map<std::string, std::string> labels;                 // id -> "Artist - Title", of tracks only one side has
    std::map<std::string, std::string> notInRemote, notInHub;  // ids one side can't have now -> why
    std::string fingerprint;                                   // listsFingerprint() of both sides
    bool remoteIsNew = false;                                  // it is still to be made

    LinkPlan plan(LinkMode mode, LinkOrder order) const;
    LinkLines lines(const LinkPlan &plan) const;
    // LinkOrder::Auto is right until the preview has an order conflict.
    LinkPreview preview(LinkMode mode, LinkOrder order) const;
};
using LinkReviewPtr = std::shared_ptr<const LinkReview>;

LinkMode suggestedMode(const LinkRecord &link);

// The user's decision. review: the one that was shown; if the playlists have
// changed since, nothing is applied.
struct LinkChoice {
    LinkReviewPtr review;
    LinkMode mode = LinkMode::Merge;
    LinkOrder order = LinkOrder::Auto;
};

enum class LinkOutcome {
    Done,     // both sides
    Later,    // foobar2000's side; the other waits, see message
    Changed,  // not applied: the playlists changed since they were shown; there is a new review
    Failed,   // not applied, or not all of it, see message
};
struct LinkResult {
    std::string linkId;
    LinkOutcome outcome = LinkOutcome::Done;
    std::string message;  // a sentence; empty with Done
};

// A column of a list in a dialog.
struct ListColumn {
    enum class Sizing { Shared, User, Fixed };  // gets a part of the list's width; only the user changes it; nobody does
    const char *id, *title;
    double width, minWidth;
    Sizing sizing = Sizing::Shared;
};

// The links with Traktor. Main thread only; so are the answers, which may come
// before the call returns. "why not" is a sentence, nothing means it was done.
struct PlaylistLinks {
    using WhyNot = std::optional<std::string>;
    virtual ~PlaylistLinks() = default;

    virtual bool active() = 0;     // switched on, and they can be used
    virtual WhyNot problem() = 0;  // switched on, but

    virtual std::vector<LinkInfo> links() = 0;
    // The tracks of a link that only one side can have, with the reasons.
    virtual LinkLines waitingLines(const std::string &linkId) = 0;

    // Review
    virtual std::vector<LinkReviewPtr> reviews() = 0;
    // Reads both sides again, changes foobar2000's playlists, and Traktor's if
    // it is closed. One result per choice.
    virtual void apply(std::vector<LinkChoice> choices, std::function<void(const std::vector<LinkResult> &)> done) = 0;
    virtual void skip(const std::string &linkId) = 0;  // no review until one of its playlists changes again
    virtual void checkNow() = 0;                       // reads everything again

    // Making links. A new one is first reviewed.
    virtual void loadRemote(std::function<void(std::shared_ptr<const RemoteNode> root, const std::optional<std::string> &problem)> done) = 0;
    virtual WhyNot whyNotName(const std::string &name) = 0;  // for a new playlist or folder of the remote
    virtual WhyNot link(const std::string &playlistName, const RemoteNode &playlist, LinkStart start) = 0;
    // To a playlist that is made when the remote is next written, with the folders that aren't there.
    virtual WhyNot linkToNew(const std::string &playlistName, const std::string &name, const std::vector<std::string> &folder) = 0;
    // Gives a link another playlist of the remote. It starts over, with a review.
    virtual WhyNot relink(const std::string &linkId, const RemoteNode &playlist, LinkStart start) = 0;
    virtual void unlink(const std::string &linkId) = 0;  // neither playlist is changed
    // Makes a foobar2000 playlist with the tracks of a remote one, in a folder of the tree. newName: nothing if there is
    // no playlist. message: a sentence, empty if all of it went well.
    virtual void import(const RemoteNode &playlist, const std::vector<std::string> &folder, bool linked,
                        std::function<void(const std::optional<std::string> &newName, const std::string &message)> done) = 0;

    // Where Traktor's files are
    virtual std::optional<std::vector<FolderRule>> savedRules() = 0;  // nothing: none saved, suggested ones are used
    virtual void saveRules(const std::vector<FolderRule> &rules) = 0;
    virtual void suggestRules(std::function<void(const std::vector<FolderRule> &rules, const std::optional<std::string> &problem)> done) = 0;
};

JL_COMPONENT_END
