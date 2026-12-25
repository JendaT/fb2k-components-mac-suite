//
//  TraktorRemote.mm
//  foo_plorg_mac
//
//  Traktor as the other side of playlist links. See TraktorRemote.h.
//

#import "TraktorRemote.h"

#import "TraktorWatcher.h"
#import "../Core/ConfigHelper.h"
#import "../Core/MirrorStatusService.h"
#include "../Core/MacDisk.h"
#include "../Core/MirrorWalk.h"
#include "../Core/XMLCheck.h"
#include "plorg/LocalTrackIndex.h"
#include "plorg/MirrorIndex.h"
#include "plorg/TraktorCollectionFile.h"
#include "plorg/TraktorSync.h"

#import <Cocoa/Cocoa.h>

#include <atomic>
#include <cerrno>
#include <dirent.h>
#include <pwd.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <unistd.h>
#include <unordered_map>
#include <unordered_set>

using namespace plorg_link;

namespace {

typedef std::vector<std::string> StringList;

NSString *nsString(const std::string &s) {
    NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding];
    return out ?: @"";
}

std::string utf8(NSString *s) {
    const char *c = s.UTF8String;
    return c ? c : "";
}

std::string setting(const char *key) {
    return utf8(plorg_config::getConfigString(key, ""));
}

std::string homeDirectory() {
    if (const struct passwd *pw = getpwuid(getuid())) {
        if (pw->pw_dir && pw->pw_dir[0] == '/') return pw->pw_dir;
    }
    return utf8(NSHomeDirectory());
}

// What the work on the background queue needs of the settings.
struct Settings {
    std::string collection, rules;
    std::string shareFolder, ssdUUID, ssdName, ssdSubfolder;
};

Settings currentSettings() {
    Settings s;
    s.collection = plorg_mirror::normalizeFolderSetting(setting(plorg_config::kTraktorCollection), homeDirectory());
    s.rules = setting(plorg_config::kTraktorRules);
    s.shareFolder = plorg_mirror::normalizeFolderSetting(setting(plorg_config::kMirrorShareFolder), homeDirectory());
    if (plorg_config::mirrorEnabled()) {
        s.ssdUUID = utf8([plorg_config::getConfigString(plorg_config::kMirrorVolumeUUID, "") uppercaseString]);
        s.ssdName = setting(plorg_config::kMirrorVolumeName);
        if (!plorg_mirror::normalizeSubfolder(setting(plorg_config::kMirrorSubfolder), s.ssdSubfolder)) {
            s.ssdUUID.clear();
        }
    }
    return s;
}

// --- Background: files ------------------------------------------------------------

FileState fileState(const std::string &path, uint64_t &sizeKB) {
    struct stat info;
    if (stat(path.c_str(), &info) == 0) {
        sizeKB = (uint64_t)info.st_size / 1024;
        return S_ISREG(info.st_mode) ? FileState::Exists : FileState::Missing;
    }
    return errno == ENOENT || errno == ENOTDIR ? FileState::Missing : FileState::Unknown;
}

// Some file systems tell the two Unicode spellings of a name apart.
FileState fileStateAnySpelling(const std::string &path, uint64_t &sizeKB) {
    FileState state = fileState(path, sizeKB);
    if (state != FileState::Missing) return state;
    NSString *text = nsString(path);
    for (NSString *spelling in @[text.precomposedStringWithCanonicalMapping, text.decomposedStringWithCanonicalMapping]) {
        std::string other = utf8(spelling);
        if (other.empty() || other == path) continue;
        FileState found = fileState(other, sizeKB);
        if (found != FileState::Missing) return found;
    }
    return FileState::Missing;
}

std::set<std::string> foldersIn(const std::string &folder) {
    std::set<std::string> out;
    DIR *dir = opendir(folder.c_str());
    if (!dir) return out;
    while (struct dirent *entry = readdir(dir)) {
        if (entry->d_type == DT_DIR && entry->d_name[0] != '.') out.insert(entry->d_name);
    }
    closedir(dir);
    return out;
}

// Where the share folder's link points; "" = it is no link. Looks only at the
// link itself, and not at all when that lies on the network.
std::string linkTarget(const std::string &folder) {
    if (folder.empty()) return "";
    struct statfs *mounts = nullptr;
    int count = getmntinfo_r_np(&mounts, MNT_NOWAIT);
    bool onNetwork = false;
    for (int i = 0; i < count && mounts; i++) {
        bool network = !(mounts[i].f_flags & MNT_LOCAL) || plorg_mirror::isNetworkFsType(mounts[i].f_fstypename);
        if (network && plorg_mirror::pathIsAtOrBelow(folder, mounts[i].f_mntonname)) onNetwork = true;
    }
    free(mounts);
    if (onNetwork) return "";
    char target[PATH_MAX];
    ssize_t length = readlink(folder.c_str(), target, sizeof(target) - 1);
    if (length <= 0) return "";
    return plorg_mirror::resolveLinkTarget(folder, std::string(target, (size_t)length));
}

