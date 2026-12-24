//
//  TidalRelated.mm
//  foo_jl_tidal_mac
//

#import "TidalRelated.h"

namespace tidal {

static const char kRadioPrefix[] = "radio:track:";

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

} // namespace tidal
