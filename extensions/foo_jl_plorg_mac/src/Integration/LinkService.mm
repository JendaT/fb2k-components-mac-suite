//
//  LinkService.mm
//  foo_plorg_mac
//
//  Keeps playlists in step with the ones they are linked to. See LinkService.h.
//
//  Everything here runs on the main thread. One job runs at a time: a run
//  reads all links' remote playlists in the background, comes back, checks
//  that the foobar2000 playlists are still what was compared, decides about
//  each link, changes foobar2000's playlists, and then has the remote written
//  once for all links.
//

#import "LinkService.h"

#import "TraktorRemote.h"
#import "../Core/ConfigHelper.h"
#import "../Core/PlorgPathCodec.h"
#import "../Core/PlorgTreeOps.h"
#import "../Core/TreeModel.h"
#include "../Core/MacDisk.h"
#include "plorg/LinkStore.h"
#include "plorg/TraktorSync.h"
#include "../../../../shared/jl_playlist_kinds.h"

#include <atomic>
#include <functional>
#include <unordered_map>

using namespace plorg_link;

NSNotificationName const PlorgLinksChangedNotification = @"PlorgLinksChangedNotification";
NSNotificationName const PlorgLinkReviewSuggestedNotification = @"PlorgLinkReviewSuggestedNotification";

namespace {

typedef std::vector<std::string> StringList;

const char kStoreFile[] = "plorg_links.json";
const char kStateOK[] = "ok";
const char kStateCreate[] = "createPending";
const NSTimeInterval kEditDelay = 30;

bool g_quitting = false;
// What the callbacks look at first. Empty unless links are on.
std::set<GUID, pfc::predicateGUID> g_linkedPlaylists;
uint64_t g_libraryGeneration = 1;

NSString *nsString(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

std::string utf8(NSString *s) {
    const char *c = s.UTF8String;
    return c ? c : "";
}

// The "linked" marks in jl.playlist.kinds (shared/jl_playlist_kinds.h), which
// SimPlaylist reads to show linked playlists in their own style. plorg is the
// family's only writer. The key has no "foo_plorg." prefix, so it doesn't go
// through plorg_config. Writes only when the text changes; "" clears the key.
void writeLinkedKinds(const std::vector<jl_kinds::Mark> &marks) {
    try {
        auto store = fb2k::configStore::get();
        fb2k::stringRef value = store->getConfigString(jl_kinds::kKindsKey, nullptr);
        const std::string current = value.is_valid() ? value->c_str() : "";
        const std::string next = jl_kinds::replaceFamily(current, jl_kinds::kLinkedFamily, marks);
        if (next != current) store->setConfigString(jl_kinds::kKindsKey, next.c_str());
    } catch (...) {
        FB2K_console_formatter() << "[Plorg] Can't write the linked playlist marks";
    }
}

StringList stringList(NSArray<NSString *> *list) {
    StringList out;
    for (NSString *s in list) out.push_back(utf8(s));
    return out;
}

int64_t secondsNow() {
    return (int64_t)[[NSDate date] timeIntervalSince1970];
}

std::set<std::string> keysOf(const std::map<std::string, std::string> &map) {
    std::set<std::string> out;
    for (const auto &item : map) out.insert(item.first);
    return out;
}

// --- foobar2000 ---------------------------------------------------------------------

t_size playlistOfGUID(const std::string &guidText) {
    const GUID guid = pfc::GUID_from_text(guidText.c_str());
    auto pm = playlist_manager_v5::tryGet();
    if (pm.is_empty() || guid == pfc::guid_null) return pfc::infinite_size;
    const t_size index = pm->find_playlist_by_guid(guid);
    return index < pm->get_playlist_count() ? index : pfc::infinite_size;
}

std::string playlistName(t_size index) {
    pfc::string8 name;
    playlist_manager::get()->playlist_get_name(index, name);
    return name.c_str();
}

std::string nativeOf(const metadb_handle_ptr &track) {
    return hubNative(track->get_path(), track->get_subsong_index());
}

StringList nativesOf(const metadb_handle_list &tracks) {
    StringList out;
    out.reserve(tracks.get_count());
    for (t_size i = 0; i < tracks.get_count(); i++) out.push_back(nativeOf(tracks[i]));
    return out;
}

metadb_handle_list tracksOf(t_size index) {
    metadb_handle_list out;
    playlist_manager::get()->playlist_get_all_items(index, out);
    return out;
}

bool isInTidalFolder(NSString *playlistName) {
    return [playlistName hasPrefix:[@"TIDAL" stringByAppendingString:PlorgPathSeparator]];
}

// Why plorg can't keep this playlist in step; nil = it can.
NSString *whyNotUsable(t_size index) {
    if (isInTidalFolder(nsString(playlistName(index)))) return @"Playlists in the TIDAL folder can't be linked yet.";
    auto pm = playlist_manager::get();
    const t_uint32 needed = playlist_lock::filter_add | playlist_lock::filter_remove | playlist_lock::filter_reorder;
    if (pm->playlist_lock_is_present(index) && (pm->playlist_lock_get_filter_mask(index) & needed) != 0) {
        return @"The playlist is locked.";
    }
    return nil;
}

bool libraryIsReady() {
    auto library = library_manager_v4::tryGet();
    return library.is_empty() || library->is_initialized();
}

// --- What the service knows about a link besides what it stores --------------------------

struct LinkStatus {
    PlorgLinkState state = PlorgLinkStateNotChecked;
    NSString *sentence = @"Not checked yet.";
    bool forRemote = false;  // Waiting: until the remote can be written
    bool retry = false;      // something may turn up that it waits for
    bool edited = false;     // since it was last compared
    NSArray<PlorgLinkRow *> *waitingRows = nil;
};

// A link whose remote is being written.
struct InFlight {
    LinkPlan plan;
    LinkItems hub;  // what the foobar2000 playlist held then
};

enum class Suggest { No, IfWanted, Yes };

typedef void (^Finish)(NSArray<PlorgLinkResult *> *results);

NSString *const kLibraryLoading = @"The Media Library is still loading.";
NSString *const kMovedSentence =
    @"A track seems to have moved to a place plorg doesn't know. Check the Traktor folders in the preferences.";

} // namespace

LinkReadJobPtr PlorgNewLinkReadJob() {
    return LinkReadJobPtr(new LinkReadJob, [](LinkReadJob *job) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!g_quitting) delete job;
        });
    });
}

#pragma mark - Objects for the UI

@interface PlorgLinkInfo ()
- (instancetype)initWithLink:(const LinkRecord &)link status:(const LinkStatus &)status sentence:(NSString *)sentence;
@end

@implementation PlorgLinkInfo
- (instancetype)initWithLink:(const LinkRecord &)link status:(const LinkStatus &)status sentence:(NSString *)sentence {
    if ((self = [super init])) {
        _linkId = nsString(link.linkId);
        _remoteName = @"Traktor";
        _playlistGUID = nsString(link.hubGuid);
        _playlistName = nsString(link.hubName);
        _remoteId = nsString(link.remoteId);
        _remotePath = nsString(link.remotePath);
        _state = status.state;
        _sentence = sentence;
    }
    return self;
}
@end

@implementation PlorgRemoteNode
+ (instancetype)folderNamed:(NSString *)name path:(NSArray<NSString *> *)path
                   children:(NSArray<PlorgRemoteNode *> *)children {
    PlorgRemoteNode *node = [[self alloc] init];
    node->_name = [name copy];
    node->_path = [path copy];
    node->_isFolder = YES;
    node->_children = [children copy];
    node->_remoteId = @"";
    return node;
}
+ (instancetype)playlistNamed:(NSString *)name path:(NSArray<NSString *> *)path remoteId:(NSString *)remoteId
                   trackCount:(NSUInteger)count problem:(NSString *)problem {
    PlorgRemoteNode *node = [[self alloc] init];
    node->_name = [name copy];
    node->_path = [path copy];
    node->_children = @[];
    node->_remoteId = [remoteId copy];
    node->_trackCount = count;
    node->_problem = [problem copy];
    return node;
}
@end

@implementation PlorgLinkRow
- (instancetype)initWithRow:(const LinkRow &)row text:(NSString *)text reason:(NSString *)reason {
    if ((self = [super init])) {
        _kind = row.kind;
        _inFoobar = row.onHub;
        _text = [text copy];
        _reason = [reason copy];
    }
    return self;
}
@end