std::string collectionPath(const Settings &settings) {
    if (!settings.collection.empty()) return settings.collection;
    NSString *documents = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    StringList found = findCollections(macFiles(), utf8(documents));
    return found.empty() ? std::string() : found.front();
}

// err: a sentence.
std::unique_ptr<NmlDocument> readCollection(const std::string &path, const std::atomic<bool> *cancel,
                                            std::string &stamp, std::string &err) {
    if (path.empty()) {
        err = "No Traktor collection was found.";
        return nullptr;
    }
    stamp = macDisk().stamp(path);
    if (stamp.empty()) {
        err = "Traktor's collection is not there.";
        return nullptr;
    }
    std::string why;
    std::shared_ptr<const NmlBytes> bytes = NmlBytes::read(macFiles(), path, why);
    std::unique_ptr<NmlDocument> doc = bytes ? NmlDocument::parse(bytes, why, cancel) : nullptr;
    if (!doc) {
        err = "Traktor's collection can't be read: " + why + ".";
        return nullptr;
    }
    if (macDisk().stamp(path) != stamp) {
        err = "Traktor's collection is just being saved.";
        return nullptr;
    }
    return doc;
}

struct Volumes {
    std::string boot;                                // name
    std::map<std::string, std::string> names, paths;  // by UUID

    Volumes() {
        NSString *name = nil;
        [[NSURL fileURLWithPath:@"/"] getResourceValue:&name forKey:NSURLVolumeNameKey error:nil];
        boot = utf8(name);
        for (NSDictionary<NSString *, NSString *> *volume in [PlorgMirrorStatusService connectedLocalVolumes]) {
            const std::string uuid = utf8(volume[PlorgMirrorVolumeUUIDKey]);
            const std::string path = utf8(volume[PlorgMirrorVolumeMountPathKey]);
            if (uuid.empty() || path.empty()) continue;
            names[uuid] = utf8(volume[PlorgMirrorVolumeNameKey]);
            paths[uuid] = path;
        }
    }
};

FileState traktorFile(const TraktorPathMap::Target &target, const Volumes &volumes, uint64_t &sizeKB) {
    std::string root;
    if (!target.volumeUUID.empty()) {
        auto found = volumes.paths.find(target.volumeUUID);
        if (found == volumes.paths.end()) return FileState::NotConnected;
        root = found->second;
    } else if (target.loc.volume != volumes.boot) {
        for (const auto &volume : volumes.names) {
            if (volume.second == target.loc.volume) root = volumes.paths.at(volume.first);
        }
        if (root.empty()) return FileState::NotConnected;
    }
    if (root == "/") root.clear();
    return fileStateAnySpelling(root + "/" + target.relPath, sizeKB);
}

// --- Background: tracks -------------------------------------------------------------

std::string metaText(const file_info &info, const char *field, const char *separator) {
    size_t index = info.meta_find(field);
    if (index == SIZE_MAX) return "";
    std::string out;
    for (size_t i = 0; i < info.meta_enum_value_count(index); i++) {
        if (i > 0) out += separator;
        out += info.meta_enum_value(index, i);
    }
    return out;
}

bool trackFacts(const metadb_handle_ptr &track, TrackFacts &facts) {
    metadb_info_container::ptr container;
    if (!track->get_info_ref(container) || container.is_empty()) return false;
    const file_info &info = container->info();
    facts.artist = metaText(info, "ARTIST", "; ");
    facts.title = metaText(info, "TITLE", " ");
    facts.isrc = metaText(info, "ISRC", "; ");
    facts.tidalId = metaText(info, "TIDAL_TRACK_ID", "; ");
    facts.seconds = info.get_length();
    return true;
}

// foobar2000's paths for mac-volume:// locations, one question per volume.
class VolumeRoots {
public:
    std::string path(const HubLocation &location, const std::string &native) {
        if (location.kind == HubLocation::Kind::File) return location.path;
        if (location.kind != HubLocation::Kind::Volume) return "";
        auto known = _roots.find(location.volumeUUID);
        if (known == _roots.end()) {
            std::string root;
            pfc::string8 resolved;
            try {
                if (filesystem::g_get_native_path(native.c_str(), resolved)) root = resolved.c_str();
            } catch (...) {
                root.clear();
            }
            const std::string end = "/" + location.path;
            if (root.size() >= end.size() && root[0] == '/' && root.compare(root.size() - end.size(), end.size(), end) == 0) {
                root.resize(root.size() - end.size());
            } else {
                root.clear();
            }
            known = _roots.emplace(location.volumeUUID, root).first;
        }
        return known->second.empty() ? std::string() : known->second + "/" + location.path;
    }

private:
    std::unordered_map<std::string, std::string> _roots;  // "" = foobar2000 can't tell
};

