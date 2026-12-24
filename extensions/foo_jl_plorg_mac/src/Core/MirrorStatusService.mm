//
//  MirrorStatusService.mm
//  foo_plorg_mac
//
//  Mirror SSD state for %plorg_mirror_status%. See MirrorStatusService.h.
//
//  Threading: every state change runs on the main queue (DiskArbitration is
//  scheduled there too). Only the walk runs on a background serial queue; it
//  carries the mount generation it started with, and main drops results whose
//  generation moved. The published snapshot sits behind one mutex that guards
//  only the shared_ptr copy/swap and is never held across a foobar2000 or
//  Objective-C call.
//

#import "MirrorStatusService.h"
#import "ConfigHelper.h"
#include "MirrorWalk.h"

#import <DiskArbitration/DiskArbitration.h>

// [plorg mirror selftest] begin (temporary, revert before merge)
#include "../Integration/MirrorSelfTest.h"
// [plorg mirror selftest] end

#include <sys/mount.h>
#include <pwd.h>
#include <unistd.h>

#include <limits.h>
#include <mutex>
#include <string>
#include <vector>

using namespace plorg_mirror;

NSNotificationName const PlorgMirrorStatusChangedNotification = @"PlorgMirrorStatusChanged";
NSString * const PlorgMirrorVolumeUUIDKey = @"uuid";
NSString * const PlorgMirrorVolumeNameKey = @"name";
NSString * const PlorgMirrorVolumeMountPathKey = @"mountPath";
static NSString * const kVolumeBSDNameKey = @"bsdName";

static const uint64_t kRescanIntervalSeconds = 15 * 60;
static const uint64_t kRescanLeewaySeconds = 60;

namespace {

// Never destroyed: process_field may still run during static destruction.
struct SnapshotHolder {
    std::mutex mutex;
    std::shared_ptr<const MirrorSnapshot> current;
};

SnapshotHolder &snapshotHolder() {
    static SnapshotHolder *holder = new SnapshotHolder();
    return *holder;
}

void setCurrentSnapshot(std::shared_ptr<const MirrorSnapshot> snapshot) {
    std::shared_ptr<const MirrorSnapshot> previous;
    {
        std::lock_guard<std::mutex> lock(snapshotHolder().mutex);
        previous = std::move(snapshotHolder().current);
        snapshotHolder().current = std::move(snapshot);
    }
    // previous is released here, outside the lock.
}

std::string homeDirectory() {
    // The real home even if the host were sandboxed: foobar2000 stores the
    // real path in its playlists.
    if (const struct passwd *pw = getpwuid(getuid())) {
        if (pw->pw_dir && pw->pw_dir[0] == '/') return pw->pw_dir;
    }
    const char *home = NSHomeDirectory().UTF8String;
    return home ? home : "";
}

std::string utf8(NSString *s) {
    const char *c = s.UTF8String;
    return c ? c : "";
}

NSString *nsString(const std::string &s) {
    return [NSString stringWithUTF8String:s.c_str()] ?: @"";
}

NSString *uuidFromDescription(NSDictionary *desc) {
    id value = desc[(__bridge NSString *)kDADiskDescriptionVolumeUUIDKey];
    if (!value || CFGetTypeID((__bridge CFTypeRef)value) != CFUUIDGetTypeID()) return nil;
    CFStringRef s = CFUUIDCreateString(kCFAllocatorDefault, (__bridge CFUUIDRef)value);
    return s ? [(__bridge_transfer NSString *)s uppercaseString] : nil;
}

NSString *mountPathFromDescription(NSDictionary *desc) {
    id value = desc[(__bridge NSString *)kDADiskDescriptionVolumePathKey];
    if (![value isKindOfClass:[NSURL class]]) return nil;
    NSString *path = [(NSURL *)value path];
    return path.length > 0 ? path : nil;
}

NSString *nameFromDescription(NSDictionary *desc) {
    id value = desc[(__bridge NSString *)kDADiskDescriptionVolumeNameKey];
    return [value isKindOfClass:[NSString class]] && [value length] > 0 ? value : nil;
}

// DiskArbitration description of the disk behind a mount: by BSD name from
// f_mntfromname first, then by mount path (FSKit volumes may not report a
// BSD node there).
NSDictionary *descriptionForMount(DASessionRef session, const struct statfs &st) {
    NSDictionary *desc = nil;
    const char *from = st.f_mntfromname;
    if (strncmp(from, "/dev/", 5) == 0) from += 5;
    if (from[0] != '\0') {
        DADiskRef disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, from);
        if (disk) {
            desc = CFBridgingRelease(DADiskCopyDescription(disk));
            CFRelease(disk);
        }
    }
    if (uuidFromDescription(desc)) return desc;