@interface PlorgLinkPreview ()
- (instancetype)initWithPlan:(const LinkPlan &)plan rows:(NSArray<PlorgLinkRow *> *)rows
                  remoteName:(NSString *)remoteName hubCount:(size_t)hubCount remoteCount:(size_t)remoteCount;
@end

@implementation PlorgLinkPreview
- (instancetype)initWithPlan:(const LinkPlan &)plan rows:(NSArray<PlorgLinkRow *> *)rows
                  remoteName:(NSString *)remoteName hubCount:(size_t)hubCount remoteCount:(size_t)remoteCount {
    if ((self = [super init])) {
        _rows = rows;
        _orderConflict = plan.orderConflict;
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        auto side = [&](NSString *name, size_t added, size_t removed, bool reordered) {
            NSMutableString *text = [NSMutableString string];
            if (added > 0) [text appendFormat:@" +%zu", added];
            if (removed > 0) [text appendFormat:@" -%zu", removed];
            if (text.length == 0 && reordered) [text appendString:@": new order"];
            if (text.length > 0) [parts addObject:[name stringByAppendingString:text]];
        };
        side(remoteName, plan.addRemote.size(), plan.removeRemote.size(), plan.remoteReordered);
        side(@"foobar2000", plan.addHub.size(), plan.removeHub.size(), plan.hubReordered);
        _summary = parts.count > 0 ? [parts componentsJoinedByString:@", "] : @"No changes";

        NSMutableArray<NSString *> *warnings = [NSMutableArray array];
        if (plan.bigRemovalRemote) {
            [warnings addObject:[NSString stringWithFormat:@"This removes %zu of %zu tracks from the %@ playlist.",
                                 plan.removeRemote.size(), remoteCount, remoteName]];
        }
        if (plan.bigRemovalHub) {
            [warnings addObject:[NSString stringWithFormat:@"This removes %zu of %zu tracks from the foobar2000 playlist.",
                                 plan.removeHub.size(), hubCount]];
        }
        if (warnings.count > 0) _removalWarning = [warnings componentsJoinedByString:@" "];
    }
    return self;
}
@end

@interface PlorgLinkReview () {
@public
    LinkPlanInput _input;
    std::map<std::string, std::string> _labels, _notInRemote, _notInHub;
    std::string _fingerprint;
    bool _remoteIsNew;
}
- (instancetype)initWithLink:(const LinkRecord &)link remoteName:(NSString *)remoteName notes:(NSArray<NSString *> *)notes;
- (LinkPlan)planForMode:(LinkMode)mode order:(LinkOrder)order;
- (NSArray<PlorgLinkRow *> *)rowsForPlan:(const LinkPlan &)plan;
@end

@implementation PlorgLinkReview

- (instancetype)initWithLink:(const LinkRecord &)link remoteName:(NSString *)remoteName notes:(NSArray<NSString *> *)notes {
    if ((self = [super init])) {
        _linkId = nsString(link.linkId);
        _remoteName = [remoteName copy];
        _playlistName = nsString(link.hubName);
        _remotePath = nsString(link.remotePath);
        _notes = [notes copy];
        _suggestedMode = link.firstSync == "remote" ? LinkMode::TakeRemote
                         : link.firstSync == "hub"  ? LinkMode::TakeHub
                                                    : LinkMode::Merge;
    }
    return self;
}

- (LinkPlan)planForMode:(LinkMode)mode order:(LinkOrder)order {
    LinkPlanInput input = _input;
    // A playlist that does not exist yet has no version to take.
    input.mode = _remoteIsNew && mode == LinkMode::TakeRemote ? LinkMode::Merge : mode;
    input.order = order;
    return planLink(input);
}

- (NSArray<PlorgLinkRow *> *)rowsForPlan:(const LinkPlan &)plan {
    NSMutableArray<PlorgLinkRow *> *rows = [NSMutableArray array];
    for (const LinkRow &row : reviewRows(plan)) {
        NSString *text = @"The order of the tracks", *reason = @"";
        if (row.kind != LinkRow::Kind::Moved) {
            auto label = _labels.find(row.id);
            text = label != _labels.end() ? nsString(label->second) : nsString(row.id).lastPathComponent;
        }
        if (row.kind == LinkRow::Kind::Waiting) {
            const auto &reasons = row.onHub ? _notInHub : _notInRemote;
            auto found = reasons.find(row.id);
            if (found != reasons.end()) reason = nsString(found->second);
        }
        [rows addObject:[[PlorgLinkRow alloc] initWithRow:row text:text reason:reason]];
    }
    return rows;
}

- (PlorgLinkPreview *)previewForMode:(LinkMode)mode order:(LinkOrder)order {
    const LinkPlan plan = [self planForMode:mode order:order];
    return [[PlorgLinkPreview alloc] initWithPlan:plan rows:[self rowsForPlan:plan] remoteName:_remoteName
                                         hubCount:_input.hub.size() remoteCount:_input.remote.size()];
}

@end

@implementation PlorgLinkChoice
+ (instancetype)choiceWithReview:(PlorgLinkReview *)review mode:(LinkMode)mode order:(LinkOrder)order {
    PlorgLinkChoice *choice = [[self alloc] init];
    choice->_review = review;
    choice->_mode = mode;
    choice->_order = order;
    return choice;
}
@end

@implementation PlorgLinkResult
- (instancetype)initWithLink:(const std::string &)linkId outcome:(PlorgLinkOutcome)outcome message:(NSString *)message {
    if ((self = [super init])) {
        _linkId = nsString(linkId);
        _outcome = outcome;
        _message = [message copy];
    }
    return self;
}
@end

#pragma mark - The service

@interface PlorgLinkService () <PlorgLinkRemoteDelegate>
- (void)playlistEdited:(const GUID &)guid;
- (void)items:(const Replacements &)replaced replacedInPlaylist:(const GUID &)guid;
- (void)playlist:(const GUID &)guid renamed:(NSString *)name;
- (void)playlistsRemoved;
- (void)libraryChanged;
- (void)libraryReady;
@end

@implementation PlorgLinkService {
    BOOL _started, _stopped;
    NSUInteger _activation;  // counts up when links are switched on or off

    PlorgTraktorRemote *_traktor;
    LinkStoreData _store;
    std::string _storePath, _profile;
    dispatch_queue_t _storeQueue;
    std::shared_ptr<std::atomic<bool>> _stored;  // the last save worked

    std::map<std::string, LinkStatus> _status;  // by link ID
    std::set<std::string> _untrusted;           // link IDs: foobar2000 was not quit properly
    NSMutableDictionary<NSString *, PlorgLinkReview *> *_reviews;

    NSMutableArray<void (^)(void)> *_jobs;
    BOOL _busy;
    BOOL _runQueued, _runForced;
    Suggest _runSuggest;
    std::string _editing;                      // ID of the link whose playlist plorg is changing
    std::map<std::string, InFlight> _inFlight;  // by link ID

    NSTimeInterval _lastEdit;
    BOOL _editTimerRunning, _saveScheduled;
}

+ (instancetype)shared {
    static PlorgLinkService *service;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        service = [[PlorgLinkService alloc] init];
    });
    return service;
}

- (instancetype)init {
    if ((self = [super init])) {
        _storeQueue = dispatch_queue_create("com.foobar2000.plorg.links", DISPATCH_QUEUE_SERIAL);
        _stored = std::make_shared<std::atomic<bool>>(true);
        _reviews = [NSMutableDictionary dictionary];
        _jobs = [NSMutableArray array];
    }
    return self;
}

#pragma mark Start and stop

- (void)start {
    if (_started) return;
    _started = YES;
    pfc::string8 path = filesystem::g_get_native_path(core_api::pathInProfile(kStoreFile));
    _storePath = path.c_str();
    _profile = core_api::get_profile_path();
    [self settingsChanged];
}

- (void)stop {
    if (!_started || _stopped) return;
    _stopped = YES;
    g_quitting = true;
    [self switchOff];
    dispatch_sync(_storeQueue, ^{});
}