struct TidalMatch {
    std::string location;  // "" = no local file
    bool searched = false;
};

struct TidalMatches {
    uint64_t generation = 0;  // of the library
    std::unordered_map<std::string, TidalMatch> byId;
};

} // namespace

// What a write needs of the read before it.
struct TraktorSessionData {
    std::string path, stamp;
    std::unique_ptr<NmlDocument> doc;
    std::unique_ptr<TraktorPathMap> map;
    std::map<std::string, TraktorLink> links;  // by link ID
};

@interface PlorgTraktorSession : NSObject {
@public
    std::shared_ptr<TraktorSessionData> data;
}
@end

@implementation PlorgTraktorSession
- (void)dealloc {
    // 200 MB or more: not on the main thread.
    std::shared_ptr<TraktorSessionData> last = std::move(data);
    if (last) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            (void)last.get();
        });
    }
}
@end

@interface PlorgTraktorRemote ()
- (LinkReadResultPtr)readJob:(const LinkReadJobPtr &)job settings:(const Settings &)settings;
@end

@implementation PlorgTraktorRemote {
    PlorgTraktorWatcher *_watcher;
    dispatch_queue_t _queue;
    dispatch_group_t _swap;
    std::shared_ptr<std::atomic<bool>> _cancelled;
    BOOL _started, _stopped;
    BOOL _saving;  // Traktor quit and may still be writing its collection

    // Of the last look at the collection.
    BOOL _looked;
    NSString *_version;      // "Traktor 4.5.1"; nil = none found
    NSString *_readProblem;  // a sentence
    size_t _entryCount, _playlistCount;

    TidalMatches _tidal;  // background queue only
}

@synthesize delegate = _delegate;

- (instancetype)init {
    if ((self = [super init])) {
        _watcher = [[PlorgTraktorWatcher alloc] init];
        _queue = dispatch_queue_create("com.foobar2000.plorg.traktor",
                                       dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
        _swap = dispatch_group_create();
        _cancelled = std::make_shared<std::atomic<bool>>(false);
    }
    return self;
}

- (NSString *)kind { return @"traktor"; }
- (NSString *)displayName { return @"Traktor"; }
- (BOOL)allowsDuplicates { return YES; }

#pragma mark - Start and stop

- (void)start {
    if (_started || _stopped) return;
    _started = YES;
    __weak PlorgTraktorRemote *weakSelf = self;
    _watcher.changed = ^(BOOL running, int64_t openedAt) {
        [weakSelf traktorChanged:running openedAt:openedAt];
    };
    [_watcher start];
    [[NSWorkspace sharedWorkspace].notificationCenter addObserver:self selector:@selector(volumeMounted:)
                                                             name:NSWorkspaceDidMountNotification object:nil];
}

- (void)stop {
    if (_stopped) return;
    _stopped = YES;
    _cancelled->store(true);
    [_watcher stop];
    [[NSWorkspace sharedWorkspace].notificationCenter removeObserver:self];
    self.delegate = nil;
    // Once the new collection is being written (a second or two), let it come
    // to its end, so that its temporary file does not stay behind.
    dispatch_group_wait(_swap, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
}

- (void)volumeMounted:(NSNotification *)notification {
    (void)notification;
    [self.delegate linkRemoteCanPlaceMore:self];
}

- (void)traktorChanged:(BOOL)running openedAt:(int64_t)openedAt {
    if (_stopped) return;
    if (running) {
        [self.delegate linkRemoteChanged:self];
        return;
    }
    _saving = YES;
    [self.delegate linkRemoteChanged:self];
    const Settings settings = currentSettings();
    std::shared_ptr<std::atomic<bool>> cancelled = _cancelled;
    dispatch_async(_queue, ^{
        const std::string path = collectionPath(settings);
        std::string last;
        int same = 0;
        for (int i = 0; i < 120 && !path.empty() && !cancelled->load(); i++) {
            const std::string stamp = macDisk().stamp(path);
            same = stamp == last ? same + 1 : 0;
            last = stamp;
            if (same >= 4 && fileLooksComplete(macFiles(), path)) break;
            usleep(500 * 1000);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->_stopped) return;
            self->_saving = NO;
            [self.delegate linkRemoteChanged:self];
            [self.delegate linkRemote:self didCloseOpenedAt:openedAt];
        });
    });
}

#pragma mark - State

- (void)settingsChanged {
    _looked = NO;
}

- (NSString *)whyNotWritable {
    if (!plorg_config::getConfigBool(plorg_config::kTraktorWrite, plorg_config::kDefaultTraktorWrite)) {
        return @"Changes for Traktor wait: changing its collection is off in the preferences.";
    }
    if (_watcher.running) return @"Changes for Traktor wait until it is closed.";
    if (_saving) return @"Changes for Traktor wait until it is done saving.";
    return nil;
}