    NSURL *url = [NSURL fileURLWithFileSystemRepresentation:st.f_mntonname
                                                isDirectory:YES
                                              relativeToURL:nil];
    if (!url) return desc;
    DADiskRef byPath = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, (__bridge CFURLRef)url);
    if (byPath) {
        NSDictionary *pathDesc = CFBridgingRelease(DADiskCopyDescription(byPath));
        CFRelease(byPath);
        if (uuidFromDescription(pathDesc)) return pathDesc;
    }
    return desc;
}

// Volume UUID of the file system an open walk root lives on. Background-safe:
// a private, unscheduled session used for synchronous queries only.
std::string volumeUUIDForStatfs(const struct statfs &st) {
    @autoreleasepool {
        DASessionRef session = DASessionCreate(kCFAllocatorDefault);
        if (!session) return "";
        NSString *uuid = uuidFromDescription(descriptionForMount(session, st));
        CFRelease(session);
        return utf8(uuid);
    }
}

// Mount table only, never a stat: true when path is on (or below) a network
// mount, where even readlink could hang on a dead share.
bool isOnNetworkMount(const std::string &path) {
    struct statfs *mounts = nullptr;
    int count = getmntinfo_r_np(&mounts, MNT_NOWAIT);
    bool onNetwork = false;
    for (int i = 0; i < count && mounts; i++) {
        bool network = !(mounts[i].f_flags & MNT_LOCAL) || isNetworkFsType(mounts[i].f_fstypename);
        if (network && pathIsAtOrBelow(path, mounts[i].f_mntonname)) {
            onNetwork = true;
            break;
        }
    }
    free(mounts);
    return onNetwork;
}

// Current target of the share folder link, or "" (not a link, unreadable, or
// on a network mount). readlink reads the link itself and never enters the
// share.
std::string linkTargetOfFolder(const std::string &folder) {
    if (folder.empty() || isOnNetworkMount(folder)) return "";
    char buf[PATH_MAX];
    ssize_t n = readlink(folder.c_str(), buf, sizeof(buf) - 1);
    if (n <= 0) return "";
    return resolveLinkTarget(folder, std::string(buf, (size_t)n));
}

bool samePrefixes(const std::vector<MirrorPrefix> &a, const std::vector<MirrorPrefix> &b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); i++) {
        if (a[i].raw != b[i].raw) return false;
    }
    return true;
}

} // namespace

std::shared_ptr<const MirrorSnapshot> PlorgMirrorCurrentSnapshot() {
    std::lock_guard<std::mutex> lock(snapshotHolder().mutex);
    return snapshotHolder().current;
}

typedef NS_ENUM(NSInteger, PlorgMirrorDiskEvent) {
    PlorgMirrorDiskEventAppeared,
    PlorgMirrorDiskEventDisappeared,
    PlorgMirrorDiskEventChanged,
};

@interface PlorgMirrorStatusService ()
- (void)diskEvent:(DADiskRef)disk kind:(PlorgMirrorDiskEvent)kind;
@end

static void mirrorDiskAppeared(DADiskRef disk, void *context) {
    [(__bridge PlorgMirrorStatusService *)context diskEvent:disk kind:PlorgMirrorDiskEventAppeared];
}

static void mirrorDiskDisappeared(DADiskRef disk, void *context) {
    [(__bridge PlorgMirrorStatusService *)context diskEvent:disk kind:PlorgMirrorDiskEventDisappeared];
}

static void mirrorDiskChanged(DADiskRef disk, CFArrayRef keys, void *context) {
    (void)keys;
    [(__bridge PlorgMirrorStatusService *)context diskEvent:disk kind:PlorgMirrorDiskEventChanged];
}

