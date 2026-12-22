//
//  CloudRowMapper.mm
//  foo_jl_cloud_streamer_mac
//
//  CloudTrack -> the source policy's row input
//

#import "CloudRowMapper.h"
#import "CloudTrack.h"

namespace cloud_streamer {

static std::string toStd(NSString* s) {
    const char* utf8 = s.UTF8String;
    return utf8 ? std::string(utf8) : std::string();
}

CloudRowInput rowInputFor(CloudTrack* track) {
    CloudRowInput in;
    if (!track) return in;
    in.trackId = toStd(track.trackId);
    in.title = toStd(track.title);
    in.artist = toStd(track.artist);
    in.webURL = toStd(track.webURL);
    in.internalURL = toStd(track.internalURL);
    in.thumbnailURL = toStd(track.thumbnailURL);
    in.duration = track.duration;
    return in;
}

} // namespace cloud_streamer