- (void)settingsChanged {
    if (!_started || _stopped) return;
    const BOOL on = plorg_config::getConfigBool(plorg_config::kTraktorEnabled, plorg_config::kDefaultTraktorEnabled);
    if (on && !_active) {
        [self switchOn];
    } else if (!on && _active) {
        [self switchOff];
    } else if (_active) {
        [_traktor settingsChanged];
        if (!_store.links.empty()) [self requestRun:YES suggest:Suggest::No];
    }
    if (!on) {
        _problem = nil;
        writeLinkedKinds({});
    }
    [self changed];
}

- (void)switchOn {
    _problem = nil;
    if (playlist_manager_v5::tryGet().is_empty()) {
        _problem = @"This version of foobar2000 is too old for linked playlists.";
        writeLinkedKinds({});
        return;
    }
    // What was saved when links were switched off must be there first.
    dispatch_sync(_storeQueue, ^{});
    std::string err;
    switch (loadLinks(macFiles(), _storePath, _profile, _store, err)) {
        case LinkLoad::Ok:
        case LinkLoad::Empty:
            break;
        case LinkLoad::OtherProfile:
            _problem = @"Links are off: plorg_links.json belongs to another foobar2000 profile.";
            writeLinkedKinds({});
            return;
        case LinkLoad::Damaged:
            _problem = [NSString stringWithFormat:@"Links are off: %@.", nsString(err)];
            FB2K_console_formatter() << "[Plorg] Playlist links are off: " << err.c_str();
            writeLinkedKinds({});
            return;
    }
    _active = YES;
    _activation++;

    const bool crashed = _store.sessionRunning;
    for (LinkRecord &link : _store.links) {
        const t_size index = playlistOfGUID(link.hubGuid);
        if (index == pfc::infinite_size) continue;
        link.hubName = playlistName(index);
        if (!crashed) continue;
        distrustHub(link, nativesOf(tracksOf(index)));
        _untrusted.insert(link.linkId);
    }
    _traktor = [[PlorgTraktorRemote alloc] init];
    _traktor.delegate = self;
    [_traktor start];
    [self linksChanged];
    if (_store.links.empty()) return;
    [self save];
    [self requestRun:NO suggest:Suggest::No];
}

- (void)switchOff {
    if (!_active) return;
    _active = NO;
    _activation++;
    [_traktor stop];
    _traktor = nil;
    if (_store.sessionRunning) {
        _store.sessionRunning = false;
        [self writeStore];
    }
    _store = LinkStoreData();
    _status.clear();
    _untrusted.clear();
    _inFlight.clear();
    [_reviews removeAllObjects];
    [_jobs removeAllObjects];
    _busy = NO;
    _runQueued = NO;
    _runForced = NO;
    _runSuggest = Suggest::No;
    g_linkedPlaylists.clear();
    // The linked marks stay: -stop comes here at quit, and the next launch
    // should show linked playlists from the first draw. -settingsChanged
    // clears them when the user turns links off.
}

#pragma mark Storing

- (void)save {
    _store.sessionRunning = !_store.links.empty();
    [self writeStore];
}

// Once for a series of small changes.
- (void)saveSoon {
    if (_saveScheduled) return;
    _saveScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        self->_saveScheduled = NO;
        if (self->_active) [self save];
    });
}

- (void)writeStore {
    auto copy = std::make_shared<LinkStoreData>(_store);
    const std::string path = _storePath, profile = _profile;
    std::shared_ptr<std::atomic<bool>> stored = _stored;
    dispatch_async(_storeQueue, ^{
        std::string err;
        const bool ok = saveLinks(macFiles(), macDisk(), path, profile, *copy, err);
        stored->store(ok);
        if (!ok) FB2K_console_formatter() << "[Plorg] Can't save the playlist links: " << err.c_str();
    });
}

- (void)changed {
    [[NSNotificationCenter defaultCenter] postNotificationName:PlorgLinksChangedNotification object:self];
}

// The set of links changed.
- (void)linksChanged {
    g_linkedPlaylists.clear();
    std::vector<jl_kinds::Mark> marks;
    for (const LinkRecord &link : _store.links) {
        const GUID guid = pfc::GUID_from_text(link.hubGuid.c_str());
        if (guid == pfc::guid_null) continue;
        g_linkedPlaylists.insert(guid);
        marks.push_back({pfc::print_guid(guid).c_str(), "linked:" + link.kind});
    }
    writeLinkedKinds(marks);
    [self changed];
}

- (LinkRecord *)link:(const std::string &)linkId {
    for (LinkRecord &link : _store.links) {
        if (link.linkId == linkId) return &link;
    }
    return nullptr;
}

#pragma mark Jobs

// One after the other. A job ends with jobDone.
- (void)enqueue:(void (^)(void))job {
    [_jobs addObject:[job copy]];
    [self nextJob];
}

- (void)nextJob {
    if (_busy || _jobs.count == 0) return;
    _busy = YES;
    void (^job)(void) = _jobs.firstObject;
    [_jobs removeObjectAtIndex:0];
    job();
}

- (void)jobDone {
    _busy = NO;
    const NSUInteger activation = _activation;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->_activation == activation) [self nextJob];
    });
}

// Soon; asking again before it starts makes no second one.
- (void)requestRun:(BOOL)force suggest:(Suggest)suggest {
    if (!_active || _store.links.empty()) return;
    _runForced = _runForced || force;
    if (suggest > _runSuggest) _runSuggest = suggest;
    // Not while the Media Library loads, its tracks would look missing: see
    // libraryReady.
    if (_runQueued || !libraryIsReady()) return;
    _runQueued = YES;
    [self enqueue:^{
        const BOOL forced = self->_runForced;
        const Suggest how = self->_runSuggest;
        self->_runQueued = NO;
        self->_runForced = NO;
        self->_runSuggest = Suggest::No;
        [self run:@[] force:forced suggest:how finish:^(NSArray<PlorgLinkResult *> *results) {
            (void)results;
        }];
    }];
}

// The library is needed for what it knows about tracks.
- (LinkReadJobPtr)newReadJob {
    LinkReadJobPtr job = PlorgNewLinkReadJob();
    library_manager::get()->get_all_items(job->library);
    job->libraryGeneration = g_libraryGeneration;
    return job;
}

#pragma mark Noticing changes

- (void)playlistEdited:(const GUID &)guid {
    bool any = false, news = false;
    for (const LinkRecord &link : _store.links) {
        if (link.linkId == _editing || pfc::GUID_from_text(link.hubGuid.c_str()) != guid) continue;
        any = true;
        LinkStatus &status = _status[link.linkId];
        status.edited = true;
        if (status.state != PlorgLinkStateInSync) continue;
        [self wait:status forRemote:YES sentence:nil];
        news = true;
    }
    if (any) [self runAfterEdits];
    if (news) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self changed];
        });
    }
}

// When no linked playlist was edited for a while.
- (void)runAfterEdits {
    _lastEdit = NSProcessInfo.processInfo.systemUptime;
    if (_editTimerRunning) return;
    _editTimerRunning = YES;
    [self waitForEdits:kEditDelay];
}

- (void)waitForEdits:(NSTimeInterval)delay {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (g_quitting) return;
        const NSTimeInterval left = self->_lastEdit + kEditDelay - NSProcessInfo.processInfo.systemUptime;
        if (left > 0.1) {
            [self waitForEdits:left];
            return;
        }
        self->_editTimerRunning = NO;
        // While the remote can't be written there is no hurry: it is compared
        // when that changes.
        if (self->_active && ![self->_traktor whyNotWritable]) [self requestRun:NO suggest:Suggest::No];
        [self changed];
    });
}

- (void)items:(const Replacements &)replaced replacedInPlaylist:(const GUID &)guid {
    for (LinkRecord &link : _store.links) {
        if (pfc::GUID_from_text(link.hubGuid.c_str()) != guid) continue;
        replaceHubItems(link, replaced);
        auto writing = _inFlight.find(link.linkId);
        if (writing != _inFlight.end()) replaceItems(writing->second.hub, replaced);
    }
    [self playlistEdited:guid];
    [self saveSoon];
}

- (void)playlist:(const GUID &)guid renamed:(NSString *)name {
    for (LinkRecord &link : _store.links) {
        if (pfc::GUID_from_text(link.hubGuid.c_str()) == guid) link.hubName = utf8(name);
    }
    [self saveSoon];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self changed];
    });
}

- (void)playlistsRemoved {
    if (!_active) return;
    for (const LinkRecord &link : _store.links) {
        if (playlistOfGUID(link.hubGuid) == pfc::infinite_size) [self markPlaylistGone:link];
    }
    [self changed];
}