@implementation PlorgMirrorStatusService {
    BOOL _started;
    BOOL _stopped;

    // Settings
    NSString *_uuid;                 // uppercase, "" = feature off
    NSString *_name;
    std::string _subfolder;          // normalized, "" = disk root
    bool _subfolderValid;
    std::string _shareFolder;        // absolute, "" = not set or invalid
    std::vector<MirrorPrefix> _prefixes;

    // Connection
    NSString *_mountPath;            // nil = not connected
    std::string _bsdName;
    uint64_t _generation;

    // Index of the current mount
    std::shared_ptr<const std::vector<uint64_t>> _index;
    size_t _indexFileCount;
    NSDate *_indexDate;

    // Scanning
    BOOL _scanning;
    BOOL _scanPending;
    NSString *_lastError;
    BOOL _lastErrorRootMissing;
    std::shared_ptr<std::atomic<bool>> _cancel;
    dispatch_queue_t _scanQueue;
    dispatch_source_t _timer;

    DASessionRef _session;
}

+ (instancetype)shared {
    static PlorgMirrorStatusService *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [[PlorgMirrorStatusService alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _uuid = @"";
        _name = @"";
        _subfolderValid = true;
        _cancel = std::make_shared<std::atomic<bool>>(false);
        _scanQueue = dispatch_queue_create("com.foobar2000.plorg.mirror-scan", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

#pragma mark - Lifecycle

- (void)start {
    if (_started) return;
    _started = YES;

    // One-time migration: a setup from before the Mirror SSD checkbox that
    // already has an SSD chosen stays on. From then on the stored value decides.
    if (plorg_config::getConfigInt(plorg_config::kMirrorEnabled, -1) < 0 &&
        plorg_config::getConfigString(plorg_config::kMirrorVolumeUUID, "").length > 0) {
        plorg_config::setConfigInt(plorg_config::kMirrorEnabled, 1);
    }

    [self loadSettings];
    [self rebuildPrefixes];

    _session = DASessionCreate(kCFAllocatorDefault);
    if (_session) {
        CFDictionaryRef match = kDADiskDescriptionMatchVolumeMountable;
        void *context = (__bridge void *)self;
        DARegisterDiskAppearedCallback(_session, match, mirrorDiskAppeared, context);
        DARegisterDiskDisappearedCallback(_session, match, mirrorDiskDisappeared, context);
        NSArray *keys = @[ (__bridge NSString *)kDADiskDescriptionVolumePathKey ];
        DARegisterDiskDescriptionChangedCallback(_session, match, (__bridge CFArrayRef)keys,
                                                 mirrorDiskChanged, context);
        DASessionSetDispatchQueue(_session, dispatch_get_main_queue());
    } else {
        FB2K_console_formatter() << "[Plorg Mirror] DiskArbitration session unavailable; "
                                    "connect and disconnect are only noticed on Rescan now";
    }

    [self probeConnection];
    if (!_mountPath) [self publish];  // connected: the probe already published
}

- (void)stop {
    if (!_started || _stopped) return;
    _stopped = YES;
    _cancel->store(true);
    if (_session) {
        void *context = (__bridge void *)self;
        DASessionSetDispatchQueue(_session, NULL);
        DAUnregisterCallback(_session, (void *)mirrorDiskAppeared, context);
        DAUnregisterCallback(_session, (void *)mirrorDiskDisappeared, context);
        DAUnregisterCallback(_session, (void *)mirrorDiskChanged, context);
        CFRelease(_session);
        _session = NULL;
    }
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
    self.snapshotPublishedHandler = nil;
}

#pragma mark - Settings

+ (BOOL)isValidShareFolderSetting:(NSString *)setting {
    std::string s = utf8([setting stringByTrimmingCharactersInSet:
                          [NSCharacterSet whitespaceAndNewlineCharacterSet]]);
    return s.empty() || !normalizeFolderSetting(s, homeDirectory()).empty();
}

+ (NSString *)normalizedSubfolderSetting:(NSString *)setting {
    std::string out;
    if (!normalizeSubfolder(utf8(setting), out)) return nil;
    return nsString(out);
}

- (void)loadSettings {
    // Unticked in the preferences: no SSD, so settingsChanged drops the
    // connection, timer and index, and the field goes empty (state Off). The
    // saved SSD is kept for when it is ticked again.
    NSString *savedUUID = [plorg_config::getConfigString(plorg_config::kMirrorVolumeUUID, "") uppercaseString] ?: @"";
    _uuid = plorg_config::mirrorEnabled() ? savedUUID : @"";
    _name = plorg_config::getConfigString(plorg_config::kMirrorVolumeName, "") ?: @"";

    std::string sub;
    _subfolderValid = normalizeSubfolder(utf8(plorg_config::getConfigString(plorg_config::kMirrorSubfolder, "")), sub);
    _subfolder = _subfolderValid ? sub : "";

    _shareFolder = normalizeFolderSetting(utf8(plorg_config::getConfigString(plorg_config::kMirrorShareFolder, "")),
                                          homeDirectory());
}

// Share folder prefix plus the link's current target. True when they changed.
- (BOOL)rebuildPrefixes {
    std::vector<MirrorPrefix> prefixes;
    MirrorPrefix share;
    if (!_shareFolder.empty() && makePrefix(_shareFolder, share)) {
        prefixes.push_back(share);
        MirrorPrefix alias;
        std::string target = linkTargetOfFolder(_shareFolder);
        if (!target.empty() && makePrefix(target, alias) && alias.raw != share.raw) {
            prefixes.push_back(alias);
        }
    }
    if (samePrefixes(prefixes, _prefixes)) return NO;
    _prefixes = std::move(prefixes);
    return YES;
}

- (BOOL)featureUsable {
    return _uuid.length > 0 && !_prefixes.empty() && _subfolderValid;
}

- (void)settingsChanged {
    if (!_started || _stopped) return;

    NSString *oldUUID = _uuid;
    std::string oldSubfolder = _subfolder;
    bool oldSubfolderValid = _subfolderValid;

    [self loadSettings];
    [self rebuildPrefixes];

    if (![oldUUID isEqualToString:_uuid]) {
        [self dropConnection];
        [self probeConnection];
        if (!_mountPath) [self publish];
        return;
    }
    if (oldSubfolder != _subfolder || oldSubfolderValid != _subfolderValid) {
        // Different folder on the SSD: the old index answers for the wrong tree.
        _generation++;
        _index.reset();
        _indexFileCount = 0;
        _indexDate = nil;
        _lastError = nil;
    }
    if (!_index) {
        // A new configuration gets a fresh first scan ("SSD indexing").
        _lastError = nil;
        _lastErrorRootMissing = NO;
    }
    [self publish];
    [self requestScan];
}

- (void)rescanNow {
    if (!_started || _stopped) return;
    [self probeConnection];
    [self requestScan];
}

#pragma mark - Connection

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)connectedLocalVolumes {
    NSMutableArray *result = [NSMutableArray array];
    struct statfs *mounts = nullptr;
    int count = getmntinfo_r_np(&mounts, MNT_NOWAIT);
    if (count <= 0 || !mounts) {
        free(mounts);
        return result;
    }
    DASessionRef session = DASessionCreate(kCFAllocatorDefault);
    for (int i = 0; i < count && session; i++) {
        const struct statfs &m = mounts[i];
        // Network mounts are skipped here, before any query touches them.
        if (!(m.f_flags & MNT_LOCAL) || isNetworkFsType(m.f_fstypename)) continue;
        if (m.f_flags & MNT_DONTBROWSE) continue;  // system volumes (Preboot, VM, ...)
        if (strcmp(m.f_mntonname, "/") == 0) continue;
        if (strcmp(m.f_fstypename, "devfs") == 0 || strcmp(m.f_fstypename, "autofs") == 0) continue;

        NSDictionary *desc = descriptionForMount(session, m);
        NSString *uuid = uuidFromDescription(desc);
        if (!uuid) continue;
        NSString *mountPath = [NSString stringWithUTF8String:m.f_mntonname];
        if (!mountPath) continue;
        NSString *name = nameFromDescription(desc) ?: mountPath.lastPathComponent;
        id bsd = desc[(__bridge NSString *)kDADiskDescriptionMediaBSDNameKey];
        [result addObject:@{
            PlorgMirrorVolumeUUIDKey: uuid,
            PlorgMirrorVolumeNameKey: name,
            PlorgMirrorVolumeMountPathKey: mountPath,
            kVolumeBSDNameKey: [bsd isKindOfClass:[NSString class]] ? bsd : @"",
        }];
    }
    if (session) CFRelease(session);
    free(mounts);
    return result;
}

// Finds the saved disk in the mount table.
- (void)probeConnection {
    NSString *mountPath = nil;
    NSString *name = nil;
    std::string bsd;
    if (_uuid.length > 0) {
        for (NSDictionary<NSString *, NSString *> *volume in [[self class] connectedLocalVolumes]) {
            if ([volume[PlorgMirrorVolumeUUIDKey] isEqualToString:_uuid]) {
                mountPath = volume[PlorgMirrorVolumeMountPathKey];
                name = volume[PlorgMirrorVolumeNameKey];
                bsd = utf8(volume[kVolumeBSDNameKey]);
                break;
            }
        }
    }
    [self setMountPath:mountPath bsdName:bsd name:name];
}

- (void)diskEvent:(DADiskRef)disk kind:(PlorgMirrorDiskEvent)kind {
    if (_stopped) return;
    NSDictionary *desc = CFBridgingRelease(DADiskCopyDescription(disk));
    NSString *uuid = uuidFromDescription(desc);
    const char *bsdName = DADiskGetBSDName(disk);
    std::string bsd = bsdName ? bsdName : "";
    NSString *path = mountPathFromDescription(desc);

    // [plorg mirror selftest] begin (temporary, revert before merge)
    PlorgMirrorSelfTestDiskEvent(kind == PlorgMirrorDiskEventAppeared ? "appeared"
                                 : kind == PlorgMirrorDiskEventDisappeared ? "disappeared" : "changed",
                                 bsd, uuid, path);
    // [plorg mirror selftest] end

    if (_uuid.length == 0) return;
    BOOL matches = uuid && [uuid isEqualToString:_uuid];
    BOOL isOurDisk = !bsd.empty() && bsd == _bsdName;

    if (kind == PlorgMirrorDiskEventDisappeared) {
        if (matches || isOurDisk) [self setMountPath:nil bsdName:"" name:nil];
        return;
    }
    if (!matches) {
        // The disk we were using now reports another volume: treat as gone.
        if (isOurDisk && _mountPath) [self setMountPath:nil bsdName:"" name:nil];
        return;
    }
    [self setMountPath:path bsdName:bsd name:nameFromDescription(desc)];
}

- (void)setMountPath:(NSString *)path bsdName:(const std::string &)bsd name:(NSString *)name {
    if (path && name.length > 0 && ![name isEqualToString:_name]) {
        _name = name;
        plorg_config::setConfigString(plorg_config::kMirrorVolumeName, name);
    }
    BOOL same = (!path && !_mountPath) || (path && [path isEqualToString:_mountPath]);
    if (same) {
        if (path && !bsd.empty()) _bsdName = bsd;
        return;
    }
    [self dropConnection];
    _mountPath = [path copy];
    _bsdName = path ? bsd : "";
    [self updateTimer];
    [self publish];
    if (_mountPath) [self requestScan];
}

// Forgets the mount and its index (no answers from an unplugged SSD).
- (void)dropConnection {
    _generation++;
    _mountPath = nil;
    _bsdName.clear();
    _index.reset();
    _indexFileCount = 0;
    _indexDate = nil;
    _lastError = nil;
    _lastErrorRootMissing = NO;
    [self updateTimer];
}

- (void)updateTimer {
    if (_mountPath && !_stopped) {
        if (_timer) return;
        _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        uint64_t interval = kRescanIntervalSeconds * NSEC_PER_SEC;
        dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)interval),
                                  interval, kRescanLeewaySeconds * NSEC_PER_SEC);
        __weak PlorgMirrorStatusService *weakSelf = self;
        dispatch_source_set_event_handler(_timer, ^{
            [weakSelf requestScan];
        });
        dispatch_resume(_timer);
    } else if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
}

