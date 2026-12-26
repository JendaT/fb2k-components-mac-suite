//
//  ScrobbleTrack.mm
//  foo_scrobble_mac
//
//  Track model for scrobbling
//

#import "ScrobbleTrack.h"

#include "Bridge.h"

@implementation ScrobbleTrack

- (instancetype)init {
    self = [super init];
    if (self) {
        const jl::scrobble::Track fresh = jl::scrobble::makeTrack("", "", 0, *jl::wallTime([NSDate date]));
        _submissionId = jl::ns(fresh.submissionId);
        _status = ScrobbleTrackStatusQueued;
        _retryCount = 0;
        _timestamp = fresh.timestamp;
    }
    return self;
}

- (instancetype)initWithArtist:(NSString *)artist
                         title:(NSString *)title
                      duration:(NSInteger)duration {
    self = [self init];
    if (self) {
        _artist = [artist copy];
        _title = [title copy];
        _duration = duration;
    }
    return self;
}

#pragma mark - Core

+ (instancetype)trackWithCoreTrack:(const jl::scrobble::Track &)track {
    ScrobbleTrack *result = [[ScrobbleTrack alloc] init];
    result.artist = jl::ns(track.artist);
    result.title = jl::ns(track.title);
    result.album = track.album ? jl::ns(*track.album) : nil;
    result.albumArtist = track.albumArtist ? jl::ns(*track.albumArtist) : nil;
    result.trackNumber = track.trackNumber;
    result.mbTrackId = track.musicBrainzId ? jl::ns(*track.musicBrainzId) : nil;
    result.duration = track.duration;
    result.timestamp = track.timestamp;
    result.queuedTime = track.queuedTime;
    result.submissionId = jl::ns(track.submissionId);
    result.status = static_cast<ScrobbleTrackStatus>(track.status);
    result.retryCount = track.retryCount;
    result.lastError = track.lastError ? jl::ns(*track.lastError) : nil;
    return result;
}

- (jl::scrobble::Track)coreTrack {
    jl::scrobble::Track track;
    track.artist = jl::str(_artist);
    track.title = jl::str(_title);
    track.album = jl::optStr(_album);
    track.albumArtist = jl::optStr(_albumArtist);
    track.trackNumber = _trackNumber;
    track.musicBrainzId = jl::optStr(_mbTrackId);
    track.duration = _duration;
    track.timestamp = _timestamp;
    track.queuedTime = _queuedTime;
    track.submissionId = jl::str(_submissionId);
    track.status = static_cast<jl::scrobble::Track::Status>(_status);
    track.retryCount = _retryCount;
    track.lastError = jl::optStr(_lastError);
    return track;
}

- (BOOL)isValid {
    return self.coreTrack.isValid(static_cast<int64_t>([[NSDate date] timeIntervalSince1970]));
}

- (NSString *)deduplicationKey {
    return jl::ns(self.coreTrack.deduplicationKey());
}

- (NSString *)displayDescription {
    return jl::ns(self.coreTrack.displayText());
}

#pragma mark - NSSecureCoding

+ (BOOL)supportsSecureCoding {
    return YES;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_artist forKey:@"artist"];
    [coder encodeObject:_title forKey:@"title"];
    [coder encodeObject:_album forKey:@"album"];
    [coder encodeObject:_albumArtist forKey:@"albumArtist"];
    [coder encodeInteger:_trackNumber forKey:@"trackNumber"];
    [coder encodeObject:_mbTrackId forKey:@"mbTrackId"];
    [coder encodeInteger:_duration forKey:@"duration"];
    [coder encodeInt64:_timestamp forKey:@"timestamp"];
    [coder encodeInt64:_queuedTime forKey:@"queuedTime"];
    [coder encodeObject:_submissionId forKey:@"submissionId"];
    [coder encodeInteger:_status forKey:@"status"];
    [coder encodeInteger:_retryCount forKey:@"retryCount"];
    [coder encodeObject:_lastError forKey:@"lastError"];
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super init];
    if (self) {
        _artist = [coder decodeObjectOfClass:[NSString class] forKey:@"artist"];
        _title = [coder decodeObjectOfClass:[NSString class] forKey:@"title"];
        _album = [coder decodeObjectOfClass:[NSString class] forKey:@"album"];
        _albumArtist = [coder decodeObjectOfClass:[NSString class] forKey:@"albumArtist"];
        _trackNumber = [coder decodeIntegerForKey:@"trackNumber"];
        _mbTrackId = [coder decodeObjectOfClass:[NSString class] forKey:@"mbTrackId"];
        _duration = [coder decodeIntegerForKey:@"duration"];
        _timestamp = [coder decodeInt64ForKey:@"timestamp"];
        _queuedTime = [coder decodeInt64ForKey:@"queuedTime"];
        _submissionId = [coder decodeObjectOfClass:[NSString class] forKey:@"submissionId"];
        _status = (ScrobbleTrackStatus)[coder decodeIntegerForKey:@"status"];
        _retryCount = [coder decodeIntegerForKey:@"retryCount"];
        _lastError = [coder decodeObjectOfClass:[NSString class] forKey:@"lastError"];

        if (!_submissionId) {
            _submissionId = [[NSUUID UUID] UUIDString];
        }
    }
    return self;
}

#pragma mark - NSCopying

- (id)copyWithZone:(NSZone *)zone {
    ScrobbleTrack *copy = [[ScrobbleTrack allocWithZone:zone] init];
    copy.artist = _artist;
    copy.title = _title;
    copy.album = _album;
    copy.albumArtist = _albumArtist;
    copy.trackNumber = _trackNumber;
    copy.mbTrackId = _mbTrackId;
    copy.duration = _duration;
    copy.timestamp = _timestamp;
    copy.queuedTime = _queuedTime;
    copy.submissionId = _submissionId;
    copy.status = _status;
    copy.retryCount = _retryCount;
    copy.lastError = _lastError;
    return copy;
}

#pragma mark - Description

- (NSString *)description {
    return [NSString stringWithFormat:@"<ScrobbleTrack: %@ (%@)>",
            [self displayDescription],
            _status == ScrobbleTrackStatusQueued ? @"queued" :
            _status == ScrobbleTrackStatusInFlight ? @"in-flight" :
            _status == ScrobbleTrackStatusSubmitted ? @"submitted" : @"failed"];
}

@end