- (void)libraryReady {
    g_libraryGeneration++;
    [self requestRun:NO suggest:Suggest::No];
}

- (void)libraryChanged {
    if ([self someLinkRetries]) [self runAfterEdits];
}

- (bool)someLinkRetries {
    for (const auto &status : _status) {
        if (status.second.retry) return true;
    }
    return false;
}

- (void)linkRemoteCanPlaceMore:(id<PlorgLinkRemote>)remote {
    (void)remote;
    if ([self someLinkRetries]) [self requestRun:NO suggest:Suggest::No];
}

- (void)linkRemoteChanged:(id<PlorgLinkRemote>)remote {
    (void)remote;
    [self changed];
}

- (void)linkRemote:(id<PlorgLinkRemote>)remote didCloseOpenedAt:(int64_t)openedAt {
    for (LinkRecord &link : _store.links) {
        if (link.kind != utf8(remote.kind)) continue;
        if (link.preWriteValid && link.preWriteTime >= openedAt) link.preWriteDoubtful = true;
    }
    [self requestRun:NO suggest:Suggest::IfWanted];
}

#pragma mark State of a link

- (void)wait:(LinkStatus &)status forRemote:(BOOL)forRemote sentence:(NSString *)sentence {
    status.state = PlorgLinkStateWaiting;
    status.forRemote = forRemote;
    status.sentence = sentence ?: @"";
}

- (void)setLink:(const LinkRecord &)link state:(PlorgLinkState)state sentence:(NSString *)sentence {
    LinkStatus &status = _status[link.linkId];
    status.state = state;
    status.sentence = sentence;
    status.forRemote = false;
    if (state != PlorgLinkStateSuggested) [_reviews removeObjectForKey:nsString(link.linkId)];
}

- (void)markPlaylistGone:(const LinkRecord &)link {
    [self setLink:link state:PlorgLinkStateBroken sentence:@"The foobar2000 playlist is gone."];
}

// Both sides are as they should be.
- (void)markInSync:(const LinkRecord &)link rows:(NSArray<PlorgLinkRow *> *)waitingRows {
    LinkStatus &status = _status[link.linkId];
    status.waitingRows = waitingRows;
    status.retry = waitingRows.count > 0;
    if (status.edited) {  // again already
        [_reviews removeObjectForKey:nsString(link.linkId)];
        [self wait:status forRemote:YES sentence:nil];
        return;
    }
    NSString *sentence = @"In sync.";
    if (waitingRows.count == 1) sentence = @"In sync, except for 1 track.";
    if (waitingRows.count > 1) sentence = [NSString stringWithFormat:@"In sync, except for %zu tracks.", (size_t)waitingRows.count];
    [self setLink:link state:PlorgLinkStateInSync sentence:sentence];
}

- (NSString *)sentenceFor:(const LinkStatus &)status {
    if (!status.forRemote) return status.sentence;
    NSString *why = [_traktor whyNotWritable];
    return why ?: @"Changes for Traktor are written in a moment.";
}

#pragma mark Run

// Compares all links and does what can be done. choices: what the user decided
// in the review; the results are only about those.
- (void)run:(NSArray<PlorgLinkChoice *> *)choices force:(BOOL)force suggest:(Suggest)suggest finish:(Finish)finish {
    NSMutableArray<PlorgLinkResult *> *results = [NSMutableArray array];
    if (!libraryIsReady()) {
        for (PlorgLinkChoice *choice in choices) {
            [self result:results link:utf8(choice.review.linkId) outcome:PlorgLinkOutcomeFailed
                 message:kLibraryLoading];
        }
        finish(results);
        [self jobDone];
        return;
    }

    std::set<std::string> chosen;
    for (PlorgLinkChoice *choice in choices) {
        const std::string linkId = utf8(choice.review.linkId);
        chosen.insert(linkId);
        if (![self link:linkId]) {
            [self result:results link:linkId outcome:PlorgLinkOutcomeFailed message:@"The link is gone."];
        }
    }

    LinkReadJobPtr job = [self newReadJob];
    job->force = force || choices.count > 0;
    for (const LinkRecord &link : _store.links) {
        if (link.kind != utf8(_traktor.kind)) continue;
        const t_size index = playlistOfGUID(link.hubGuid);
        NSString *why = index == pfc::infinite_size ? @"The foobar2000 playlist is gone." : whyNotUsable(index);
        if (why) {
            [self setLink:link state:index == pfc::infinite_size ? PlorgLinkStateBroken : PlorgLinkStateWaiting
                 sentence:why];
            if (chosen.count(link.linkId)) {
                [self result:results link:link.linkId outcome:PlorgLinkOutcomeFailed message:why];
            }
            continue;
        }
        LinkReadRequest request;
        request.link = link;
        request.tracks = tracksOf(index);
        request.hub = nativesOf(request.tracks);
        job->requests.push_back(std::move(request));
        _status[link.linkId].edited = false;
    }
    if (job->requests.empty()) {
        [self changed];
        finish(results);
        [self jobDone];
        return;
    }

    const NSUInteger activation = _activation;
    [_traktor readLinks:job completion:^(LinkReadResultPtr read) {
        if (self->_activation != activation) return;
        [self finishRun:job read:read choices:choices suggest:suggest results:results finish:finish];
    }];
}

- (void)result:(NSMutableArray<PlorgLinkResult *> *)results link:(const std::string &)linkId
       outcome:(PlorgLinkOutcome)outcome message:(NSString *)message {
    [results addObject:[[PlorgLinkResult alloc] initWithLink:linkId outcome:outcome message:message]];
}

- (void)finishRun:(LinkReadJobPtr)job read:(LinkReadResultPtr)read choices:(NSArray<PlorgLinkChoice *> *)choices
          suggest:(Suggest)suggest results:(NSMutableArray<PlorgLinkResult *> *)results finish:(Finish)finish {
    NSMutableDictionary<NSString *, PlorgLinkChoice *> *choiceOf = [NSMutableDictionary dictionary];
    for (PlorgLinkChoice *choice in choices) choiceOf[choice.review.linkId] = choice;
    NSSet<NSString *> *reviewedBefore = [NSSet setWithArray:_reviews.allKeys];

    std::vector<LinkWrite> writes;
    std::vector<std::string> chosenWrites;
    for (const LinkReadRequest &request : job->requests) {
        LinkRecord *link = [self link:request.link.linkId];
        NSString *linkId = nsString(request.link.linkId);
        PlorgLinkChoice *choice = choiceOf[linkId];
        if (!link) {
            if (choice) [self result:results link:request.link.linkId outcome:PlorgLinkOutcomeFailed message:@"The link is gone."];
            continue;
        }
        NSString *message = @"";
        const size_t before = writes.size();
        const PlorgLinkOutcome outcome = [self handle:*link request:request read:read->links[link->linkId] choice:choice
                                               writes:writes message:&message];
        if (!choice) continue;
        if (writes.size() > before) chosenWrites.push_back(link->linkId);
        else [self result:results link:link->linkId outcome:outcome message:message];
    }

    void (^end)(void) = ^{
        [self save];
        [self changed];
        bool news = false;
        for (NSString *linkId in self->_reviews) {
            if (![reviewedBefore containsObject:linkId]) news = true;
        }
        const bool wanted = suggest == Suggest::Yes ||
            (suggest == Suggest::IfWanted && plorg_config::getConfigBool(plorg_config::kTraktorSuggest,
                                                                         plorg_config::kDefaultTraktorSuggest));
        finish(results);
        [self jobDone];
        if (news && wanted) {
            [[NSNotificationCenter defaultCenter] postNotificationName:PlorgLinkReviewSuggestedNotification object:self];
        }
    };
    if (writes.empty()) {
        read->session = nil;
        end();
        return;
    }

    const int64_t now = secondsNow();
    for (const LinkWrite &write : writes) {
        rememberWrite(*[self link:write.linkId], read->links[write.linkId].remoteNatives, now);
    }
    [self save];
    [self changed];

    dispatch_queue_t storeQueue = _storeQueue;
    std::shared_ptr<std::atomic<bool>> stored = _stored;
    id session = read->session;
    read->session = nil;
    const NSUInteger activation = _activation;
    [_traktor writeLinks:writes session:session beforeWrite:^BOOL {
        // Should foobar2000 crash now, the links must know about this write.
        dispatch_sync(storeQueue, ^{});
        return stored->load();
    } completion:^(LinkWriteResultPtr written) {
        if (self->_activation != activation) return;
        [self finishWrite:*written read:*read];
        for (const std::string &linkId : chosenWrites) {
            const std::string &problem = written->links[linkId].problem;
            [self result:results link:linkId outcome:problem.empty() ? PlorgLinkOutcomeDone : PlorgLinkOutcomeLater
                 message:nsString(problem)];
        }
        end();
    }];
}

