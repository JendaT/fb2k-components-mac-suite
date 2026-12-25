//
//  MirrorStatusService.mm
//  foo_plorg_mac
//
//  The disks of core/plorg/MirrorController.h: DiskArbitration (its callbacks
//  come on the main queue), the mount table, links and the walk.
//

#import "MirrorStatusService.h"
#import "ConfigHelper.h"
#include "MirrorWalk.h"
#include "Bridge.h"
#include "Services.h"
#include "plorg/MirrorController.h"

#import <DiskArbitration/DiskArbitration.h>

// [plorg mirror selftest] begin (temporary, revert before merge)
#include "../Integration/MirrorSelfTest.h"
// [plorg mirror selftest] end

#include <sys/mount.h>
#include <pwd.h>
#include <unistd.h>

#include <limits.h>
#include <optional>
#include <string>
#include <vector>

using namespace plorg_mirror;

NSNotificationName const PlorgMirrorStatusChangedNotification = @"PlorgMirrorStatusChanged";
NSString * const PlorgMirrorVolumeUUIDKey = @"uuid";
NSString * const PlorgMirrorVolumeNameKey = @"name";
NSString * const PlorgMirrorVolumeMountPathKey = @"mountPath";

namespace {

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

// Mounted local disks with a volume UUID.
std::vector<MirrorVolume> localVolumes() {
    std::vector<MirrorVolume> result;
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
        result.push_back({utf8(uuid), utf8(name), utf8(mountPath), [bsd isKindOfClass:[NSString class]] ? utf8(bsd) : ""});
    }
    if (session) CFRelease(session);
    free(mounts);
    return result;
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

// Never destroyed: process_field may still run during static destruction.
const std::shared_ptr<MirrorSnapshotHolder> &snapshotHolder() {
    static const auto &holder = *new auto(std::make_shared<MirrorSnapshotHolder>());
    return holder;
}

void diskAppeared(DADiskRef disk, void *context);
void diskDisappeared(DADiskRef disk, void *context);
void diskChanged(DADiskRef disk, CFArrayRef keys, void *context);

class MacMirrorHost final : public MirrorHost {
public:
    MirrorController *controller = nullptr;  // owns this

    void startWatching() override {
        session_ = DASessionCreate(kCFAllocatorDefault);
        if (!session_) {
            FB2K_console_formatter() << "[Plorg Mirror] DiskArbitration session unavailable; "
                                        "connect and disconnect are only noticed on Rescan now";
            return;
        }
        CFDictionaryRef match = kDADiskDescriptionMatchVolumeMountable;
        DARegisterDiskAppearedCallback(session_, match, diskAppeared, this);
        DARegisterDiskDisappearedCallback(session_, match, diskDisappeared, this);
        NSArray *keys = @[ (__bridge NSString *)kDADiskDescriptionVolumePathKey ];
        DARegisterDiskDescriptionChangedCallback(session_, match, (__bridge CFArrayRef)keys, diskChanged, this);
        DASessionSetDispatchQueue(session_, dispatch_get_main_queue());
    }

    void stopWatching() override {
        if (!session_) return;
        DASessionSetDispatchQueue(session_, NULL);
        DAUnregisterCallback(session_, (void *)diskAppeared, this);
        DAUnregisterCallback(session_, (void *)diskDisappeared, this);
        DAUnregisterCallback(session_, (void *)diskChanged, this);
        CFRelease(session_);
        session_ = NULL;
    }

    std::vector<MirrorVolume> volumes() override { return localVolumes(); }
    std::string linkTarget(const std::string &folder) override { return linkTargetOfFolder(folder); }

    WalkResult walk(const std::string &folder, const std::string &mountPath, const std::string &expectedUUID,
                    const jl::CancelToken &cancel) override {
        const RootCheck check = [&](const struct statfs &st) -> std::string {
            if (mountPath != st.f_mntonname) return "the SSD is no longer mounted at " + mountPath;
            const std::string uuid = volumeUUIDForStatfs(st);
            if (uuid.empty()) return "cannot read the volume ID at " + mountPath;
            if (uuid != expectedUUID) return "a different disk is mounted at " + mountPath;
            return "";
        };
        return walkMirrorTree(folder, check, &cancel);
    }

    std::string number(size_t n) override {
        return utf8([NSNumberFormatter localizedStringFromNumber:@(n) numberStyle:NSNumberFormatterDecimalStyle]);
    }
    std::string shortTime(jl::WallTime t) override {
        return utf8([NSDateFormatter localizedStringFromDate:[NSDate dateWithTimeIntervalSince1970:jl::unixSeconds(t)]
                                                   dateStyle:NSDateFormatterNoStyle
                                                   timeStyle:NSDateFormatterShortStyle]);
    }

