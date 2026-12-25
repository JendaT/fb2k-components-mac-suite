//
//  LinkTypes.h
//  foo_plorg_mac
//
//  The protocol between LinkService and the programs it links to. What it shows
//  the UI is in plorg/LinkModel.h.
//
//  A link ties a foobar2000 playlist (the hub) to a playlist of another
//  program (the remote). See FOUNDATION.md, "Playlist links".
//

#pragma once

#include "../fb2k_sdk.h"
#import <Foundation/Foundation.h>

#include "../Core/PlorgCore.h"
#include "plorg/LinkModel.h"

#include <cstdint>
#include <map>
#include <memory>
#include <set>
#include <string>
#include <vector>

// What a remote reads for one link.
struct LinkReadRequest {
    plorg_link::LinkRecord link;
    std::vector<std::string> hub;     // hubNative() of the playlist's items
    metadb_handle_list tracks;        // parallel to hub
};

struct LinkReadJob {
    std::vector<LinkReadRequest> requests;
    bool force = false;               // also read what can't have changed
    metadb_handle_list library;
    uint64_t libraryGeneration = 0;   // changes when the Media Library does
};

// handles may only be let go on the main thread, and not after foobar2000 quit.
typedef std::shared_ptr<LinkReadJob> LinkReadJobPtr;
LinkReadJobPtr PlorgNewLinkReadJob();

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
    plorg_link::LinkItems remote;         // what it holds now
    std::string name;
    std::vector<std::string> folderPath;
};

NS_ASSUME_NONNULL_BEGIN

// A finished read. What a write needs of it is kept in session; let go of it
// as soon as it is clear that nothing is written.
struct LinkReadResult {
    std::map<std::string, LinkRead> links;  // by link ID
    id _Nullable session = nil;
};

struct LinkWriteResult {
    std::map<std::string, LinkWritten> links;  // by link ID
    std::string stamp;                         // the remote's state after it; "" = unknown
};

typedef std::shared_ptr<LinkReadResult> LinkReadResultPtr;
typedef std::shared_ptr<LinkWriteResult> LinkWriteResultPtr;

@protocol PlorgLinkRemote;

@protocol PlorgLinkRemoteDelegate <NSObject>
// The other program was closed and is done saving. It was opened at openedAt
// (seconds since 1970, 0 = unknown); a write after that may be undone now.
- (void)linkRemote:(id<PlorgLinkRemote>)remote didCloseOpenedAt:(int64_t)openedAt;
// Something waiting tracks may wait for has come, e.g. a disk.
- (void)linkRemoteCanPlaceMore:(id<PlorgLinkRemote>)remote;
// whyNotWritable or statusText changed.
- (void)linkRemoteChanged:(id<PlorgLinkRemote>)remote;
@end

// A program whose playlists can be linked. Main thread only; completions come
// on the main thread. LinkService never asks for two things at once.
@protocol PlorgLinkRemote <NSObject>
@property (nonatomic, readonly) NSString *kind;         // LinkRecord::kind
@property (nonatomic, readonly) NSString *displayName;  // "Traktor"
@property (nonatomic, readonly) BOOL allowsDuplicates;  // a playlist can hold a track twice
@property (nonatomic, weak, nullable) id<PlorgLinkRemoteDelegate> delegate;

- (void)start;
// Never waits for anything slow. Nothing calls back afterwards.
- (void)stop;

// A sentence for "changes wait until ..."; nil = it can be written now.
- (nullable NSString *)whyNotWritable;
// A sentence or two on its state, for the preferences.
- (NSString *)statusText;

// The folder that holds everything, or null and an error.
- (void)loadTree:(void (^)(std::shared_ptr<const plorg_link::RemoteNode> root, NSString *_Nullable error))completion;

// For a playlist that is still to be made.
- (std::string)newRemoteId;
// Why a playlist or folder can't have this name; nil = it can.
- (nullable NSString *)problemWithName:(NSString *)name;

- (void)readLinks:(LinkReadJobPtr)job completion:(void (^)(LinkReadResultPtr result))completion;

// All at once. beforeWrite is called on another thread right before something
// is changed; NO calls the write off.
- (void)writeLinks:(std::vector<LinkWrite>)writes
           session:(nullable id)session
       beforeWrite:(BOOL (^)(void))beforeWrite
        completion:(void (^)(LinkWriteResultPtr result))completion;
@end

NS_ASSUME_NONNULL_END