- (LinkPlanInput)inputFor:(const LinkRecord &)link read:(const LinkRead &)read {
    LinkPlanInput input;
    input.hub = read.hubIds;
    input.remote = read.remoteIds;
    input.baseHub = idsOf(link.baseHub);
    input.baseRemote = idsOf(link.baseRemote);
    input.firstSync = !link.firstSync.empty();
    input.notInRemote = keysOf(read.notInRemote);
    input.notInHub = keysOf(read.notInHub);
    input.remoteDuplicates = _traktor.allowsDuplicates;
    return input;
}

// Decides about one link, and changes its foobar2000 playlist if that was
// chosen. What its remote playlist shall hold goes into writes.
- (PlorgLinkOutcome)handle:(LinkRecord &)link request:(const LinkReadRequest &)request read:(const LinkRead &)read
                    choice:(PlorgLinkChoice *)choice writes:(std::vector<LinkWrite> &)writes message:(NSString **)message {
    LinkStatus &status = _status[link.linkId];
    switch (read.state) {
        case LinkRead::State::Unchanged:
            [self markInSync:link rows:@[]];
            return PlorgLinkOutcomeDone;
        case LinkRead::State::Failed:
            *message = nsString(read.problem);
            [self setLink:link state:PlorgLinkStateWaiting sentence:*message];
            status.retry = true;
            return PlorgLinkOutcomeFailed;
        case LinkRead::State::Gone:
            *message = [NSString stringWithFormat:@"The %@ playlist is gone.", _traktor.displayName];
            [self setLink:link state:PlorgLinkStateBroken sentence:*message];
            return PlorgLinkOutcomeFailed;
        case LinkRead::State::New:
        case LinkRead::State::Read:
            break;
    }

    // The playlist must still be what was compared.
    const t_size index = playlistOfGUID(link.hubGuid);
    if (index == pfc::infinite_size) {
        [self markPlaylistGone:link];
        *message = status.sentence;
        return PlorgLinkOutcomeFailed;
    }
    if (nativesOf(tracksOf(index)) != request.hub) {
        status.edited = true;
        [self runAfterEdits];
        *message = @"The playlist has changed meanwhile.";
        return PlorgLinkOutcomeChanged;
    }

    const bool isNew = read.state == LinkRead::State::New;
    if (isNew && link.state != kStateCreate) {
        revertWrite(link);
        link.state = kStateCreate;
    } else if (writeWasLost(link, read.remoteNatives)) {
        revertWrite(link);
    }
    if (!isNew) {
        link.state = kStateOK;
        [self setLink:link remoteName:read.name folder:read.folderPath];
    }
    const bool remoteChanged = read.remoteNatives != nativesOf(link.baseRemote);
    // It is history once the remote has changed, or has been opened and closed
    // again without undoing it.
    if (remoteChanged || link.preWriteDoubtful) forgetWrite(link);

    LinkItems hub = linkItems(read.hubIds, request.hub);
    const LinkItems remote = linkItems(read.remoteIds, read.remoteNatives);
    LinkPlanInput input = [self inputFor:link read:read];
    PlorgLinkReview *review = [[PlorgLinkReview alloc] initWithLink:link remoteName:_traktor.displayName
                                                              notes:[self notesFor:link read:read]];
    review->_input = input;
    review->_labels = read.labels;
    review->_notInRemote = read.notInRemote;
    review->_notInHub = read.notInHub;
    review->_fingerprint = listsFingerprint(request.hub, read.remoteNatives);
    review->_remoteIsNew = isNew;

    const bool firstSync = input.firstSync;
    LinkPlan plan = choice ? [review planForMode:choice.mode order:choice.order]
                           : [review planForMode:review.suggestedMode order:LinkOrder::Auto];
    if (plan.paused || looksMoved(hub, link.baseHub, read.remoteIds) || looksMoved(remote, link.baseRemote, read.hubIds)) {
        *message = kMovedSentence;
        [self setLink:link state:PlorgLinkStateWaiting sentence:*message];
        status.retry = true;
        return PlorgLinkOutcomeFailed;
    }

    LinkFacts facts;
    facts.firstSync = firstSync;
    facts.remoteIsNew = isNew;
    facts.remoteChanged = remoteChanged;
    facts.hubUntrusted = _untrusted.count(link.linkId) > 0;
    facts.lostWrite = link.lostWrite;
    facts.unconfirmed = read.unconfirmed;
    facts.approvedRemovals = link.approvedRemovals;
    const LinkAction action = decideLink(plan, facts);

    if (choice && !sameOutcome(plan, [choice.review planForMode:choice.mode order:choice.order])) {
        *message = @"The playlists have changed. Look at the changes again.";
        if (action == LinkAction::Review) [self suggest:review forLink:link];
        else [self requestRun:YES suggest:Suggest::No];
        return PlorgLinkOutcomeChanged;
    }
    if (!choice && action == LinkAction::Review) {
        if (link.skipped == review->_fingerprint) {
            [self setLink:link state:PlorgLinkStateWaiting sentence:@"Skipped until one of the playlists changes."];
            return PlorgLinkOutcomeDone;
        }
        link.skipped.clear();
        [self suggest:review forLink:link];
        return PlorgLinkOutcomeDone;
    }

    // From here on something is done. Settle, Write, or what the user chose.
    const bool writeRemote = plan.remoteChanged || isNew;
    NSString *whyNotWritable = writeRemote ? [_traktor whyNotWritable] : nil;
    if (!choice && whyNotWritable) {
        [self setLink:link state:PlorgLinkStateWaiting sentence:@""];
        status.forRemote = true;
        return PlorgLinkOutcomeLater;
    }
    if (plan.hubChanged) {
        NSString *problem = [self changePlaylist:index tracks:request.tracks items:hub plan:plan read:read link:link];
        if (problem) {
            *message = problem;
            [self setLink:link state:PlorgLinkStateWaiting sentence:problem];
            status.retry = true;
            return PlorgLinkOutcomeFailed;
        }
    }
    const LinkBases bases = basesAfter(plan, hub, remote, link.baseHub);
    link.baseHub = bases.hub;
    link.baseRemote = bases.remote;
    link.skipped.clear();
    if (choice || action == LinkAction::Settle) {
        // The user has seen what there was to see.
        link.firstSync.clear();
        link.lostWrite = false;
        _untrusted.erase(link.linkId);
    }
    if (choice) link.approvedRemovals = plan.removeRemote;
    status.waitingRows = [self waitingRows:review plan:plan];
    status.retry = status.waitingRows.count > 0;

    if (!writeRemote) {
        link.approvedRemovals.clear();
        link.remoteStamp = read.stamp;
        link.lastSync = secondsNow();
        [self markInSync:link rows:status.waitingRows];
        return PlorgLinkOutcomeDone;
    }
    [self setLink:link state:PlorgLinkStateWaiting sentence:@""];
    status.forRemote = true;
    if (whyNotWritable) {
        *message = whyNotWritable;
        return PlorgLinkOutcomeLater;
    }
    LinkWrite write;
    write.linkId = link.linkId;
    write.ids = plan.newRemote;
    write.folderPath = link.createFolderPath;
    write.name = link.remoteName;
    writes.push_back(std::move(write));
    _inFlight[link.linkId] = {std::move(plan), std::move(hub)};
    return PlorgLinkOutcomeLater;
}

- (NSArray<PlorgLinkRow *> *)waitingRows:(PlorgLinkReview *)review plan:(const LinkPlan &)plan {
    LinkPlan waiting;
    waiting.waitingHub = plan.waitingHub;
    waiting.waitingRemote = plan.waitingRemote;
    return [review rowsForPlan:waiting];
}

