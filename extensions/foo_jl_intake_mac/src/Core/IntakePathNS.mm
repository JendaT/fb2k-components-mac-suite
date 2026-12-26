//
//  IntakePathNS.mm
//  foo_jl_intake
//

#include "IntakePathNS.h"

#import <CoreFoundation/CoreFoundation.h>

namespace intake JL_HIDDEN {

void copyUTF8(NSString *string, std::string &out) {
    out.clear();
    if (string == nil) return;
    CFStringRef cf = (__bridge CFStringRef)string;
    if (const char *fast = CFStringGetCStringPtr(cf, kCFStringEncodingUTF8)) {
        out.assign(fast);
        return;
    }
    const CFRange range = CFRangeMake(0, CFStringGetLength(cf));
    CFIndex needed = 0;
    CFStringGetBytes(cf, range, kCFStringEncodingUTF8, 0, false, nullptr, 0, &needed);
    out.resize(static_cast<size_t>(needed));
    CFIndex used = 0;
    CFStringGetBytes(cf, range, kCFStringEncodingUTF8, 0, false,
                     reinterpret_cast<UInt8 *>(out.data()), needed, &used);
    out.resize(static_cast<size_t>(used));
}

} // namespace intake

NSString *IntakeNormalizedPath(NSString *path, intake::PathStatus *status) {
    std::string raw;
    intake::copyUTF8(path, raw);
    std::string buffer;
    std::string_view out;
    const intake::PathStatus result = intake::normalizePath(raw, buffer, out, jl::path::Style::Posix);
    if (status) *status = result;
    if (result != intake::PathStatus::Ok) return nil;
    if (out.data() == raw.data() && out.size() == raw.size()) return [path copy];
    return [[NSString alloc] initWithBytes:out.data()
                                    length:out.size()
                                  encoding:NSUTF8StringEncoding];
}
