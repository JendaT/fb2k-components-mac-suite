//
//  TidalRelated.mm
//  foo_jl_tidal_mac
//

#import "TidalRelated.h"
#include "tidal/URLUtils.h"

namespace tidal {

static const char kRadioPrefix[] = "radio:track:";
static const char kOfTrackPrefix[] = "of-track:";

// The digits after `prefix`; nil when either is missing.
static NSString *numericIDAfter(const char *prefix, NSString *identifier) {
    NSString *start = @(prefix);
    if (![identifier hasPrefix:start]) return nil;
    NSString *rest = [identifier substringFromIndex:start.length];
    return isNumericID(rest) ? rest : nil;
}

bool isNumericID(NSString *identifier) {
    if (identifier.length == 0) return false;
    for (NSUInteger i = 0; i < identifier.length; ++i) {
        const unichar c = [identifier characterAtIndex:i];
        if (c < '0' || c > '9') return false;
    }
    return true;
}

std::string radioID(const std::string &trackID) {
    return kRadioPrefix + trackID;
}

NSString *trackIDOfRadioID(NSString *identifier) {
    return numericIDAfter(kRadioPrefix, identifier);
}

std::string ofTrackID(const std::string &trackID) {
    return kOfTrackPrefix + trackID;
}

bool isOfTrackID(NSString *identifier) {
    return [identifier hasPrefix:@(kOfTrackPrefix)];
}

NSString *trackIDOfOfTrackID(NSString *identifier) {
    return numericIDAfter(kOfTrackPrefix, identifier);
}

std::optional<RelatedRef> relatedRef(ts_relation relation, const std::string &location,
                                     const std::function<JLTidalTrack *(NSString *trackID)> &knownTrack) {
    // parseUrl takes tidal.com links too; those are no track of this source.
    if (location.compare(0, 8, "tidal://") != 0) return std::nullopt;
    const auto parsed = parseUrl(location);
    if (!parsed || parsed->type != ContentType::Track) return std::nullopt;

    RelatedRef ref;
    if (relation == ts_relation_radio) {
        ref.kind = ts_kind_mix;
        ref.id = radioID(parsed->id);
        return ref;
    }
    if (relation != ts_relation_album && relation != ts_relation_artist) return std::nullopt;

    const bool album = relation == ts_relation_album;
    JLTidalTrack *track = knownTrack(@(parsed->id.c_str()));
    NSString *relatedID = album ? track.albumID : track.artistID;
    ref.kind = album ? ts_kind_album : ts_kind_artist;
    ref.id = isNumericID(relatedID) ? std::string(relatedID.UTF8String) : ofTrackID(parsed->id);
    return ref;
}

} // namespace tidal