- (NSString *)statusText {
    NSString *collection = @"";
    if (_readProblem) {
        collection = _readProblem;
    } else if (_looked && _version) {
        collection = [NSString stringWithFormat:@"%@: %@ tracks, %@ playlists.", _version,
                      [NSNumberFormatter localizedStringFromNumber:@(_entryCount) numberStyle:NSNumberFormatterDecimalStyle],
                      [NSNumberFormatter localizedStringFromNumber:@(_playlistCount) numberStyle:NSNumberFormatterDecimalStyle]];
    }
    NSString *state = _watcher.running ? @"Traktor is running." : @"Traktor is closed.";
    if (!plorg_config::getConfigBool(plorg_config::kTraktorWrite, plorg_config::kDefaultTraktorWrite)) {
        state = [state stringByAppendingString:@" plorg doesn't change the collection."];
    }
    return collection.length > 0 ? [NSString stringWithFormat:@"%@ %@", collection, state] : state;
}

// For statusText. Main thread.
- (void)lookedAt:(const std::string &)path document:(size_t)entries playlists:(size_t)playlists
         problem:(const std::string &)problem {
    _looked = YES;
    _readProblem = problem.empty() ? nil : nsString(problem);
    _version = problem.empty() ? nsString(path).stringByDeletingLastPathComponent.lastPathComponent : nil;
    _entryCount = entries;
    _playlistCount = playlists;
    [self.delegate linkRemoteChanged:self];
}

// Background. Remembers for statusText what was found.
- (std::unique_ptr<NmlDocument>)readCollection:(const std::string &)path stamp:(std::string &)stamp
                                         error:(std::string &)err {
    std::unique_ptr<NmlDocument> doc;
    try {
        doc = readCollection(path, _cancelled.get(), stamp, err);
    } catch (const std::exception &e) {
        err = std::string("Traktor's collection can't be read: ") + e.what() + ".";
    }
    size_t entries = 0, playlists = 0;
    if (doc) {
        entries = doc->entryCount();
        for (const NmlNode &node : doc->nodes()) playlists += !node.folder;
    }
    const std::string where = path, problem = doc ? std::string() : err;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!self->_stopped) [self lookedAt:where document:entries playlists:playlists problem:problem];
    });
    return doc;
}

- (void)refreshStatus:(void (^)(void))completion {
    [_watcher check];
    if (_looked) {
        completion();
        return;
    }
    const Settings settings = currentSettings();
    dispatch_async(_queue, ^{
        @autoreleasepool {
            std::string stamp, err;
            [self readCollection:collectionPath(settings) stamp:stamp error:err];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_stopped) completion();
        });
    });
}

#pragma mark - The tree

static PlorgRemoteNode *treeNode(const NmlDocument &doc, int index, NSArray<NSString *> *path) {
    const NmlNode &node = doc.nodes()[(size_t)index];
    NSString *name = nsString(node.name);
    if (!node.folder) {
        std::string why;
        NSString *problem = doc.playlistEditable(index, why) ? nil : nsString(why);
        return [PlorgRemoteNode playlistNamed:name path:path remoteId:nsString(node.uuid) trackCount:node.entryCount
                                      problem:problem];
    }
    const BOOL root = index == 0;
    NSArray<NSString *> *inside = root ? @[] : [path arrayByAddingObject:name];
    NSMutableArray<PlorgRemoteNode *> *children = [NSMutableArray array];
    for (int child : node.children) {
        // Traktor's own lists, which it does not show among the playlists.
        const std::string &childName = doc.nodes()[(size_t)child].name;
        if (root && (childName == "_LOOPS" || childName == "_RECORDINGS")) continue;
        [children addObject:treeNode(doc, child, inside)];
    }
    return [PlorgRemoteNode folderNamed:root ? @"Traktor" : name path:path children:children];
}

- (void)loadTree:(void (^)(PlorgRemoteNode *, NSString *))completion {
    const Settings settings = currentSettings();
    dispatch_async(_queue, ^{
        PlorgRemoteNode *root = nil;
        NSString *problem = nil;
        @autoreleasepool {
            std::string stamp, err;
            std::unique_ptr<NmlDocument> doc = [self readCollection:collectionPath(settings) stamp:stamp error:err];
            if (doc) root = treeNode(*doc, 0, @[]);
            else problem = nsString(err);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_stopped) completion(root, problem);
        });
    });
}

- (std::string)newRemoteId {
    return newPlaylistUUID();
}

- (NSString *)problemWithName:(NSString *)name {
    std::string problem = traktorNameProblem(utf8(name));
    return problem.empty() ? nil : nsString(problem);
}

#pragma mark - Folder rules

