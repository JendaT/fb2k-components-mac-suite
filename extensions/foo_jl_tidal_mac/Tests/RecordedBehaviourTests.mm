//
//  RecordedBehaviourTests.mm
//  foo_jl_tidal_mac
//
//  Calls the code with the inputs in core/tidal/tests/fixtures/*.tsv and
//  compares with the results recorded there, among them results that are
//  defects. JL_RECORD=1 writes the results instead: only for a change of
//  behaviour that is wanted.
//

#import <Foundation/Foundation.h>
#import "../src/API/RateLimiter.h"
#import "../src/Core/BrowserLogic.h"
#import "../src/Core/DashCachePolicy.h"
#import "../src/Core/DownloadLink.h"
#import "../src/Core/HTTPResponsePolicy.h"
#import "../src/Core/LibraryLayout.h"
#import "../src/Core/PaginationPolicy.h"
#import "../src/Core/PKCEAuth.h"
#import "../src/Core/StreamResolutionPolicy.h"
#import "../src/Core/TidalModels.h"
#import "../src/Core/TrackMatcher.h"
#import "../src/Core/URLUtils.h"
#include "TestHarness.h"
#include "tidal/tests/Recorded.h"
#include <csignal>
#include <functional>
#include <map>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

using jl::tidal::recorded::Call;
using jl::tidal::recorded::Value;
using Args = std::vector<Value>;
namespace recorded = jl::tidal::recorded;

#pragma mark - Values

static NSString *ns(const Value &v) {
    if (!v) return nil;
    return [[NSString alloc] initWithBytes:v->data() length:v->size() encoding:NSUTF8StringEncoding];
}

static Value value(NSString *s) {
    if (!s) return std::nullopt;
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (!d) return "(not UTF-8)";
    return std::string((const char *)d.bytes, d.length);
}

static NSArray<NSString *> *list(const Value &v) {
    if (!v) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (const std::string &item : recorded::items(v)) [out addObject:ns(item)];
    return out;
}

static Value value(NSArray<NSString *> *a) {
    if (!a) return std::nullopt;
    std::vector<std::string> out;
    for (NSString *s in a) out.push_back(*value(s));
    return recorded::listed(out);
}

static Value number(double v) { return value([NSString stringWithFormat:@"%.17g", v]); }
static Value yesNo(BOOL v) { return v ? "yes" : "no"; }
static NSInteger integer(const Value &v) { return v ? (NSInteger)std::stoll(*v) : 0; }

static Value seconds(NSDate *date) {
    if (!date) return std::nullopt;
    return number(date.timeIntervalSince1970);
}

static std::string bytes(const Value &v) { return v.value_or(""); }

static Value parsed(const std::optional<tidal::TidalURL> &url) {
    if (!url) return std::nullopt;
    static const char *const types[] = {"unknown", "track", "album", "playlist", "artist"};
    std::string quality = url->quality ? *value(JLTidalQualityToString(*url->quality)) : "";
    return recorded::listed({types[(int)url->type], url->id, quality});
}

#pragma mark - Models

static id json(const std::string &text) {
    NSString *wrapped = [NSString stringWithFormat:@"{\"v\":%s}", text.c_str()];
    NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[wrapped dataUsingEncoding:NSUTF8StringEncoding]
                                                      options:0 error:nil];
    return d[@"v"];
}

static JLTidalTrack *track(NSDictionary *fields) {
    NSMutableDictionary *d = [@{@"id": @1} mutableCopy];
    [d addEntriesFromDictionary:fields];
    return [[JLTidalTrack alloc] initWithDictionary:d];
}

static NSDate *albumDate(NSString *text) {
    return [[JLTidalAlbum alloc] initWithDictionary:@{@"id": @1, @"releaseDate": text ?: (id)[NSNull null]}].releaseDate;
}

#pragma mark - Calls

static JLTidalHTTPDecision *respond(const Args &a) {
    return [JLTidalHTTPResponsePolicy decisionForStatusCode:integer(a[0]) retryAfterHeader:nil
                                                  subStatus:integer(a[1]) userMessage:ns(a[2]) isRetry:integer(a[3]) != 0];
}

static Value resolved(JLTidalResolveDecision *d) {
    return value([NSString stringWithFormat:@"%ld %ld %ld %@", (long)d.action, (long)d.nextQuality, (long)d.failureCode,
                                            d.failureMessage ?: @"-"]);
}

