//
//  ScrobbleCache.mm
//  foo_scrobble_mac
//
//  Persistent cache implementation
//

#import "ScrobbleCache.h"
#import "../Core/ScrobbleTrack.h"
#import "../Core/CoreBridge.h"
#import "../Core/ScrobbleNotifications.h"

#include "scrobble/ScrobbleQueue.h"

@interface ScrobbleCache ()
@property (nonatomic, strong) dispatch_queue_t syncQueue;
// Serial, so an older snapshot can never be written over a newer one
@property (nonatomic, strong) dispatch_queue_t writeQueue;
@property (nonatomic, copy) NSString* cachedFilePath;
@property (nonatomic, strong, nullable) NSTimer* saveDebouncTimer;
@end

static std::vector<jl::scrobble::Track> CoreTracks(NSArray<ScrobbleTrack*>* tracks) {
    std::vector<jl::scrobble::Track> result;
    result.reserve(tracks.count);
    for (ScrobbleTrack* track in tracks) {
        result.push_back(track.coreTrack);
    }
    return result;
}

static NSArray<ScrobbleTrack*>* MacTracks(const std::vector<jl::scrobble::Track>& tracks) {
    NSMutableArray<ScrobbleTrack*>* result = [NSMutableArray arrayWithCapacity:tracks.size()];
    for (const jl::scrobble::Track& track : tracks) {
        [result addObject:[ScrobbleTrack trackWithCoreTrack:track]];
    }
    return result;
}

static jl::WallTime Now() {
    return *ScrobbleWallTime([NSDate date]);
}

@implementation ScrobbleCache {
    jl::scrobble::ScrobbleQueue _queue;  // only on syncQueue
}