// Background.
static std::vector<FolderAlias> folderAliases(const Settings &settings) {
    std::vector<FolderAlias> aliases;
    std::string target = linkTarget(settings.shareFolder);
    if (!target.empty() && target != settings.shareFolder) aliases.push_back({target, settings.shareFolder});
    return aliases;
}

// Background.
static std::vector<FolderRule> suggestedRules(const NmlDocument &doc, const Settings &settings, const Volumes &volumes,
                                              const std::vector<FolderAlias> &aliases, const LinkReadJob &job,
                                              const std::atomic<bool> &cancel) {
    RuleHints hints;
    hints.bootVolume = volumes.boot;
    hints.shareFolder = settings.shareFolder;
    hints.ssdUUID = settings.ssdUUID;
    hints.ssdName = settings.ssdName;
    hints.ssdSubfolder = settings.ssdSubfolder;
    if (!settings.shareFolder.empty()) {
        const TraktorPathMap map({}, aliases);
        VolumeRoots roots;
        auto addFolders = [&](const metadb_handle_list &tracks) {
            for (size_t i = 0; i < tracks.get_count(); i++) {
                if ((i & 4095) == 0 && cancel.load()) return;
                const std::string native = tracks[i]->get_path();
                std::string path = roots.path(parseHubNative(native), native);
                if (path.empty()) continue;
                std::set<std::string> found = topFoldersBelow(settings.shareFolder, {map.hubPath(path)});
                hints.shareTopFolders.insert(found.begin(), found.end());
            }
        };
        addFolders(job.library);
        for (const LinkReadRequest &request : job.requests) addFolders(request.tracks);
    }
    auto ssd = volumes.paths.find(settings.ssdUUID);
    if (!settings.ssdUUID.empty() && ssd != volumes.paths.end()) {
        hints.ssdConnected = true;
        hints.ssdName = volumes.names.at(settings.ssdUUID);
        hints.ssdTopFolders = foldersIn(ssd->second);
        hints.ssdSubfolderFolders = foldersIn(ssd->second + "/" + settings.ssdSubfolder);
    }
    return defaultRules(doc, hints);
}

- (void)suggestRules:(LinkReadJobPtr)job
          completion:(void (^)(std::vector<FolderRule>, NSString *))completion {
    const Settings settings = currentSettings();
    std::shared_ptr<std::atomic<bool>> cancelled = _cancelled;
    dispatch_async(_queue, ^{
        auto rules = std::make_shared<std::vector<FolderRule>>();
        NSString *problem = nil;
        @autoreleasepool {
            std::string stamp, err;
            std::unique_ptr<NmlDocument> doc = [self readCollection:collectionPath(settings) stamp:stamp error:err];
            if (doc) *rules = suggestedRules(*doc, settings, Volumes(), folderAliases(settings), *job, *cancelled);
            else problem = nsString(err);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_stopped) completion(*rules, problem);
        });
    });
}

#pragma mark - Reading

- (void)readLinks:(LinkReadJobPtr)job completion:(void (^)(LinkReadResultPtr))completion {
    [_watcher check];
    const Settings settings = currentSettings();
    dispatch_async(_queue, ^{
        LinkReadResultPtr result;
        @autoreleasepool {
            try {
                result = [self readJob:job settings:settings];
            } catch (const std::exception &e) {
                result = std::make_shared<LinkReadResult>();
                for (const LinkReadRequest &request : job->requests) {
                    result->links[request.link.linkId].problem =
                        std::string("Traktor's playlists can't be read: ") + e.what() + ".";
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_stopped) completion(result);
        });
    });
}

// The rest is for the background queue.

