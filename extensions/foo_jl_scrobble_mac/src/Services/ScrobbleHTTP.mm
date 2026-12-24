//
//  ScrobbleHTTP.mm
//  foo_jl_scrobble_mac
//

#import "ScrobbleHTTP.h"

@interface ScrobbleHTTPDelegate : NSObject <NSURLSessionTaskDelegate>
@end

@implementation ScrobbleHTTPDelegate
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
willPerformHTTPRedirection:(NSHTTPURLResponse *)response
        newRequest:(NSURLRequest *)request
 completionHandler:(void (^)(NSURLRequest *))completionHandler {
    completionHandler(nil);
}
@end

NSURLSession *ScrobbleSessionWithoutRedirects(NSURLSessionConfiguration *config) {
    return [NSURLSession sessionWithConfiguration:config
                                         delegate:[[ScrobbleHTTPDelegate alloc] init]
                                    delegateQueue:nil];
}

NSString *ScrobbleRedirectMessage(NSInteger status, NSDictionary *headers) {
    if (status < 300 || status > 399) return nil;
    return [NSString stringWithFormat:@"The server redirects to %@. Reconnect with that address.",
            headers[@"Location"] ?: @"another address"];
}

static NSURLSession *Session(void) {
    static NSURLSession *session;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        config.timeoutIntervalForRequest = 30;
        config.timeoutIntervalForResource = 60;
        session = ScrobbleSessionWithoutRedirects(config);
    });
    return session;
}

void ScrobbleHTTPSend(NSString *url, NSString *authorization, NSDictionary *json,
                      ScrobbleHTTPCompletion completion) {
    NSURL *target = [NSURL URLWithString:url];
    NSData *body = nil;
    if (json) body = [NSJSONSerialization dataWithJSONObject:json options:0 error:nil];
    if (!target || (json && !body)) {
        NSError *error = [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorBadURL userInfo:nil];
        dispatch_async(dispatch_get_main_queue(), ^{ completion(0, nil, nil, error); });
        return;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:target];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"foo_jl_scrobble/1.0" forHTTPHeaderField:@"User-Agent"];
    if (authorization) [request setValue:authorization forHTTPHeaderField:@"Authorization"];
    if (body) {
        request.HTTPMethod = @"POST";
        request.HTTPBody = body;
        [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    }

    [[Session() dataTaskWithRequest:request
                  completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSHTTPURLResponse *http = [response isKindOfClass:[NSHTTPURLResponse class]]
            ? (NSHTTPURLResponse *)response : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(error ? 0 : http.statusCode, data, http.allHeaderFields, error);
        });
    }] resume];
}
