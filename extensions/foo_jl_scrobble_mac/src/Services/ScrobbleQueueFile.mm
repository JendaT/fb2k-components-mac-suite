//
//  ScrobbleQueueFile.mm
//  foo_jl_scrobble_mac
//
//  The queue of unsent plays on disk
//

#import "ScrobbleQueueFile.h"
#import "../Core/ScrobbleTrack.h"

using jl::scrobble::Track;

NSString *ScrobbleQueueFile::pathOf(NSString *name) {
    NSString *library = NSSearchPathForDirectoriesInDomains(NSLibraryDirectory, NSUserDomainMask, YES).firstObject;
    NSString *folder = [library stringByAppendingPathComponent:@"foobar2000-v2"];
    [[NSFileManager defaultManager] createDirectoryAtPath:folder
                              withIntermediateDirectories:YES
                                               attributes:nil
                                                    error:nil];
    return [folder stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"plist"]];
}

std::optional<std::vector<Track>> ScrobbleQueueFile::load() {
    NSFileManager *files = [NSFileManager defaultManager];
    if (![files fileExistsAtPath:_path]) return std::nullopt;
    @try {
        NSData *data = [NSData dataWithContentsOfFile:_path];
        if (!data) return std::nullopt;

        NSError *error = nil;
        NSSet *classes = [NSSet setWithObjects:[NSArray class], [ScrobbleTrack class], nil];
        NSArray<ScrobbleTrack *> *tracks = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error];
        if (tracks && !error) {
            std::vector<Track> result;
            for (ScrobbleTrack *track in tracks) result.push_back(track.coreTrack);
            return result;
        }
        if (error) {
            NSLog(@"[Scrobble] Cache decode error: %@ - deleting corrupted file", error.localizedDescription);
            [files removeItemAtPath:_path error:nil];
        }
    } @catch (NSException *exception) {
        NSLog(@"[Scrobble] Cache exception: %@ - deleting corrupted file", exception.reason);
        [files removeItemAtPath:_path error:nil];
    }
    return std::nullopt;
}

void ScrobbleQueueFile::save(const std::vector<Track> &pending) {
    if (pending.empty()) {
        [[NSFileManager defaultManager] removeItemAtPath:_path error:nil];
        return;
    }
    NSMutableArray<ScrobbleTrack *> *tracks = [NSMutableArray arrayWithCapacity:pending.size()];
    for (const Track &track : pending) [tracks addObject:[ScrobbleTrack trackWithCoreTrack:track]];
    @try {
        NSError *error = nil;
        NSData *data = [NSKeyedArchiver archivedDataWithRootObject:tracks requiringSecureCoding:YES error:&error];
        if (data && !error) [data writeToFile:_path atomically:YES];
    } @catch (NSException *exception) {
        // Tried again after the next change
    }
}