static const std::map<std::string, std::function<Value(const Args &)>> &functions() {
    static const std::map<std::string, std::function<Value(const Args &)>> table = {
        // Links
        {"parseUrl", [](const Args &a) { return parsed(tidal::parseURL(bytes(a[0]))); }},
        {"isTidalUrl", [](const Args &a) { return yesNo(tidal::isTidalURL(bytes(a[0]).c_str())); }},
        {"isPlayable", [](const Args &a) { return yesNo(tidal::isPlayableTidalTrackURL(bytes(a[0]).c_str())); }},
        {"pastedLink", [](const Args &a) -> Value {
             JLTidalPastedLink *link = [JLTidalBrowserLogic pastedLinkForQuery:ns(a[0])];
             if (!link) return std::nullopt;
             return value([NSString stringWithFormat:@"%ld %@ %@", (long)link.kind, link.trackID ?: @"-", link.albumID ?: @"-"]);
         }},
        {"saveKey", [](const Args &a) { return value([JLTidalDownloadLink saveKeyForPath:ns(a[0])]); }},
        {"trackIdFor", [](const Args &a) { return value([JLTidalDownloadLink trackIDForPath:ns(a[0]) tagValue:ns(a[1])]); }},
        {"shareUrls", [](const Args &a) -> Value { return recorded::listed(tidal::trackShareURLsForPaths(recorded::items(a[0]))); }},
        {"trackUrl", [](const Args &a) -> Value {
             return a[1] ? tidal::makeTrackURL(bytes(a[0]), (JLTidalQuality)integer(a[1])) : tidal::makeTrackURL(bytes(a[0]));
         }},
        // Browser sign-in
        {"pastedCode", [](const Args &a) {
             NSDate *now = [NSDate dateWithTimeIntervalSinceReferenceDate:800000000];
             JLTidalPKCEState *state = nil;
             if (a[1]) {
                 state = [[JLTidalPKCEState alloc] initWithCodeVerifier:@"v" clientUniqueKey:@"k"
                                                              createdAt:[now dateByAddingTimeInterval:-std::stod(*a[1])]];
             }
             NSString *code = nil;
             NSInteger status = [JLTidalPKCEAuth parsePastedText:ns(a[0]) pendingState:state now:now code:&code];
             return value([NSString stringWithFormat:@"%ld %@", (long)status, code ?: @"-"]);
         }},
        {"authorizeUrl", [](const Args &a) {
             JLTidalPKCEState *state = [[JLTidalPKCEState alloc] initWithCodeVerifier:ns(a[0]) clientUniqueKey:ns(a[1])
                                                                            createdAt:[NSDate date]];
             return value([JLTidalPKCEAuth authorizeURLForState:state].absoluteString);
         }},
        {"challenge", [](const Args &a) { return value([JLTidalPKCEAuth codeChallengeForVerifier:ns(a[0])]); }},
        {"base64Url", [](const Args &a) {
             return value([JLTidalPKCEAuth base64URLEncode:[ns(a[0]) dataUsingEncoding:NSUTF8StringEncoding]]);
         }},
        // The client's own credentials are left out: they are in one place, TidalConstants.
        {"refreshFields", [](const Args &a) {
             const JLTidalClientKind kind = (JLTidalClientKind)integer(a[1]);
             NSMutableArray *fields = [[JLTidalPKCEAuth refreshFormFieldsForRefreshToken:ns(a[0]) clientKind:kind] mutableCopy];
             for (NSUInteger i = 1; i < fields.count; i += 2) {
                 if ([fields[i] isEqual:JLTidalClientIDForKind(kind)]) fields[i] = @"(id)";
                 if ([fields[i] isEqual:JLTidalClientSecretForKind(kind)]) fields[i] = @"(secret)";
             }
             return value(fields);
         }},
        {"exchangeFields", [](const Args &a) {
             JLTidalPKCEState *state = [[JLTidalPKCEState alloc] initWithCodeVerifier:ns(a[1]) clientUniqueKey:ns(a[2])
                                                                            createdAt:[NSDate date]];
             NSMutableArray *fields = [[JLTidalPKCEAuth exchangeFormFieldsForCode:ns(a[0]) state:state] mutableCopy];
             for (NSUInteger i = 1; i < fields.count; i += 2) {
                 if ([fields[i] isEqual:kTidalPKCEClientID]) fields[i] = @"(id)";
             }
             return value(fields);
         }},
        // Folding and matching
        {"artistNames", [](const Args &a) { return value([JLTidalTrackMatcher artistNamesFromTagValues:list(a[0])]); }},
        {"searchQuery", [](const Args &a) { return value([JLTidalTrackMatcher searchQueryForArtist:ns(a[0]) title:ns(a[1])]); }},
        {"isrc", [](const Args &a) { return value([JLTidalTrackMatcher normalizedISRC:ns(a[0])]); }},
        {"cacheKey", [](const Args &a) {
             return value([JLTidalTrackMatcher cacheKeyForTrackID:ns(a[0]) isrc:ns(a[1]) artists:list(a[2]) title:ns(a[3])
                                                           length:std::stod(bytes(a[4]))]);
         }},
        {"sameTitle", [](const Args &a) {
             JLTidalTrack *candidate = track(@{@"title": ns(a[1]), @"version": ns(a[2]) ?: (id)[NSNull null],
                                               @"duration": @200, @"artist": @{@"name": @"Example"}});
             return yesNo([JLTidalTrackMatcher bestMatchIn:@[candidate] artists:@[@"example"] title:ns(a[0]) length:200] != nil);
         }},
        {"keyName", [](const Args &a) { return value([JLTidalTrackMatcher keyNameForKey:ns(a[0]) scale:ns(a[1])]); }},
        {"displayTitle", [](const Args &a) {
             return value(track(@{@"title": ns(a[0]), @"version": ns(a[1]) ?: (id)[NSNull null]}).displayTitle);
         }},
        {"genreKey", [](const Args &a) -> Value {
             JLTidalSaveAlbum *album = [JLTidalLibraryLayout saveAlbumForTrackAlbumID:@"1" trackAlbumTitle:nil trackTitle:nil
                                                                         lookupArtist:ns(a[0]) lookupTitle:ns(a[1])
                                                                    lookupReleaseDate:nil];
             return album ? value([JLTidalLibraryLayout genreKeyForSaveAlbum:album]) : std::nullopt;
         }},
        // Names
        {"sanitize", [](const Args &a) { return value([JLTidalLibraryLayout sanitizeComponent:ns(a[0])]); }},
        {"trackFile", [](const Args &a) {
             return value([JLTidalLibraryLayout trackFileNameForNumber:integer(a[0]) discNumber:integer(a[1]) title:ns(a[2])
                                                             extension:ns(a[3])]);
         }},
        {"flatFile", [](const Args &a) {
             return value([JLTidalLibraryLayout flatFileNameForArtist:ns(a[0]) title:ns(a[1]) position:(NSUInteger)integer(a[2])
                                                                width:(NSUInteger)integer(a[3]) extension:ns(a[4])]);
         }},
        {"flatWidth", [](const Args &a) { return number([JLTidalLibraryLayout flatPositionWidthForCount:(NSUInteger)integer(a[0])]); }},
        {"partFile", [](const Args &a) { return value([JLTidalLibraryLayout partFileNameForFileName:ns(a[0])]); }},
        {"albumFolder", [](const Args &a) {
             return value([JLTidalLibraryLayout albumFolderNameForArtist:ns(a[0]) year:ns(a[1]) albumTitle:ns(a[2])
                                                           isCompilation:integer(a[3]) != 0]);
         }},
        {"albumPath", [](const Args &a) {
             return value([JLTidalLibraryLayout albumPathForArtist:ns(a[0]) year:ns(a[1]) albumTitle:ns(a[2])
                                                     isCompilation:integer(a[3]) != 0 artistFolder:ns(a[4])]);
         }},
        {"artistFolder", [](const Args &a) { return value([JLTidalLibraryLayout artistFolderInListing:list(a[1]) artist:ns(a[0])]); }},
        // Dates
        {"albumDate", [](const Args &a) { return seconds(albumDate(ns(a[0]))); }},
        {"trackDate", [](const Args &a) { return seconds(track(@{@"releaseDate": ns(a[0]) ?: (id)[NSNull null]}).releaseDate); }},
        {"albumYear", [](const Args &a) { return value([JLTidalLibraryLayout yearStringFromDate:albumDate(ns(a[0]))]); }},
        {"updatedDate", [](const Args &a) {
             return seconds([[JLTidalPlaylist alloc] initWithDictionary:@{@"uuid": @"u", @"lastUpdated": ns(a[0])}].lastUpdated);
         }},
        {"trackDateFrom", [](const Args &a) {
             NSMutableDictionary *d = [@{@"album": @{@"releaseDate": json(*a[0])}} mutableCopy];
             if (a[1]) d[@"releaseDate"] = json(*a[1]);
             if (a[2]) d[@"streamStartDate"] = json(*a[2]);
             return seconds(track(d).releaseDate);
         }},
        // Numbers
        {"jsonId", [](const Args &a) -> Value {
             id v = json(*a[0]);
             if (!v) return "(not JSON)";
             return value([[JLTidalArtist alloc] initWithDictionary:@{@"id": v}].artistID);
         }},
        {"jsonCount", [](const Args &a) -> Value {
             id v = json(*a[0]);
             if (!v) return "(not JSON)";
             return value(@([[JLTidalAlbum alloc] initWithDictionary:@{@"id": @1, @"numberOfTracks": v}].numberOfTracks).stringValue);
         }},
        // Order
        {"collections", [](const Args &a) { return value([JLTidalLibraryLayout collectionNamesFromListing:list(a[0])]); }},
        {"metadataOrder", [](const Args &a) {
             NSMutableDictionary *d = [NSMutableDictionary dictionary];
             for (NSString *key in list(a[0])) d[key] = @"v";
             NSMutableArray *keys = [NSMutableArray array];
             for (NSString *s in [JLTidalLibraryLayout ffmpegArgumentsForInput:@"i" output:@"o" metadata:d]) {
                 if ([s hasSuffix:@"=v"]) [keys addObject:[s substringToIndex:s.length - 2]];
             }
             return value(keys);
         }},
        {"ffmpegArguments", [](const Args &a) {
             return value([JLTidalLibraryLayout ffmpegArgumentsForInput:ns(a[0]) output:ns(a[1]) metadata:@{@"key": ns(a[2])}]);
         }},
        // Answers, retries, paging, stream choice
        {"retryAfter", [](const Args &a) {
             return number([JLTidalHTTPResponsePolicy decisionForStatusCode:429 retryAfterHeader:ns(a[0]) isRetry:NO].retryAfterSeconds);
         }},
        {"retryDelay", [](const Args &a) {
             return number([JLTidalHTTPResponsePolicy retryDelayForAttempt:integer(a[0]) retryAfterSeconds:std::stod(*a[1])]);
         }},
        {"response", [](const Args &a) {
             JLTidalHTTPDecision *d = respond(a);
             return value([NSString stringWithFormat:@"%ld %ld %@", (long)d.action, (long)d.errorCode, d.message ?: @"-"]);
         }},
        {"retries", [](const Args &a) {
             return yesNo([JLTidalHTTPResponsePolicy shouldRetryMethod:ns(a[0]) attempt:integer(a[1])
                                                       transportFailed:integer(a[2]) != 0 statusCode:integer(a[3])]);
         }},
        {"backoffs", [](const Args &a) -> Value {
             JLTidalRateLimiter *limiter = [[JLTidalRateLimiter alloc] init];
             std::vector<std::string> delays;
             for (NSInteger i = 0; i < integer(a[0]); i++) delays.push_back(*number([limiter recordRateLimitHit]));
             return recorded::listed(delays);
         }},
        {"segmentUrls", [](const Args &a) { return value([JLTidalDashCachePolicy segmentURLsForTemplate:ns(a[0]) count:integer(a[1])]); }},
        {"evictions", [](const Args &a) {
             NSMutableArray *order = [NSMutableArray array];
             NSMutableDictionary *sizes = [NSMutableDictionary dictionary];
             for (const std::string &size : recorded::items(a[0])) {
                 NSString *key = @(order.count).stringValue;
                 [order addObject:key];
                 sizes[key] = @(std::stoll(size));
             }
             return number([JLTidalDashCachePolicy evictionKeysForOrder:order sizes:sizes capBytes:integer(a[1])].count);
         }},
        {"lowerQuality", [](const Args &a) { return number([JLTidalStreamResolutionPolicy nextLowerQuality:(JLTidalQuality)integer(a[0])]); }},
        {"afterError", [](const Args &a) {
             NSError *error = [NSError errorWithDomain:@"any" code:integer(a[0]) userInfo:nil];
             return resolved([JLTidalStreamResolutionPolicy decisionForError:error atQuality:(JLTidalQuality)integer(a[1])]);
         }},
        {"afterPlayback", [](const Args &a) {
             return resolved([JLTidalStreamResolutionPolicy
                 decisionForPlaybackWithDirectURL:integer(a[0]) != 0 dashSegmentCount:integer(a[1]) dashMediaTemplate:ns(a[2])
                 dashEnabled:integer(a[3]) != 0 drmProtected:integer(a[4]) != 0 previewOnly:integer(a[5]) != 0
                 previewReason:ns(a[6]) quality:(JLTidalQuality)integer(a[7])]);
         }},
        {"nextPage", [](const Args &a) {
             return number([JLTidalPaginationPolicy actionAfterPageCount:integer(a[0]) accumulated:integer(a[1]) total:integer(a[2])
                                                                   limit:integer(a[3]) ceiling:integer(a[4])]);
         }},
        {"nextPageNoTotal", [](const Args &a) {
             return number([JLTidalPaginationPolicy actionAfterPageCount:integer(a[0]) accumulated:integer(a[1])
                                                                   limit:integer(a[2]) ceiling:integer(a[3])]);
         }},
    };
    return table;
}

