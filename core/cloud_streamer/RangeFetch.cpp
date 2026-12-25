//
//  RangeFetch.mm
//  foo_jl_cloud_streamer_mac
//
//  RangeReader's requests over the network
//

#include "RangeFetch.h"
#include "Bridge.h"

namespace cloud_streamer JL_HIDDEN {

// Nothing is kept on disk, and no cookies of the shared session go along.
static NSURLSession* rangeSession() {
    static NSURLSession* session = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration* configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
        configuration.URLCache = nil;
        configuration.HTTPShouldSetCookies = NO;
        configuration.timeoutIntervalForRequest = 15;
        configuration.timeoutIntervalForResource = 30;
        session = [NSURLSession sessionWithConfiguration:configuration];
    });
    return session;
}

void fetchRange(const std::string& link, uint64_t offset, uint64_t length, RangeCompletion completion) {
    @autoreleasepool {
        NSString* text = [NSString stringWithUTF8String:link.c_str()];
        NSURL* url = text ? [NSURL URLWithString:text] : nil;
        if (!url || length == 0) {
            RangeResponse response;
            response.message = "the stream's address is not valid";
            completion(response);
            return;
        }

        NSMutableURLRequest* request = [NSMutableURLRequest requestWithURL:url];
        [request setValue:[NSString stringWithFormat:@"bytes=%llu-%llu", offset, offset + length - 1]
            forHTTPHeaderField:@"Range"];
        [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];

        [[rangeSession() dataTaskWithRequest:request
                           completionHandler:^(NSData* data, NSURLResponse* answer, NSError* error) {
            RangeResponse response;
            if (error) {
                response.message = error.localizedDescription.UTF8String ?: "the request failed";
            } else if ([answer isKindOfClass:NSHTTPURLResponse.class]) {
                NSHTTPURLResponse* http = (NSHTTPURLResponse*)answer;
                response.status = (int)http.statusCode;
                response.data = std::make_shared<const jl::Bytes>(jl::bytes(data));
                response.totalSize =
                    totalSizeFromContentRange([http valueForHTTPHeaderField:@"Content-Range"].UTF8String ?: "");
            }
            completion(response);
        }] resume];
    }
}

} // namespace cloud_streamer