- (LinkReadResultPtr)readJob:(const LinkReadJobPtr &)job settings:(const Settings &)settings {
    auto result = std::make_shared<LinkReadResult>();
    auto failAll = [&](const std::string &problem) {
        for (const LinkReadRequest &request : job->requests) {
            LinkRead &read = result->links[request.link.linkId];
            if (read.state == LinkRead::State::Unchanged) continue;
            read.state = LinkRead::State::Failed;
            read.problem = problem;
        }
        return result;
    };

    const std::string path = collectionPath(settings);
    bool toRead = job->force;
    if (!job->force && !path.empty()) {
        const std::string stamp = macDisk().stamp(path);
        for (const LinkReadRequest &request : job->requests) {
            const bool same = !stamp.empty() && request.link.remoteStamp == stamp && nothingPending(request.link, request.hub);
            if (same) result->links[request.link.linkId].state = LinkRead::State::Unchanged;
            else toRead = true;
        }
        if (!toRead) return result;
    }

    auto session = std::make_shared<TraktorSessionData>();
    std::string err;
    session->path = path;
    session->doc = [self readCollection:path stamp:session->stamp error:err];
    if (!session->doc) return failAll(err);
    const NmlDocument &doc = *session->doc;

    const Volumes volumes;
    const std::vector<FolderAlias> aliases = folderAliases(settings);
    std::vector<FolderRule> rules;
    if (settings.rules.empty()) {
        rules = suggestedRules(doc, settings, volumes, aliases, *job, *_cancelled);
    } else if (!rulesFromJSON(settings.rules, rules)) {
        return failAll("The saved Traktor folders can't be read.");
    }
    session->map = std::make_unique<TraktorPathMap>(withPresentNames(rules, volumes.names), aliases);
    const TraktorPathMap &map = *session->map;
    const TraktorSync sync(doc, map);

    VolumeRoots roots;
    std::unordered_map<std::string, metadb_handle_ptr> tracks;  // by native
    std::unordered_map<std::string, std::vector<HubTrack *>> tidalRows;  // by TIDAL id
    std::vector<TraktorLink *> links;
    for (LinkReadRequest &request : job->requests) {
        LinkRecord &record = request.link;
        if (result->links[record.linkId].state == LinkRead::State::Unchanged) continue;
        TraktorLink &link = session->links[record.linkId];
        link.uuid = record.remoteId;
        link.create = record.state == "createPending" || creationWasLost(record);
        sync.readPlaylist(link);
        if (writeWasLost(record, link.keys)) revertWrite(record);
        link.baseHub = record.baseHub;
        link.baseRemote = record.baseRemote;
        for (size_t i = 0; i < request.hub.size(); i++) {
            const std::string &native = request.hub[i];
            const HubLocation location = parseHubNative(native);
            HubTrack track;
            track.native = native;
            track.path = roots.path(location, native);
            switch (location.kind) {
                case HubLocation::Kind::File: break;
                case HubLocation::Kind::Volume: track.problem = "Its disk is not connected"; break;
                case HubLocation::Kind::Tidal: track.problem = "No local file for this TIDAL track"; break;
                case HubLocation::Kind::Other: track.problem = "Not a file"; break;
            }
            link.hub.push_back(std::move(track));
            tracks.emplace(native, request.tracks[i]);
        }
        sync.assignLinkIds(link);
        links.push_back(&link);
    }

    // A TIDAL track stands for the local file. Looked up only for those that
    // have none yet or that Traktor does not have yet.
    std::unordered_set<std::string> searched;  // natives
    bool matched = false;
    for (TraktorLink *link : links) {
        std::set<std::string> there(link->remoteIds.begin(), link->remoteIds.end());
        for (size_t i = 0; i < link->hub.size(); i++) {
            if (there.count(link->hubIds[i])) continue;
            const HubLocation location = parseHubNative(link->hub[i].native);
            if (location.kind != HubLocation::Kind::Tidal) continue;
            tidalRows[location.tidalId].push_back(&link->hub[i]);
        }
    }
    if (!tidalRows.empty()) {
        [self matchTidal:tidalRows tracks:tracks job:*job];
        for (const auto &rows : tidalRows) {
            const TidalMatch &match = _tidal.byId[rows.first];
            if (match.location.empty()) continue;
            const std::string local = roots.path(parseHubNative(match.location), match.location);
            if (local.empty()) continue;
            matched = true;
            for (HubTrack *track : rows.second) {
                track->path = local;
                if (match.searched) searched.insert(track->native);
            }
        }
    }
    if (matched) {
        for (TraktorLink *link : links) sync.assignLinkIds(*link);
    }

    TraktorPlaces places;
    places.volumeNameByUUID = volumes.names;
    places.importDate = [] {
        NSDateComponents *today = [[NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian]
            components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:[NSDate date]];
        return utf8([NSString stringWithFormat:@"%ld/%ld/%ld", (long)today.year, (long)today.month, (long)today.day]);
    }();
    places.traktorFile = [&](const TraktorPathMap::Target &target, uint64_t &sizeKB) {
        if (_cancelled->load()) return FileState::Unknown;
        return traktorFile(target, volumes, sizeKB);
    };
    places.hubFile = [&](const std::string &posix) {
        uint64_t sizeKB = 0;
        if (_cancelled->load()) return FileState::Unknown;
        return fileStateAnySpelling(posix, sizeKB);
    };
    places.hubTags = [&](const std::string &native) {
        TrackTags tags;
        auto track = tracks.find(native);
        metadb_info_container::ptr info;
        if (track == tracks.end() || !track->second->get_info_ref(info) || info.is_empty()) return tags;
        tags.artist = metaText(info->info(), "ARTIST", ", ");
        tags.title = metaText(info->info(), "TITLE", " ");
        tags.album = metaText(info->info(), "ALBUM", " ");
        return tags;
    };
    places.libraryLocations = [&](const std::set<std::string> &ids) {
        std::map<std::string, std::string> found;
        for (size_t i = 0; i < job->library.get_count() && found.size() < ids.size(); i++) {
            if ((i & 4095) == 0 && _cancelled->load()) break;
            const metadb_handle_ptr &track = job->library[i];
            if (track->get_subsong_index() != 0) continue;
            const std::string location = track->get_path();
            const std::string local = roots.path(parseHubNative(location), location);
            if (local.empty()) continue;
            const std::string id = sync.idOfPath(local);
            if (ids.count(id)) found.emplace(id, location);
        }
        return found;
    };
    sync.placeTracks(links, places);

    for (const LinkReadRequest &request : job->requests) {
        auto found = session->links.find(request.link.linkId);
        if (found == session->links.end()) continue;
        const TraktorLink &link = found->second;
        LinkRead &read = result->links[request.link.linkId];
        read.stamp = session->stamp;
        read.name = link.name;
        read.folderPath = link.folderPath;
        switch (link.state) {
            case TraktorLink::State::Ok: read.state = LinkRead::State::Read; break;
            case TraktorLink::State::New: read.state = LinkRead::State::New; break;
            case TraktorLink::State::Gone: read.state = LinkRead::State::Gone; continue;
            case TraktorLink::State::NotUsable:
                read.state = LinkRead::State::Failed;
                read.problem = "Traktor's playlist can't be used: " + link.problem + ".";
                continue;
        }
        read.remoteNatives = link.keys;
        read.hubIds = link.hubIds;
        read.remoteIds = link.remoteIds;
        read.notInRemote = link.notInRemote;
        read.notInHub = link.notInHub;
        read.hubLocations = link.hubLocations;
        read.labels = link.labels;
        // A match the user agreed to is in the base.
        std::map<std::string, std::string> agreed;
        for (const LinkBaseItem &item : link.baseHub) agreed[item.native] = item.id;
        for (size_t i = 0; i < link.hub.size(); i++) {
            if (!searched.count(link.hub[i].native)) continue;
            auto known = agreed.find(link.hub[i].native);
            if (known == agreed.end() || known->second != link.hubIds[i]) read.unconfirmed.insert(link.hubIds[i]);
        }
    }
    if (_cancelled->load()) return failAll("foobar2000 is quitting.");

    PlorgTraktorSession *kept = [[PlorgTraktorSession alloc] init];
    kept->data = std::move(session);
    result->session = kept;
    return result;
}