/// Write the pending queue to `path`, or delete the file when it is empty.
static void WritePendingTracks(NSArray* toSave, NSString* path) {
    if (toSave.count == 0) {
        [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        return;
    }

    @try {
        NSError* error = nil;
        NSData* data = [NSKeyedArchiver archivedDataWithRootObject:toSave
                                             requiringSecureCoding:YES
                                                             error:&error];
        if (data && !error) {
            [data writeToFile:path atomically:YES];
        }
    } @catch (NSException* exception) {
        // Archive/write failure - will retry on next change
    }
}

#pragma mark - Singleton

+ (instancetype)shared {
    static ScrobbleCache* instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[ScrobbleCache alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _syncQueue = dispatch_queue_create("com.foobar2000.foo_scrobble.cache", DISPATCH_QUEUE_SERIAL);
        _writeQueue = dispatch_queue_create("com.foobar2000.foo_scrobble.cache.write", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

#pragma mark - Queue Operations

- (void)enqueueTrack:(ScrobbleTrack*)track {
    if (!track || !track.isValid) return;

    dispatch_sync(_syncQueue, ^{
        self->_queue.enqueue(track.coreTrack);
    });

    [self notifyChange];
}

- (NSArray<ScrobbleTrack*>*)dequeueTracksWithCount:(NSUInteger)count {
    __block NSArray<ScrobbleTrack*>* result = nil;

    dispatch_sync(_syncQueue, ^{
        result = MacTracks(self->_queue.dequeue(count));
    });

    return result;
}

- (void)markTracksAsSubmitted:(NSArray<ScrobbleTrack*>*)tracks {
    if (tracks.count == 0) return;

    dispatch_sync(_syncQueue, ^{
        self->_queue.markSubmitted(CoreTracks(tracks), Now());
    });

    [self notifyChange];
    [self debouncedSave];
}

- (void)requeueTracks:(NSArray<ScrobbleTrack*>*)tracks {
    if (tracks.count == 0) return;

    dispatch_sync(_syncQueue, ^{
        self->_queue.requeue(CoreTracks(tracks));
    });

    [self notifyChange];
    [self debouncedSave];
}

- (NSUInteger)pendingCount {
    __block NSUInteger count = 0;
    dispatch_sync(_syncQueue, ^{
        count = self->_queue.pending().size();
    });
    return count;
}

- (NSUInteger)inFlightCount {
    __block NSUInteger count = 0;
    dispatch_sync(_syncQueue, ^{
        count = self->_queue.inFlightCount();
    });
    return count;
}

- (NSArray<ScrobbleTrack*>*)pendingTracks {
    __block NSArray* result = nil;
    dispatch_sync(_syncQueue, ^{
        result = MacTracks(self->_queue.pending());
    });
    return result;
}

- (void)removeTracksWithSubmissionIds:(NSSet<NSString*>*)submissionIds {
    if (submissionIds.count == 0) return;

    dispatch_sync(_syncQueue, ^{
        const std::vector<std::string> ids = jl::strs(submissionIds.allObjects);
        self->_queue.remove({ids.begin(), ids.end()});
    });

    [self notifyChange];
    [self debouncedSave];
}

#pragma mark - Duplicate Detection

- (BOOL)isDuplicateTrack:(ScrobbleTrack*)track {
    if (!track || !track.artist || !track.title) return NO;

    __block BOOL isDuplicate = NO;

    dispatch_sync(_syncQueue, ^{
        isDuplicate = self->_queue.isDuplicate(track.coreTrack, Now());
    });

    return isDuplicate;
}

#pragma mark - Persistence

- (NSString*)cacheFilePath {
    if (_cachedFilePath) return _cachedFilePath;

    NSArray* paths = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES);
    NSString* libraryDir = paths.firstObject;
    NSString* fb2kDir = [libraryDir stringByAppendingPathComponent:@"foobar2000-v2"];

    [[NSFileManager defaultManager] createDirectoryAtPath:fb2kDir
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];

    _cachedFilePath = [fb2kDir stringByAppendingPathComponent:@"scrobble_cache.plist"];
    return _cachedFilePath;
}

- (void)loadFromDisk {
    dispatch_sync(_syncQueue, ^{
        NSString* path = [self cacheFilePath];

        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            return;
        }

        @try {
            NSData* data = [NSData dataWithContentsOfFile:path];
            if (!data) return;

            NSError* error = nil;
            NSSet* classes = [NSSet setWithObjects:[NSArray class], [ScrobbleTrack class], nil];
            NSArray* tracks = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes
                                                                  fromData:data
                                                                     error:&error];
            if (tracks && !error) {
                self->_queue.replacePending(CoreTracks(tracks));
            } else if (error) {
                NSLog(@"[Scrobble] Cache decode error: %@ - deleting corrupted file", error.localizedDescription);
                [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
            }
        } @catch (NSException* exception) {
            NSLog(@"[Scrobble] Cache exception: %@ - deleting corrupted file", exception.reason);
            [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
        }
    });
}

- (void)debouncedSave {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.saveDebouncTimer invalidate];
        self.saveDebouncTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                                target:self
                                                              selector:@selector(saveToDisk)
                                                              userInfo:nil
                                                               repeats:NO];
    });
}

- (void)saveToDisk {
    // Snapshot and write without blocking main thread. The write is queued
    // from inside the snapshot block, so writes run in snapshot order.
    dispatch_async(_syncQueue, ^{
        NSArray* toSave = MacTracks(self->_queue.pending());
        NSString* path = [self cacheFilePath];

        dispatch_async(self.writeQueue, ^{
            WritePendingTracks(toSave, path);
        });
    });
}

- (void)saveToDiskNow {
    __block NSArray* toSave = nil;
    __block NSString* path = nil;
    dispatch_sync(_syncQueue, ^{
        toSave = MacTracks(self->_queue.pending());
        path = [self cacheFilePath];
    });

    // Behind any write already queued, which holds an older snapshot
    dispatch_sync(_writeQueue, ^{
        WritePendingTracks(toSave, path);
    });
}

#pragma mark - Notifications

- (void)notifyChange {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:ScrobbleCacheDidChangeNotification
                                                            object:self];
    });
}

@end