static std::string resultOf(const Call &call) {
    const auto f = functions().find(call.function);
    if (f == functions().end()) return "(no such function)";
    @try {
        return recorded::escaped(f->second(call.args));
    } @catch (NSException *e) {
        return "(raises " + *value(e.name) + ")";
    }
}

#pragma mark - Files

static std::string fixture(const char *name) { return std::string(JL_FIXTURES "/") + name + ".tsv"; }

static void record(const char *name) {
    std::ifstream in(fixture(name), std::ios::binary);
    std::string line, text;
    for (const Call &call : recorded::read(fixture(name))) {
        while (std::getline(in, line) && line[0] == '#') text += line + "\n";
        text += line.substr(0, line.rfind("\t=\t") + 3) + resultOf(call) + "\n";
    }
    in.close();
    std::ofstream(fixture(name), std::ios::binary) << text;
}

static void compare(const char *name, size_t calls) {
    const std::vector<Call> all = recorded::read(fixture(name));
    CHECK_EQ(all.size(), calls, "%s.tsv has %zu calls", name, all.size());
    for (const Call &call : all) {
        const std::string got = resultOf(call);
        CHECK(got == call.result, "%s.tsv:%d %s: got %s, recorded %s", name, call.line, call.function.c_str(), got.c_str(),
              call.result.c_str());
    }
}