// Fills _tidal with the local files of these TIDAL tracks.
- (void)matchTidal:(const std::unordered_map<std::string, std::vector<HubTrack *>> &)rows
            tracks:(const std::unordered_map<std::string, metadb_handle_ptr> &)tracks
               job:(const LinkReadJob &)job {
    if (_tidal.generation != job.libraryGeneration) {
        _tidal.byId.clear();
        _tidal.generation = job.libraryGeneration;
    }
    StringList toFind;
    for (const auto &row : rows) {
        if (!_tidal.byId.count(row.first)) toFind.push_back(row.first);
    }
    if (toFind.empty()) return;

    LocalTrackIndex index;
    for (size_t i = 0; i < job.library.get_count(); i++) {
        if ((i & 1023) == 0 && _cancelled->load()) return;
        const metadb_handle_ptr &track = job.library[i];
        if (track->get_subsong_index() != 0) continue;
        TrackFacts facts;
        facts.location = track->get_path();
        const HubLocation::Kind kind = parseHubNative(facts.location).kind;
        if (kind != HubLocation::Kind::File && kind != HubLocation::Kind::Volume) continue;
        if (trackFacts(track, facts)) index.add(facts);
    }
    for (const std::string &tidalId : toFind) {
        TrackFacts facts;
        auto track = tracks.find(rows.at(tidalId).front()->native);
        if (track == tracks.end() || !trackFacts(track->second, facts)) facts = TrackFacts();
        facts.tidalId = tidalId;
        TidalMatch match;
        TrackMatchKind kind = index.find(facts, match.location);
        if (kind == TrackMatchKind::None) match.location.clear();
        match.searched = kind == TrackMatchKind::Search;
        _tidal.byId[tidalId] = match;
    }
}

#pragma mark - Writing

- (void)writeLinks:(std::vector<LinkWrite>)writes session:(id)session
       beforeWrite:(BOOL (^)(void))beforeWrite completion:(void (^)(LinkWriteResultPtr))completion {
    std::shared_ptr<TraktorSessionData> data;
    if ([session isKindOfClass:[PlorgTraktorSession class]]) data = std::move(((PlorgTraktorSession *)session)->data);
    NSString *why = [self whyNotWritable];
    dispatch_async(_queue, ^{
        auto result = std::make_shared<LinkWriteResult>();
        @autoreleasepool {
            if (!data || why) {
                for (const LinkWrite &write : writes) {
                    result->links[write.linkId].problem = why ? utf8(why) : "The collection was not read.";
                }
            } else {
                try {
                    [self write:writes data:*data beforeWrite:beforeWrite result:*result];
                } catch (const std::exception &e) {
                    for (const LinkWrite &write : writes) {
                        result->links[write.linkId].problem = std::string("Writing failed: ") + e.what() + ".";
                    }
                }
                data->doc.reset();
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_stopped) completion(result);
        });
    });
}

