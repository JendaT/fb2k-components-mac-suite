#include "MacSystem.h"
#include "Services.h"
#include "common/Path.h"
#import <Foundation/Foundation.h>
#include <algorithm>
#include <atomic>
JL_BEGIN
namespace {
struct Listener {
    std::shared_ptr<Executor> executor;
    std::function<void(std::vector<FolderChange>)> onMain;
    std::atomic<bool> stopped = false;
};
using ListenerRef = std::shared_ptr<Listener>;

constexpr FSEventStreamEventFlags kLost = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
    | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount;

void arrived(ConstFSEventStreamRef, void* context, std::size_t n, void* paths, const FSEventStreamEventFlags* flags, const FSEventStreamEventId* ids) {
    const ListenerRef& listener = *static_cast<const ListenerRef*>(context);
    std::vector<FolderChange> changes;
    for (std::size_t i = 0; i < n; ++i) {
        if (auto c = folderChange(static_cast<const char* const*>(paths)[i], flags[i], ids[i])) changes.push_back(std::move(*c));
    }
    if (changes.empty()) return;
    listener->executor->postMain([l = listener, changes = std::move(changes)]() mutable { if (!l->stopped) l->onMain(std::move(changes)); });
}

class MacWatcher final : public FolderWatcher {
public:
    MacWatcher() = default;
    MacWatcher(const MacWatcher&) = delete;
    MacWatcher& operator=(const MacWatcher&) = delete;
    ~MacWatcher() override {
        if (!stream_) return;
        listener_->stopped = true;
        if (started_) FSEventStreamStop(stream_);
        FSEventStreamInvalidate(stream_);
        FSEventStreamRelease(stream_);
        dispatch_sync(queue_, ^{});                                // a call that is under way still uses listener_
    }
    bool start(CFArrayRef folders, double latency, FSEventStreamEventId since, ListenerRef listener) {
        listener_ = std::move(listener);
        FSEventStreamContext context{0, &listener_, nullptr, nullptr, nullptr};
        stream_ = FSEventStreamCreate(nullptr, arrived, &context, folders, since, latency, kFSEventStreamCreateFlagFileEvents);
        if (!stream_) return false;
        FSEventStreamSetDispatchQueue(stream_, queue_);
        started_ = FSEventStreamStart(stream_);
        return started_;
    }
private:
    const dispatch_queue_t queue_ = dispatch_queue_create("jl.folder-watcher", DISPATCH_QUEUE_SERIAL);
    ListenerRef listener_;
    FSEventStreamRef stream_ = nullptr;
    bool started_ = false;
};

class MacWatchers final : public FolderWatchers {
public:
    explicit MacWatchers(std::shared_ptr<Executor> executor) : executor_(std::move(executor)) {}
    // Waits for the disk of each folder. Changes are named as the disk spells them, with links resolved. A folder that
    // isn't there yet is watched as well.
    Result<std::unique_ptr<FolderWatcher>> watch(std::vector<std::string> folders, Millis latency, std::uint64_t since, std::function<void(std::vector<FolderChange>)> onMain) override {
        @autoreleasepool {
            NSMutableArray* paths = [NSMutableArray array];
            for (const std::string& f : folders) {
                NSString* path = path::isAbsolute(f) && f.find('\0') == std::string::npos ? [[NSString alloc] initWithBytes:f.data() length:f.size() encoding:NSUTF8StringEncoding] : nil;
                if (!path) return Error{ErrorKind::Malformed, 0, "not an absolute path: " + f};
                [paths addObject:path];
            }
            auto out = std::make_unique<MacWatcher>();
            if (paths.count == 0) return std::unique_ptr<FolderWatcher>(std::move(out));
            const auto listener = std::make_shared<Listener>();
            listener->executor = executor_;
            listener->onMain = std::move(onMain);
            const double seconds = std::chrono::duration<double>(std::max(latency, Millis(0))).count();
            if (!out->start((__bridge CFArrayRef)paths, seconds, since == 0 ? kFSEventStreamEventIdSinceNow : since, listener))
                return Error{ErrorKind::Failed, 0, "FSEvents doesn't start"};
            return std::unique_ptr<FolderWatcher>(std::move(out));
        }
    }
private:
    const std::shared_ptr<Executor> executor_;
};
}
std::optional<FolderChange> folderChange(std::string path, FSEventStreamEventFlags flags, FSEventStreamEventId sequence) {
    if (flags & kFSEventStreamEventFlagHistoryDone) return std::nullopt;
    while (path.size() > 1 && path.back() == '/') path.pop_back();
    return FolderChange{.sequence = sequence, .path = std::move(path), .rescan = (flags & kLost) != 0};
}
std::shared_ptr<FolderWatchers> makeFolderWatchers(std::shared_ptr<Executor> executor) { return std::make_shared<MacWatchers>(std::move(executor)); }
JL_END