#pragma mark - Scanning

- (void)requestScan {
    if (!_started || _stopped || !_mountPath || ![self featureUsable]) return;
    if (_scanning) {
        _scanPending = YES;
        return;
    }
    [self startScan];
}

- (void)startScan {
    _scanning = YES;
    _scanPending = NO;

    // Each scan re-reads the link target, so a re-pointed link maps too.
    if ([self rebuildPrefixes]) [self publish];
    if (![self featureUsable]) {
        _scanning = NO;
        [self postStatus];
        return;
    }

    std::string mountPath = utf8(_mountPath);
    std::string root = _subfolder.empty() ? mountPath : mountPath + "/" + _subfolder;
    std::string expectedUUID = utf8(_uuid);
    uint64_t generation = _generation;
    std::shared_ptr<std::atomic<bool>> cancel = _cancel;
    [self postStatus];

    RootCheck check = [mountPath, expectedUUID](const struct statfs &st) -> std::string {
        if (mountPath != st.f_mntonname) return "the SSD is no longer mounted at " + mountPath;
        std::string uuid = volumeUUIDForStatfs(st);
        if (uuid.empty()) return "cannot read the volume ID at " + mountPath;
        if (uuid != expectedUUID) return "a different disk is mounted at " + mountPath;
        return "";
    };

    __weak PlorgMirrorStatusService *weakSelf = self;
    dispatch_async(_scanQueue, ^{
        CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();
        auto result = std::make_shared<WalkResult>(walkMirrorTree(root, check, cancel.get()));
        double seconds = CFAbsoluteTimeGetCurrent() - started;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf scanFinished:result seconds:seconds generation:generation];
        });
    });
}