- (void)suggest:(PlorgLinkReview *)review forLink:(const LinkRecord &)link {
    _reviews[nsString(link.linkId)] = review;
    [self setLink:link state:PlorgLinkStateSuggested sentence:@"There are changes to look at."];
    LinkStatus &status = _status[link.linkId];
    status.waitingRows = [self waitingRows:review plan:[review planForMode:review.suggestedMode order:LinkOrder::Auto]];
    status.retry = status.waitingRows.count > 0;
}

- (NSArray<NSString *> *)notesFor:(const LinkRecord &)link read:(const LinkRead &)read {
    NSMutableArray<NSString *> *notes = [NSMutableArray array];
    if (!link.firstSync.empty()) [notes addObject:@"This is the first sync."];
    if (read.state == LinkRead::State::New) [notes addObject:@"The playlist will be made in Traktor."];
    if (link.lostWrite) [notes addObject:@"Traktor saved over plorg's last change."];
    if (_untrusted.count(link.linkId)) [notes addObject:@"foobar2000 didn't quit properly last time, so this playlist may be an older one."];
    if (!read.unconfirmed.empty()) [notes addObject:@"Some TIDAL tracks were matched by artist and title. Check that they are right."];
    return notes;
}

- (void)setLink:(LinkRecord &)link remoteName:(const std::string &)name folder:(const StringList &)folder {
    std::string path;
    for (const std::string &part : folder) path += part + " / ";
    link.remoteName = name;
    link.remotePath = path + name;
    link.createFolderPath = folder;
}

// The other half, after the remote was written.
- (void)finishWrite:(const LinkWriteResult &)result read:(const LinkReadResult &)read {
    const int64_t now = secondsNow();
    if (!result.stamp.empty()) {
        // The others' playlists are as they were in the file before.
        for (LinkRecord &link : _store.links) {
            auto before = read.links.find(link.linkId);
            if (before == read.links.end() || before->second.stamp.empty()) continue;
            if (link.remoteStamp == before->second.stamp) link.remoteStamp = result.stamp;
        }
    }
    for (const auto &item : result.links) {
        auto writing = _inFlight.find(item.first);
        LinkRecord *link = [self link:item.first];
        if (!link || writing == _inFlight.end()) continue;
        const LinkWritten &written = item.second;
        if (!written.problem.empty()) {
            [self setLink:*link state:PlorgLinkStateWaiting sentence:nsString(written.problem)];
            _status[link->linkId].retry = true;
            continue;
        }
        const LinkBases bases = basesAfter(writing->second.plan, writing->second.hub, written.remote, link->baseHub);
        link->baseHub = bases.hub;
        link->baseRemote = bases.remote;
        link->state = kStateOK;
        link->approvedRemovals.clear();
        link->remoteStamp = result.stamp;
        link->preWriteTime = now;
        link->lastSync = now;
        if (!written.name.empty()) [self setLink:*link remoteName:written.name folder:written.folderPath];
        [self markInSync:*link rows:_status[link->linkId].waitingRows ?: @[]];
    }
    _inFlight.clear();
}

#pragma mark Changing a foobar2000 playlist

// Makes the playlist hold plan.newHub. tracks, items: what it holds now, and
// after it worked what it holds then. Otherwise why it did not, as a sentence.
- (NSString *)changePlaylist:(t_size)index tracks:(const metadb_handle_list &)tracks items:(LinkItems &)items
                        plan:(const LinkPlan &)plan read:(const LinkRead &)read link:(const LinkRecord &)link {
    static NSString *const kFailed = @"The playlist in foobar2000 did not take all changes.";
    if (NSString *why = whyNotUsable(index)) return why;
    const ListEdit edit = editList(idsOf(items), plan.newHub);

    std::unordered_map<std::string, metadb_handle_ptr> known;  // for further copies
    for (size_t i = 0; i < items.size(); i++) known.emplace(items[i].id, tracks[i]);
    metadb_handle_list added, untagged;
    for (size_t at : edit.append) {
        const std::string &id = plan.newHub[at];
        metadb_handle_ptr track;
        auto here = known.find(id);
        auto location = read.hubLocations.find(id);
        if (here != known.end()) {
            track = here->second;
        } else if (location != read.hubLocations.end()) {
            metadb::get()->handle_create(track, make_playable_location(location->second.c_str(), 0));
            known[id] = track;
            if (track.is_valid() && !track->is_info_loaded_async()) untagged.add_item(track);
        }
        if (track.is_empty()) return @"One of the tracks can't be found here.";
        added.add_item(track);
    }

    StringList wanted;
    {
        StringList list;
        size_t removed = 0;
        for (size_t i = 0; i < items.size(); i++) {
            if (removed < edit.remove.size() && edit.remove[removed] == i) removed++;
            else list.push_back(items[i].native);
        }
        for (t_size i = 0; i < added.get_count(); i++) list.push_back(nativeOf(added[i]));
        if (edit.order.empty()) {
            wanted = std::move(list);
        } else {
            for (size_t from : edit.order) wanted.push_back(list[from]);
        }
    }

    auto pm = playlist_manager::get();
    _editing = link.linkId;
    bool ok = true;
    try {
        pm->playlist_undo_backup(index);
        if (!edit.remove.empty()) {
            pfc::bit_array_bittable mask(items.size());
            for (size_t i : edit.remove) mask.set(i, true);
            ok = pm->playlist_remove_items(index, mask);
        }
        if (ok && added.get_count() > 0) {
            ok = pm->playlist_insert_items(index, pm->playlist_get_item_count(index), added, pfc::bit_array_false()) !=
                 pfc::infinite_size;
        }
        if (ok && !edit.order.empty()) ok = pm->playlist_reorder_items(index, edit.order.data(), edit.order.size());
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[Plorg] Changing a linked playlist failed: " << e.what();
        ok = false;
    }
    _editing.clear();
    [self loadTags:untagged];

    if (!ok || nativesOf(tracksOf(index)) != wanted) {
        FB2K_console_formatter() << "[Plorg] A linked playlist did not take all changes: " << link.hubName.c_str();
        return kFailed;
    }
    items = linkItems(plan.newHub, wanted);
    return nil;
}

- (void)loadTags:(const metadb_handle_list &)tracks {
    if (tracks.get_count() == 0) return;
    metadb_io_v2::get()->load_info_async(tracks, metadb_io::load_info_default, core_api::get_main_window(),
                                         metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui |
                                             metadb_io_v2::op_flag_no_errors | metadb_io_v2::op_flag_silent,
                                         nullptr);
}

#pragma mark For the UI: links

- (NSArray<PlorgLinkInfo *> *)links {
    NSMutableArray<PlorgLinkInfo *> *out = [NSMutableArray array];
    for (const LinkRecord &link : _store.links) {
        const LinkStatus &status = _status[link.linkId];
        [out addObject:[[PlorgLinkInfo alloc] initWithLink:link status:status sentence:[self sentenceFor:status]]];
    }
    return out;
}

- (PlorgLinkInfo *)linkForPlaylist:(NSString *)playlistName {
    if (_store.links.empty()) return nil;
    const std::string name = utf8(playlistName);
    for (const LinkRecord &link : _store.links) {
        if (link.hubName != name) continue;
        const LinkStatus &status = _status[link.linkId];
        return [[PlorgLinkInfo alloc] initWithLink:link status:status sentence:[self sentenceFor:status]];
    }
    return nil;
}

- (NSArray<PlorgLinkRow *> *)waitingRowsForLink:(NSString *)linkId {
    auto status = _status.find(utf8(linkId));
    return status == _status.end() || !status->second.waitingRows ? @[] : status->second.waitingRows;
}

- (NSString *)whyOff {
    if (_active) return nil;
    return _problem ?: @"Linking with Traktor is off in the preferences.";
}

// Why tracks can't be matched now.
- (NSString *)whyNotReady {
    if (NSString *why = [self whyOff]) return why;
    return libraryIsReady() ? nil : kLibraryLoading;
}

- (NSString *)whyNotLinkable:(NSString *)playlistName {
    if (NSString *why = [self whyOff]) return why;
    const t_size index = playlist_manager::get()->find_playlist(playlistName.UTF8String, pfc_infinite);
    if (index == pfc_infinite) return @"The playlist is not in foobar2000.";
    if (NSString *why = whyNotUsable(index)) return why;
    const std::string guid = pfc::print_guid(playlist_manager_v5::get()->playlist_get_guid(index)).c_str();
    for (const LinkRecord &link : _store.links) {
        if (link.hubGuid == guid && link.kind == utf8(_traktor.kind)) return @"The playlist is linked already.";
    }
    return nil;
}

