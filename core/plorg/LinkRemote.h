//
//  LinkRemote.h
//  foo_plorg
//
//  Between LinkEngine and what it works with: foobar2000's tracks on one side,
//  the programs whose playlists can be linked on the other. What links show the
//  user is in LinkModel.h.
//

#pragma once

#include "plorg/LinkModel.h"
#include "plorg/LinkRecord.h"
#include "plorg/Organizer.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

struct TrackInfo {
    std::vector<std::string> artists, titles, albums, isrcs, tidalIds;  // each value of the tag
    double seconds = 0;
};

// Tracks of foobar2000 in some order. Any thread, and any thread may be the
// last to let go of them.
struct HubTracks {
    virtual ~HubTracks() = default;
    virtual size_t count() const = 0;
    virtual TrackPlace place(size_t i) const = 0;
    virtual bool hasInfo(size_t i) const = 0;                 // foobar2000 has read its tags
    virtual std::optional<TrackInfo> info(size_t i) const = 0;  // nothing: not read yet
};
using HubTracksPtr = std::shared_ptr<const HubTracks>;  // never null

// foobar2000's tracks for links. Main thread only, but for nativePath(). What
// foobar2000 throws goes through.
struct LinkHub {
    virtual ~LinkHub() = default;

    virtual bool libraryReady() = 0;  // the Media Library has loaded
    virtual HubTracksPtr library() = 0;
    virtual HubTracksPtr tracks(size_t playlist) = 0;
    // As they are, without a look at the files. Nothing if foobar2000 can't have one of them.
    virtual std::optional<HubTracksPtr> tracksAt(const std::vector<TrackPlace> &places) = 0;
    virtual void loadTags(const HubTracks &tracks, const std::vector<size_t> &rows) = 0;  // in the background

    virtual bool locked(size_t playlist) = 0;  // so that tracks can't be added, removed or moved
    virtual void backUp(size_t playlist) = 0;  // for the user's Undo
    // False: refused.
    virtual bool remove(size_t playlist, const std::vector<size_t> &rows) = 0;
    virtual bool insert(size_t playlist, size_t position, const HubTracks &tracks) = 0;
    virtual bool reorder(size_t playlist, const std::vector<size_t> &order) = 0;  // order[new] = old

    // Any thread. The file at a location that is no plain path; empty: foobar2000 can't tell.
    virtual std::string nativePath(const std::string &location) = 0;

    // foobar2000 quits: tracks that are still held are never let go.
    virtual void quit() = 0;
};

// What a remote reads for one link.
struct LinkReadRequest {
    LinkRecord link;
    std::vector<std::string> hub;  // hubNative() of the playlist's items
    HubTracksPtr tracks;           // parallel to hub; null: there is no playlist yet
};

struct LinkReadJob {
    std::vector<LinkReadRequest> requests;
    bool force = false;               // also read what can't have changed
    HubTracksPtr library;
    uint64_t libraryGeneration = 0;   // changes when the Media Library does
};
using LinkReadJobPtr = std::shared_ptr<LinkReadJob>;

struct LinkRead {
    enum class State {
        Read,
        New,        // it is still to be made
        Unchanged,  // both sides are as after the last sync: nothing else is filled in
        Gone,
        Failed,     // problem says why
    } state = State::Failed;
    std::string problem;                          // a sentence
    std::string name;                             // Read
    std::vector<std::string> folderPath;          // Read
    std::vector<std::string> remoteNatives;
    std::vector<std::string> hubIds, remoteIds;   // parallel to the request's hub, and to remoteNatives
    // Ids one side can't have now -> the reason, for people.
    std::map<std::string, std::string> notInRemote, notInHub;
    std::map<std::string, std::string> hubLocations;  // id -> location of a track to add to the hub
    std::map<std::string, std::string> labels;        // id -> "Artist - Title", of tracks only one side has
    std::set<std::string> unconfirmed;            // ids that rest on a search
    std::string stamp;                            // the remote's state that was read
};

// What one link's remote playlist shall hold.
struct LinkWrite {
    std::string linkId;
    std::vector<std::string> ids;
    std::vector<std::string> folderPath;  // New: where to make it
    std::string name;
};

struct LinkWritten {
    std::string problem;                  // a sentence; "" = written and read back
    std::vector<LinkBaseItem> remote;     // what it holds now
    std::string name;
    std::vector<std::string> folderPath;
};

struct LinkSession {
    virtual ~LinkSession() = default;
};

// A finished read. What a write needs of it is kept in session; let go of it
// as soon as it is clear that nothing is written.
struct LinkReadResult {
    std::map<std::string, LinkRead> links;  // by link ID
    std::shared_ptr<LinkSession> session;
};

struct LinkWriteResult {
    std::map<std::string, LinkWritten> links;  // by link ID
    std::string stamp;                         // the remote's state after it; "" = unknown
};

using LinkReadResultPtr = std::shared_ptr<LinkReadResult>;
using LinkWriteResultPtr = std::shared_ptr<LinkWriteResult>;

// A program whose playlists can be linked. Main thread only; answers come on
// the main thread too. LinkEngine never asks for two things at once.
struct LinkRemote {
    using WhyNot = std::optional<std::string>;  // a sentence
    struct Events {
        // The other program was closed and is done saving. It was opened at
        // openedAt (seconds since 1970, 0 = unknown); a write after that may be
        // undone now.
        std::function<void(int64_t openedAt)> closed;
        std::function<void()> canPlaceMore;  // something waiting tracks may wait for has come, e.g. a disk
        std::function<void()> changed;       // whyNotWritable() or statusText()
    };
    virtual ~LinkRemote() = default;

    virtual std::string kind() const = 0;         // LinkRecord::kind
    virtual std::string displayName() const = 0;  // "Traktor"
    virtual bool allowsDuplicates() const = 0;    // a playlist can hold a track twice

    virtual void start(Events events) = 0;
    // Never waits for anything slow. Nothing calls back afterwards.
    virtual void stop() = 0;
    virtual void settingsChanged() = 0;

    virtual WhyNot whyNotWritable() = 0;    // for "changes wait until ..."
    virtual std::string statusText() = 0;   // a sentence or two on its state, for the preferences
    virtual void refreshStatus(std::function<void()> done) = 0;  // looks at it anew, for statusText()

    // The folder that holds everything, or null and a problem.
    virtual void loadTree(std::function<void(std::shared_ptr<const RemoteNode> root, const WhyNot &problem)> done) = 0;
    virtual std::string newRemoteId() = 0;                    // for a playlist that is still to be made
    virtual WhyNot whyNotName(const std::string &name) = 0;   // for a playlist or folder
    // The folder rules used while none are saved. Uses job's library.
    virtual void suggestRules(LinkReadJobPtr job, std::function<void(const std::vector<FolderRule> &rules, const WhyNot &problem)> done) = 0;

    virtual void read(LinkReadJobPtr job, std::function<void(LinkReadResultPtr)> done) = 0;
    // All at once. beforeWrite is called on another thread right before
    // something is changed; false calls the write off.
    virtual void write(std::vector<LinkWrite> writes, std::shared_ptr<LinkSession> session, std::function<bool()> beforeWrite,
                       std::function<void(LinkWriteResultPtr)> done) = 0;
};

JL_COMPONENT_END
