//
//  IntakeWatchStreams.mm
//  foo_jl_intake
//

#include "IntakeWatchStreams.h"

#include "Services.h"

#include <CoreServices/CoreServices.h>
#include <dispatch/dispatch.h>

#include <atomic>
#include <chrono>

namespace intake JL_HIDDEN {

namespace {

std::atomic<size_t> g_liveStreams{0};

static_assert(fsevent::kMustScanSubDirs == kFSEventStreamEventFlagMustScanSubDirs, "FSEvents flag");
static_assert(fsevent::kUserDropped == kFSEventStreamEventFlagUserDropped, "FSEvents flag");
static_assert(fsevent::kKernelDropped == kFSEventStreamEventFlagKernelDropped, "FSEvents flag");
static_assert(fsevent::kEventIdsWrapped == kFSEventStreamEventFlagEventIdsWrapped, "FSEvents flag");
static_assert(fsevent::kHistoryDone == kFSEventStreamEventFlagHistoryDone, "FSEvents flag");
static_assert(fsevent::kMount == kFSEventStreamEventFlagMount, "FSEvents flag");
static_assert(fsevent::kUnmount == kFSEventStreamEventFlagUnmount, "FSEvents flag");
static_assert(fsevent::kItemCreated == kFSEventStreamEventFlagItemCreated, "FSEvents flag");
static_assert(fsevent::kItemRemoved == kFSEventStreamEventFlagItemRemoved, "FSEvents flag");
static_assert(fsevent::kItemRenamed == kFSEventStreamEventFlagItemRenamed, "FSEvents flag");
static_assert(fsevent::kItemModified == kFSEventStreamEventFlagItemModified, "FSEvents flag");
static_assert(fsevent::kItemIsFile == kFSEventStreamEventFlagItemIsFile, "FSEvents flag");
static_assert(fsevent::kItemIsDir == kFSEventStreamEventFlagItemIsDir, "FSEvents flag");
static_assert(fsevent::kItemCloned == kFSEventStreamEventFlagItemCloned, "FSEvents flag");
static_assert(kWatchSinceNow == kFSEventStreamEventIdSinceNow, "kWatchSinceNow is FSEvents' \"since now\"");

using EventHandler = std::function<void(std::vector<WatchEvent> events)>;

void streamCallback(ConstFSEventStreamRef, void *info, size_t count, void *paths,
                    const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    std::vector<WatchEvent> events(count);
    for (size_t i = 0; i < count; i++) {
        if (const char *path = static_cast<char **>(paths)[i]) events[i].path = path;
        events[i].flags = static_cast<uint32_t>(flags[i]);
        events[i].id = ids != nullptr ? static_cast<WatchEventId>(ids[i]) : 0;
    }
    (*static_cast<const EventHandler *>(info))(std::move(events));
}

void releaseContext(const void *info) {
    delete static_cast<const EventHandler *>(info);
}

class FSStream final : public WatchStream {
public:
    FSStream(FSEventStreamRef stream, dispatch_queue_t queue) : stream_(stream), queue_(queue) {}
    ~FSStream() override {
        const FSEventStreamRef stream = stream_;
        dispatch_sync(queue_, ^{
            FSEventStreamStop(stream);
            FSEventStreamInvalidate(stream);
            FSEventStreamRelease(stream);
        });
        g_liveStreams.fetch_sub(1);
    }
    void flush() override { FSEventStreamFlushAsync(stream_); }

private:
    const FSEventStreamRef stream_;
    const dispatch_queue_t queue_;
};

class FSStreams final : public WatchStreams {
public:
    FSStreams() {
        dispatch_queue_attr_t attr = dispatch_queue_attr_make_with_autorelease_frequency(
            DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM);
        attr = dispatch_queue_attr_make_with_qos_class(attr, QOS_CLASS_UTILITY, 0);
        queue_ = dispatch_queue_create("com.foobar2000.intake.watch.events", attr);
    }

    std::unique_ptr<WatchStream> start(const std::vector<std::string> &paths, WatchEventId since,
                                       double latencySeconds, EventHandler onEvents, std::string &error) override {
        CFMutableArrayRef cfPaths = CFArrayCreateMutable(kCFAllocatorDefault, (CFIndex)paths.size(),
                                                         &kCFTypeArrayCallBacks);
        for (const std::string &p : paths) {
            CFStringRef s = CFStringCreateWithFileSystemRepresentation(kCFAllocatorDefault, p.c_str());
            if (s) {
                CFArrayAppendValue(cfPaths, s);
                CFRelease(s);
            }
        }
        // The stream owns the handler and frees it with itself.
        FSEventStreamContext context = {0, new EventHandler(std::move(onEvents)), nullptr, &releaseContext, nullptr};
        FSEventStreamRef created = nullptr;
        if (CFArrayGetCount(cfPaths) > 0) {
            created = FSEventStreamCreate(kCFAllocatorDefault, &streamCallback, &context, cfPaths,
                                          static_cast<FSEventStreamEventId>(since), latencySeconds,
                                          kFSEventStreamCreateFlagFileEvents);
        }
        CFRelease(cfPaths);
        if (!created) {
            releaseContext(context.info);
            error = "could not create the FSEvents stream";
            return nullptr;
        }
        FSEventStreamSetDispatchQueue(created, queue_);
        if (!FSEventStreamStart(created)) {
            FSEventStreamInvalidate(created);
            FSEventStreamRelease(created);
            error = "could not start the FSEvents stream";
            return nullptr;
        }
        g_liveStreams.fetch_add(1);
        return std::make_unique<FSStream>(created, queue_);
    }

private:
    dispatch_queue_t queue_ = nil;
};

} // anonymous namespace

WatchHost watchHostOnMac() {
    WatchHost host;
    host.executor = jl::makeExecutor();
    host.streams = std::make_shared<FSStreams>();
    host.now = [] { return std::chrono::steady_clock::now(); };
    return host;
}

WatchEventId currentWatchEventId() {
    return static_cast<WatchEventId>(FSEventsGetCurrentEventId());
}

size_t liveWatchStreams() {
    return g_liveStreams.load();
}

} // namespace intake