- (NSString *)whyNotLinkableRemote:(PlorgRemoteNode *)playlist {
    if (playlist.isFolder || playlist.remoteId.length == 0) return @"Pick a playlist.";
    if (playlist.problem) return [NSString stringWithFormat:@"This Traktor playlist can't be linked: %@.", playlist.problem];
    for (const LinkRecord &link : _store.links) {
        if (link.remoteId == utf8(playlist.remoteId) && link.kind == utf8(_traktor.kind)) {
            return @"This Traktor playlist is linked already.";
        }
    }
    return nil;
}

- (void)loadTraktorTree:(void (^)(PlorgRemoteNode *, NSString *))completion {
    if (NSString *why = [self whyOff]) {
        completion(nil, why);
        return;
    }
    [self enqueue:^{
        [self->_traktor loadTree:^(PlorgRemoteNode *root, NSString *error) {
            completion(root, error);
            [self jobDone];
        }];
    }];
}

- (NSString *)problemWithTraktorName:(NSString *)name {
    return [_traktor problemWithName:name];
}

static std::string firstSyncFor(PlorgLinkStart start) {
    switch (start) {
        case PlorgLinkStartRemote: return "remote";
        case PlorgLinkStartFoobar: return "hub";
        case PlorgLinkStartBoth: break;
    }
    return "merge";
}

- (void)setLink:(LinkRecord &)link playlist:(t_size)index {
    link.hubGuid = pfc::print_guid(playlist_manager_v5::get()->playlist_get_guid(index)).c_str();
    link.hubName = playlistName(index);
}

- (void)setLink:(LinkRecord &)link remote:(PlorgRemoteNode *)playlist {
    link.state = kStateOK;
    link.remoteId = utf8(playlist.remoteId);
    [self setLink:link remoteName:utf8(playlist.name) folder:stringList(playlist.path)];
}

- (LinkRecord)newLink {
    LinkRecord link;
    link.linkId = utf8([NSUUID UUID].UUIDString);
    link.kind = utf8(_traktor.kind);
    link.state = kStateOK;
    return link;
}

- (void)addLink:(LinkRecord)link {
    _store.links.push_back(std::move(link));
    [self save];
    [self linksChanged];
}

- (NSString *)linkPlaylist:(NSString *)playlistName toPlaylist:(PlorgRemoteNode *)playlist start:(PlorgLinkStart)start {
    if (NSString *why = [self whyNotLinkable:playlistName]) return why;
    if (NSString *why = [self whyNotLinkableRemote:playlist]) return why;
    LinkRecord link = [self newLink];
    [self setLink:link playlist:playlist_manager::get()->find_playlist(playlistName.UTF8String, pfc_infinite)];
    [self setLink:link remote:playlist];
    link.firstSync = firstSyncFor(start);
    [self addLink:std::move(link)];
    [self requestRun:NO suggest:Suggest::Yes];
    return nil;
}

- (NSString *)linkPlaylist:(NSString *)playlistName toNewPlaylist:(NSString *)name inFolder:(NSArray<NSString *> *)folder {
    if (NSString *why = [self whyNotLinkable:playlistName]) return why;
    for (NSString *part in [folder arrayByAddingObject:name]) {
        if (NSString *why = [_traktor problemWithName:part]) return why;
    }
    LinkRecord link = [self newLink];
    [self setLink:link playlist:playlist_manager::get()->find_playlist(playlistName.UTF8String, pfc_infinite)];
    link.state = kStateCreate;
    link.remoteId = [_traktor newRemoteId];
    [self setLink:link remoteName:utf8(name) folder:stringList(folder)];
    link.firstSync = firstSyncFor(PlorgLinkStartBoth);
    [self addLink:std::move(link)];
    [self requestRun:NO suggest:Suggest::Yes];
    return nil;
}

- (void)unlink:(NSString *)linkId {
    const std::string gone = utf8(linkId);
    auto &links = _store.links;
    links.erase(std::remove_if(links.begin(), links.end(), [&](const LinkRecord &link) { return link.linkId == gone; }),
                links.end());
    _status.erase(gone);
    _untrusted.erase(gone);
    _inFlight.erase(gone);
    [_reviews removeObjectForKey:linkId];
    if (!_active) return;
    [self save];
    [self linksChanged];
}

- (NSString *)relink:(NSString *)linkId foobarPlaylist:(NSString *)playlistName
     traktorPlaylist:(PlorgRemoteNode *)playlist start:(PlorgLinkStart)start {
    if (NSString *why = [self whyOff]) return why;
    LinkRecord *link = [self link:utf8(linkId)];
    if (!link) return @"The link is gone.";
    if (playlistName) {
        if (NSString *why = [self whyNotLinkable:playlistName]) return why;
    }
    if (playlist) {
        if (NSString *why = [self whyNotLinkableRemote:playlist]) return why;
    }
    // Nothing of the old playlists must be left in it. A run under way forgets
    // about it too, as its ID changes.
    LinkRecord fresh = [self newLink];
    fresh.hubGuid = link->hubGuid;
    fresh.hubName = link->hubName;
    fresh.remoteId = link->remoteId;
    fresh.remoteName = link->remoteName;
    fresh.remotePath = link->remotePath;
    fresh.state = link->state;
    fresh.createFolderPath = link->createFolderPath;
    if (playlistName) {
        [self setLink:fresh playlist:playlist_manager::get()->find_playlist(playlistName.UTF8String, pfc_infinite)];
    }
    if (playlist) [self setLink:fresh remote:playlist];
    fresh.firstSync = firstSyncFor(start);
    [self unlink:linkId];
    [self addLink:std::move(fresh)];
    [self requestRun:NO suggest:Suggest::Yes];
    return nil;
}

#pragma mark For the UI: import

- (void)importTraktorPlaylist:(PlorgRemoteNode *)playlist toFolder:(NSArray<NSString *> *)folder linked:(BOOL)linked
                   completion:(void (^)(NSString *, NSString *))completion {
    NSString *why = [self whyNotReady];
    if (!why && linked) why = [self whyNotLinkableRemote:playlist];
    if (why) {
        completion(nil, why);
        return;
    }
    [self enqueue:^{
        LinkRecord link = [self newLink];
        [self setLink:link remote:playlist];
        LinkReadRequest request;
        request.link = link;
        LinkReadJobPtr job = [self newReadJob];
        job->force = true;
        job->requests.push_back(std::move(request));
        const NSUInteger activation = self->_activation;
        [self->_traktor readLinks:job completion:^(LinkReadResultPtr read) {
            if (self->_activation != activation) return;
            read->session = nil;
            NSString *name = nil;
            NSString *message = [self import:link read:read->links[link.linkId] named:playlist.name toFolder:folder
                                      linked:linked newName:&name];
            completion(name, message);
            [self jobDone];
        }];
    }];
}