#pragma mark - The link that hangs

extern char **environ;

// NSURL has no path for a web link with a malformed escape, and parseURL then
// counts down from zero. In a program of its own, which an alarm ends.
static void testMalformedWebLinkHangs(const char *program) {
    char *const arguments[] = {(char *)program, (char *)"--malformed-web-link", nullptr};
    pid_t child = 0;
    if (posix_spawn(&child, program, nullptr, nullptr, arguments, environ) != 0) {
        CHECK(false, "the program starts itself");
        return;
    }
    int status = 0;
    waitpid(child, &status, 0);
    CHECK(WIFSIGNALED(status) && WTERMSIG(status) == SIGALRM, "a web link with %%FF never comes back (status %d)", status);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && strcmp(argv[1], "--malformed-web-link") == 0) {
            alarm(1);
            return tidal::parseURL("https://tidal.com/browse/track/%FF").has_value() ? 1 : 0;
        }
        // The order of collection names is the user's language's.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"AppleLocale": @"en_US", @"AppleLanguages": @[@"en"]}
                                                       forName:NSArgumentDomain];
        const std::vector<std::pair<const char *, size_t>> files = {
            {"urls", 666}, {"signin", 92}, {"text", 347}, {"names", 141}, {"dates", 203}, {"numbers", 55}, {"order", 13}, {"http", 527},
        };
        for (const auto &[name, calls] : files) {
            if (getenv("JL_RECORD")) record(name);
            compare(name, calls);
        }
        testMalformedWebLinkHangs(argv[0]);
    }
    return testHarnessFinish("RecordedBehaviour");
}