- (void)scanFinished:(std::shared_ptr<WalkResult>)result
             seconds:(double)seconds
          generation:(uint64_t)generation {
    _scanning = NO;
    if (_stopped) return;

    // [plorg mirror selftest] begin (temporary, revert before merge)
    PlorgMirrorSelfTestScan(seconds, result->fileCount, result->ok, result->error,
                            generation != _generation);
    // [plorg mirror selftest] end

    BOOL failedWithoutIndex = NO;
    if (generation == _generation) {
        if (result->ok) {
            _index = std::make_shared<const std::vector<uint64_t>>(std::move(result->keys));
            _indexFileCount = result->fileCount;
            _indexDate = [NSDate date];
            _lastError = nil;
            _lastErrorRootMissing = NO;
            [self publish];
        } else {
            // Keep the previous index; the status line shows the error.
            _lastError = nsString(result->error);
            _lastErrorRootMissing = result->rootMissing;
            failedWithoutIndex = !_index;
            FB2K_console_formatter() << "[Plorg Mirror] Scan failed: " << result->error.c_str();
        }
    }
    (void)seconds;

    if (_scanPending) {
        _scanPending = NO;
        [self requestScan];
    }
    // No index: the field goes empty, not "SSD indexing". Retries (timer,
    // Rescan now) stay that way while they run, so a failing setup causes no
    // refresh pass until the outcome changes.
    if (failedWithoutIndex) {
        [self publish];
    } else {
        [self postStatus];
    }
}

