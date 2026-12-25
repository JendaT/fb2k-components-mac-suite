#include "Bridge.h"
#include "MacSystem.h"
#include "Services.h"
#include "common/Path.h"
#import <DiskArbitration/DiskArbitration.h>
#include <algorithm>
#include <cstdlib>
// The components' projects don't link it.
__asm__(".linker_option \"-framework\", \"DiskArbitration\"");
JL_BEGIN
namespace {
NSDictionary* description(DASessionRef session, const struct statfs& m) {
    const auto of = [](DADiskRef disk) -> NSDictionary* {
        if (!disk) return nil;
        NSDictionary* d = CFBridgingRelease(DADiskCopyDescription(disk));
        CFRelease(disk);
        return d;
    };
    const std::string_view from = m.f_mntfromname;
    if (from.starts_with("/dev/")) if (NSDictionary* d = of(DADiskCreateFromBSDName(nullptr, session, m.f_mntfromname + 5))) return d;
    NSURL* root = [NSURL fileURLWithFileSystemRepresentation:m.f_mntonname isDirectory:YES relativeToURL:nil];
    return root ? of(DADiskCreateFromVolumePath(nullptr, session, (__bridge CFURLRef)root)) : nil;
}

struct MacVolumes final : Volumes {
    // In the order they were mounted: of two with one root, the later one lies on top. Only the kernel's own list and the
    // disk daemon are asked, never a volume, so a share that has gone doesn't hold this up.
    std::vector<MountInfo> mounts() override {
        @autoreleasepool {
            struct statfs* list = nullptr;
            const int n = getmntinfo_r_np(&list, MNT_NOWAIT);
            const std::unique_ptr<struct statfs, decltype(&std::free)> owner(list, &std::free);
            const DASessionRef session = DASessionCreate(nullptr);
            std::vector<MountInfo> out;
            for (int i = 0; i < n; ++i) {
                MountInfo m{.root = list[i].f_mntonname, .source = list[i].f_mntfromname, .network = isNetwork(list[i]), .hidden = isHidden(list[i])};
                NSDictionary* d = session ? description(session, list[i]) : nil;
                m.name = str(d[(__bridge NSString*)kDADiskDescriptionVolumeNameKey]);
                if (m.name.empty()) m.name = path::fileName(m.root);
                if (const id uuid = d[(__bridge NSString*)kDADiskDescriptionVolumeUUIDKey])
                    m.id = Uuid::parse(str(CFBridgingRelease(CFUUIDCreateString(nullptr, (__bridge CFUUIDRef)uuid))));
                out.push_back(std::move(m));
            }
            if (session) CFRelease(session);
            // The start disk is two volumes, and what can be written lies on the second. NSURL gives that one's id for "/" too.
            const auto at = [&](std::string_view root) { return std::ranges::find(out, root, &MountInfo::root); };
            if (const auto start = at("/"), files = at("/System/Volumes/Data"); start != out.end() && files != out.end() && files->id) start->id = files->id;
            return out;
        }
    }
};
}
// Some file systems, macFUSE's among them, don't set MNT_LOCAL right.
bool isNetwork(const struct statfs& m) {
    const std::string_view type = m.f_fstypename;
    return !(m.f_flags & MNT_LOCAL) || type == "smbfs" || type == "nfs" || type == "afpfs" || type == "webdav";
}
bool isHidden(const struct statfs& m) { return (m.f_flags & MNT_DONTBROWSE) != 0; }
std::shared_ptr<Volumes> makeVolumes() { return std::make_shared<MacVolumes>(); }
JL_END