- (void)write:(const std::vector<LinkWrite> &)writes data:(TraktorSessionData &)data
  beforeWrite:(BOOL (^)(void))beforeWrite result:(LinkWriteResult &)result {
    struct Planned {
        const LinkWrite *write;
        std::string uuid;
        StringList keys;
    };
    std::vector<Planned> planned;
    NmlEdit edit;
    std::shared_ptr<const NmlBytes> after;
    auto failAll = [&](const std::string &problem) {
        for (const Planned &p : planned) result.links[p.write->linkId].problem = problem;
    };

    {
        const TraktorSync sync(*data.doc, *data.map);
        std::vector<TraktorWrite> all;
        for (const LinkWrite &write : writes) {
            LinkWritten &written = result.links[write.linkId];
            auto link = data.links.find(write.linkId);
            if (link == data.links.end()) {
                written.problem = "Traktor's playlist was not read.";
                continue;
            }
            TraktorWrite one{&link->second, write.ids, write.folderPath, write.name};
            written.problem = sync.writeProblem(one);
            written.name = link->second.name;
            written.folderPath = link->second.folderPath;
            if (!written.problem.empty()) continue;
            all.push_back(std::move(one));
            planned.push_back({&write, link->second.uuid, link->second.keys});
        }
        if (planned.empty()) return;

        edit = sync.buildEdit(all);
        for (Planned &p : planned) {
            auto keys = edit.playlistKeys.find(p.uuid);
            if (keys != edit.playlistKeys.end()) p.keys = keys->second;
        }
        if (edit.playlistKeys.empty() && edit.newNodes.empty()) {
            // They hold it already.
            for (const Planned &p : planned) result.links[p.write->linkId].remote = linkItems(p.write->ids, p.keys);
            result.stamp = data.stamp;
            return;
        }

        std::string text, err;
        if (!applyEdit(*data.doc, edit, text, err)) return failAll("Traktor's collection was not changed: " + err + ".");
        after = NmlBytes::fromString(std::move(text));
        if (!verifyEdit(*data.doc, edit, after, acceptedByXMLParser, err)) {
            return failAll("Traktor's collection was not changed, the check found a mistake: " + err + ".");
        }
    }
    data.doc.reset();

    if (_cancelled->load()) return failAll("foobar2000 is quitting.");
    if (!beforeWrite()) return failAll("Traktor's collection was not changed: the links could not be saved.");

    std::shared_ptr<std::atomic<bool>> cancelled = _cancelled;
    SwapRequest request;
    request.path = data.path;
    request.expectedStamp = data.stamp;
    request.backupDir = homeDirectory() + "/Library/Application Support/foo_jl_plorg/traktor";
    request.bytes = after;
    request.traktorRunning = [cancelled] { return cancelled->load() || PlorgTraktorIsRunning(); };
    request.now = [] { return (int64_t)time(nullptr); };
    request.freeBytes = [&data]() -> uint64_t {
        struct statfs info;
        if (statfs(data.path.c_str(), &info) != 0) return 0;
        return (uint64_t)info.f_bavail * (uint64_t)info.f_bsize;
    };
    std::string stamp, err;
    dispatch_group_enter(_swap);
    const bool swapped = swapCollection(macFiles(), macDisk(), request, stamp, err);
    dispatch_group_leave(_swap);
    after.reset();
    request.bytes.reset();
    if (!swapped) return failAll("Traktor's collection was not changed: " + err + ".");

    // What the playlists hold now.
    std::string readStamp;
    std::unique_ptr<NmlDocument> doc = [self readCollection:data.path stamp:readStamp error:err];
    if (!doc || readStamp != stamp) return failAll("Traktor's collection was changed, but can't be read back now.");
    const TraktorSync sync(*doc, *data.map);
    for (const Planned &p : planned) {
        LinkWritten &written = result.links[p.write->linkId];
        TraktorLink link;
        link.uuid = p.uuid;
        sync.readPlaylist(link);
        if (link.state != TraktorLink::State::Ok) {
            written.problem = "Traktor's playlist can't be read back.";
            continue;
        }
        // The planned ids, as far as the tracks are the planned ones.
        link.baseRemote = linkItems(p.write->ids, p.keys);
        sync.assignLinkIds(link);
        written.remote = linkItems(link.remoteIds, link.keys);
        written.name = link.name;
        written.folderPath = link.folderPath;
    }
    result.stamp = stamp;
    FB2K_console_formatter() << "[Plorg] Traktor's collection was changed: " << planned.size() << " playlist(s), "
                             << edit.newEntries.size() << " new track(s)";
}

@end