#pragma mark - Publishing

- (void)publish {
    auto snapshot = std::make_shared<MirrorSnapshot>();
    snapshot->prefixes = _prefixes;
    snapshot->mountGeneration = _generation;
    if (![self featureUsable]) {
        snapshot->state = MirrorState::Off;
    } else if (!_mountPath) {
        snapshot->state = MirrorState::NotConnected;
    } else if (_index) {
        snapshot->state = MirrorState::Ready;
        snapshot->index = _index;
    } else if (_lastError) {
        // A scan of this mount and configuration failed: no answers until one
        // succeeds, also while a retry runs.
        snapshot->state = MirrorState::ScanFailed;
    } else {
        // First scan after connect or a settings change: running or queued.
        snapshot->state = MirrorState::Indexing;
    }
    setCurrentSnapshot(std::move(snapshot));
    // [plorg mirror selftest] begin (temporary, revert before merge)
    PlorgMirrorSelfTestSnapshot();
    // [plorg mirror selftest] end

    if (self.snapshotPublishedHandler) self.snapshotPublishedHandler();
    [self postStatus];
}

- (void)postStatus {
    [[NSNotificationCenter defaultCenter] postNotificationName:PlorgMirrorStatusChangedNotification
                                                        object:self];
}

- (NSString *)statusText {
    if (_uuid.length == 0) return @"Off: no SSD chosen";
    if (_shareFolder.empty()) return @"Share folder not set";
    if (!_subfolderValid) return @"Folder on the SSD is not a relative path";
    if (!_mountPath) return @"Not connected";

    NSString *connected = nil;
    if (_index) {
        NSString *files = [NSNumberFormatter localizedStringFromNumber:@(_indexFileCount)
                                                           numberStyle:NSNumberFormatterDecimalStyle];
        NSString *time = [NSDateFormatter localizedStringFromDate:_indexDate
                                                        dateStyle:NSDateFormatterNoStyle
                                                        timeStyle:NSDateFormatterShortStyle];
        connected = [NSString stringWithFormat:@"Connected at %@: %@ files, scanned %@",
                     _mountPath, files, time];
    }
    if (_scanning) {
        return connected ? [connected stringByAppendingString:@". Rescanning..."] : @"Scanning...";
    }
    if (_lastError) {
        NSString *error = _lastErrorRootMissing
            ? @"SSD folder not found"
            : [NSString stringWithFormat:@"Scan failed: %@", _lastError];
        return connected ? [NSString stringWithFormat:@"%@. %@", connected, error] : error;
    }
    return connected ?: @"Scanning...";
}

@end