    // [plorg mirror selftest] begin (temporary, revert before merge)
    void scanned(double seconds, const WalkResult &result, bool discarded) override {
        PlorgMirrorSelfTestScan(seconds, result.fileCount, result.ok, result.error, discarded);
    }
    // [plorg mirror selftest] end

    void diskEvent(DADiskRef disk, MirrorController::DiskEvent event) {
        if (!session_) return;
        NSDictionary *desc = CFBridgingRelease(DADiskCopyDescription(disk));
        NSString *uuid = uuidFromDescription(desc);
        const char *bsdName = DADiskGetBSDName(disk);
        const std::string bsd = bsdName ? bsdName : "";
        NSString *path = mountPathFromDescription(desc);

        // [plorg mirror selftest] begin (temporary, revert before merge)
        PlorgMirrorSelfTestDiskEvent(event == MirrorController::DiskEvent::Appeared ? "appeared"
                                     : event == MirrorController::DiskEvent::Disappeared ? "disappeared" : "changed",
                                     bsd, uuid, path);
        // [plorg mirror selftest] end

        controller->diskEvent(event, {utf8(uuid), utf8(nameFromDescription(desc)), utf8(path), bsd});
    }

private:
    DASessionRef session_ = NULL;
};

void diskAppeared(DADiskRef disk, void *context) {
    static_cast<MacMirrorHost *>(context)->diskEvent(disk, MirrorController::DiskEvent::Appeared);
}
void diskDisappeared(DADiskRef disk, void *context) {
    static_cast<MacMirrorHost *>(context)->diskEvent(disk, MirrorController::DiskEvent::Disappeared);
}
void diskChanged(DADiskRef disk, CFArrayRef, void *context) {
    static_cast<MacMirrorHost *>(context)->diskEvent(disk, MirrorController::DiskEvent::Changed);
}

} // namespace

std::shared_ptr<const MirrorSnapshot> PlorgMirrorCurrentSnapshot() {
    return snapshotHolder()->current();
}

@implementation PlorgMirrorStatusService {
    std::optional<MirrorController> _controller;
    jl::ObserverList<>::Token _published, _statusChanged;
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
        const auto host = std::make_shared<MacMirrorHost>();
        _controller.emplace(MirrorController::Services{
            .host = host,
            .snapshots = snapshotHolder(),
            .settings = plorg_config::sharedSettings(),
            .log = jl::fb2kx::makeConsoleLog("[Plorg Mirror]"),
            .executor = jl::makeExecutor(),
            .clock = jl::makeClock(),
            .home = homeDirectory(),
        });
        host->controller = &*_controller;
        __weak PlorgMirrorStatusService *weakSelf = self;
        _published = _controller->published.add([weakSelf] {
            // [plorg mirror selftest] begin (temporary, revert before merge)
            PlorgMirrorSelfTestSnapshot();
            // [plorg mirror selftest] end
            PlorgMirrorStatusService *service = weakSelf;
            if (service.snapshotPublishedHandler) service.snapshotPublishedHandler();
        });
        _statusChanged = _controller->statusChanged.add([weakSelf] {
            [[NSNotificationCenter defaultCenter] postNotificationName:PlorgMirrorStatusChangedNotification object:weakSelf];
        });
    }
    return self;
}

- (void)start {
    _controller->start();
}

- (void)stop {
    _controller->stop();
    self.snapshotPublishedHandler = nil;
}

- (void)settingsChanged {
    _controller->settingsChanged();
}

- (void)rescanNow {
    _controller->rescanNow();
}

- (NSString *)statusText {
    return jl::ns(_controller->statusText());
}

+ (BOOL)isValidShareFolderSetting:(NSString *)setting {
    return isValidShareFolder(utf8(setting), homeDirectory());
}

+ (NSString *)normalizedSubfolderSetting:(NSString *)setting {
    std::string out;
    return normalizeSubfolder(utf8(setting), out) ? jl::ns(out) : nil;
}

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)connectedLocalVolumes {
    NSMutableArray *result = [NSMutableArray array];
    for (const MirrorVolume &volume : localVolumes()) {
        [result addObject:@{
            PlorgMirrorVolumeUUIDKey: jl::ns(volume.uuid),
            PlorgMirrorVolumeNameKey: jl::ns(volume.name),
            PlorgMirrorVolumeMountPathKey: jl::ns(volume.mountPath),
        }];
    }
    return result;
}

@end