- (NSString *)import:(LinkRecord)link read:(const LinkRead &)read named:(NSString *)leafName
            toFolder:(NSArray<NSString *> *)folder linked:(BOOL)linked newName:(NSString **)newName {
    if (read.state == LinkRead::State::Failed) return nsString(read.problem);
    if (read.state != LinkRead::State::Read) return @"The Traktor playlist is gone.";
    LinkPlanInput input = [self inputFor:link read:read];
    input.firstSync = true;
    input.mode = LinkMode::TakeRemote;
    const LinkPlan plan = planLink(input);

    metadb_handle_list tracks, untagged;
    for (const std::string &id : plan.newHub) {
        auto location = read.hubLocations.find(id);
        metadb_handle_ptr track;
        if (location != read.hubLocations.end()) {
            metadb::get()->handle_create(track, make_playable_location(location->second.c_str(), 0));
        }
        if (track.is_empty()) return @"One of the tracks can't be found here.";
        if (!track->is_info_loaded_async()) untagged.add_item(track);
        tracks.add_item(track);
    }
    const size_t total = read.remoteIds.size(), missing = total - tracks.get_count();
    if (tracks.get_count() == 0 && total > 0) return @"None of its tracks can be found here.";

    NSString *name = [self newPlaylistNamed:leafName inFolder:folder];
    const t_size index = name ? playlist_manager::get()->find_playlist(name.UTF8String, pfc_infinite) : pfc_infinite;
    if (index == pfc_infinite) return @"The playlist can't be made in foobar2000.";
    *newName = name;
    playlist_manager::get()->playlist_insert_items(index, 0, tracks, pfc::bit_array_false());
    [self loadTags:untagged];
    const StringList natives = nativesOf(tracksOf(index));
    if (natives != nativesOf(tracks)) return @"The new playlist did not take all tracks.";

    NSString *message = @"";
    if (missing > 0) message = [NSString stringWithFormat:@"%zu of %zu tracks can't be found here.", missing, total];
    if (!linked) return message;
    if (NSString *why = [self whyNotLinkable:name]) return why;
    [self setLink:link playlist:index];
    [self setLink:link remoteName:read.name folder:read.folderPath];
    const LinkBases bases = basesAfter(plan, linkItems(plan.newHub, natives),
                                       linkItems(read.remoteIds, read.remoteNatives), {});
    link.baseHub = bases.hub;
    link.baseRemote = bases.remote;
    link.remoteStamp = read.stamp;
    link.lastSync = secondsNow();
    PlorgLinkReview *review = [[PlorgLinkReview alloc] initWithLink:link remoteName:_traktor.displayName notes:@[]];
    review->_labels = read.labels;
    review->_notInHub = read.notInHub;
    [self markInSync:link rows:[self waitingRows:review plan:plan]];
    [self addLink:std::move(link)];
    return message;
}

// A new, empty playlist in a folder of the tree; its foobar2000 name, or nil.
- (NSString *)newPlaylistNamed:(NSString *)leafName inFolder:(NSArray<NSString *> *)path {
    TreeModel *tree = [TreeModel shared];
    TreeNode *folder = nil;
    if (path.count > 0) {
        folder = [PlorgTreeOps findFolderForComponents:path inRoots:tree.rootNodes];
        if (!folder) return nil;
    }
    auto pm = playlist_manager::get();
    // First the node, so that it is found when foobar2000 reports the playlist.
    TreeNode *node = [TreeNode playlistWithName:leafName];
    if (folder) [folder addChild:node];
    else [tree addRootNode:node];
    NSString *name = [tree foobarNameForNode:node];
    for (int n = 2; pm->find_playlist(name.UTF8String, pfc_infinite) != pfc_infinite; n++) {
        node.name = [NSString stringWithFormat:@"%@ %d", leafName, n];
        name = [tree foobarNameForNode:node];
    }
    const std::string text = utf8(name);
    const bool made = pm->create_playlist(text.c_str(), text.size(), pfc_infinite) != pfc_infinite;
    if (!made) {
        if (folder) [folder removeChild:node];
        else [tree removeRootNode:node];
    }
    [tree saveToConfig];
    [[NSNotificationCenter defaultCenter] postNotificationName:TreeModelDidChangeNotification object:tree
                                                      userInfo:@{TreeModelChangeTypeKey: @(TreeModelChangeTypeReload)}];
    return made ? name : nil;
}

#pragma mark For the UI: review

- (NSArray<PlorgLinkReview *> *)reviews {
    NSMutableArray<PlorgLinkReview *> *out = [NSMutableArray array];
    for (const LinkRecord &link : _store.links) {
        PlorgLinkReview *review = _reviews[nsString(link.linkId)];
        if (review) [out addObject:review];
    }
    return out;
}

- (void)apply:(NSArray<PlorgLinkChoice *> *)choices completion:(void (^)(NSArray<PlorgLinkResult *> *))completion {
    if (NSString *why = [self whyOff]) {
        NSMutableArray<PlorgLinkResult *> *results = [NSMutableArray array];
        for (PlorgLinkChoice *choice in choices) {
            [self result:results link:utf8(choice.review.linkId) outcome:PlorgLinkOutcomeFailed message:why];
        }
        completion(results);
        return;
    }
    [self enqueue:^{
        [self run:choices force:YES suggest:Suggest::No finish:completion];
    }];
}

- (void)skip:(NSArray<NSString *> *)linkIds {
    for (NSString *linkId in linkIds) {
        PlorgLinkReview *review = _reviews[linkId];
        LinkRecord *link = [self link:utf8(linkId)];
        if (!review || !link) continue;
        link->skipped = review->_fingerprint;
        [self setLink:*link state:PlorgLinkStateWaiting sentence:@"Skipped until one of the playlists changes."];
    }
    if (!_active) return;
    [self save];
    [self changed];
}

- (void)checkNow {
    [self requestRun:YES suggest:Suggest::No];
}

#pragma mark For the UI: preferences

- (NSString *)statusText {
    if (_problem) return _problem;
    return _active ? _traktor.statusText : @"";
}

- (void)refreshStatus {
    if (!_active) return;
    [self enqueue:^{
        [self->_traktor refreshStatus:^{
            [self jobDone];
        }];
    }];
}

- (BOOL)getSavedFolderRules:(std::vector<FolderRule> &)rules {
    return rulesFromJSON(utf8(plorg_config::getConfigString(plorg_config::kTraktorRules, "")), rules);
}

- (void)saveFolderRules:(const std::vector<FolderRule> &)rules {
    plorg_config::setConfigString(plorg_config::kTraktorRules, nsString(rulesToJSON(rules)));
    [self settingsChanged];
}

- (void)suggestFolderRules:(void (^)(std::vector<FolderRule>, NSString *))completion {
    if (NSString *why = [self whyNotReady]) {
        completion({}, why);
        return;
    }
    [self enqueue:^{
        [self->_traktor suggestRules:[self newReadJob] completion:^(std::vector<FolderRule> rules, NSString *error) {
            completion(rules, error);
            [self jobDone];
        }];
    }];
}

@end

#pragma mark - foobar2000's callbacks

static bool isLinked(t_size playlist, GUID &guid) {
    if (g_linkedPlaylists.empty() || playlist == pfc_infinite) return false;
    auto pm = playlist_manager_v5::tryGet();
    if (pm.is_empty()) return false;
    guid = pm->playlist_get_guid(playlist);
    return g_linkedPlaylists.count(guid) > 0;
}

void PlorgLinksPlaylistEdited(t_size playlist) {
    GUID guid;
    if (isLinked(playlist, guid)) [[PlorgLinkService shared] playlistEdited:guid];
}

void PlorgLinksItemsReplaced(t_size playlist,
                             const pfc::list_base_const_t<playlist_callback::t_on_items_replaced_entry> &items) {
    GUID guid;
    if (!isLinked(playlist, guid)) return;
    Replacements replaced;
    for (t_size i = 0; i < items.get_count(); i++) {
        replaced.emplace_back(nativeOf(items[i].m_old), nativeOf(items[i].m_new));
    }
    [[PlorgLinkService shared] items:replaced replacedInPlaylist:guid];
}

void PlorgLinksPlaylistRenamed(t_size playlist, const char *name, t_size length) {
    GUID guid;
    if (!isLinked(playlist, guid)) return;
    NSString *text = [[NSString alloc] initWithBytes:name length:length encoding:NSUTF8StringEncoding];
    if (text) [[PlorgLinkService shared] playlist:guid renamed:text];
}

void PlorgLinksPlaylistsRemoved() {
    if (g_linkedPlaylists.empty()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[PlorgLinkService shared] playlistsRemoved];
    });
}

namespace {

class plorg_links_library_callback : public library_callback_v2 {
public:
    void on_items_added(metadb_handle_list_cref) override { changed(); }
    void on_items_removed(metadb_handle_list_cref) override { changed(); }
    // Tags only matter for finding TIDAL tracks' local files. They change all
    // the time, e.g. with play counts, so that alone starts nothing.
    void on_items_modified(metadb_handle_list_cref) override { g_libraryGeneration++; }
    void on_items_modified_v2(metadb_handle_list_cref, metadb_io_callback_v2_data &) override { g_libraryGeneration++; }
    void on_library_initialized() override {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[PlorgLinkService shared] libraryReady];
        });
    }

private:
    static void changed() {
        g_libraryGeneration++;
        if (!g_linkedPlaylists.empty()) [[PlorgLinkService shared] libraryChanged];
    }
};

FB2K_SERVICE_FACTORY(plorg_links_library_callback);

} // namespace
