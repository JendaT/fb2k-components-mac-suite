//
//  RecordedBehaviourTests.mm
//  foo_jl_tidal_mac
//
//  The calls of core/tidal/tests/fixtures that need Foundation, compared with
//  the results recorded there, among them results that are defects.
//

#import "../src/Core/TidalConvert.h"
#import "../src/Core/TidalModels.h"
#include "TestHarness.h"
#include "tidal/LibraryLayout.h"
#include "tidal/tests/Recorded.h"
#include <functional>
#include <map>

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

static Value number(double v) { return value([NSString stringWithFormat:@"%.17g", v]); }

static Value seconds(NSDate *date) {
    if (!date) return std::nullopt;
    return number(date.timeIntervalSince1970);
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

#pragma mark - Calls

static const std::map<std::string, std::function<Value(const Args &)>> &functions() {
    static const std::map<std::string, std::function<Value(const Args &)>> table = {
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
        {"collections", [](const Args &a) -> Value {
             return recorded::listed(tidal::collectionNames(recorded::items(a[0]), tidal::comesBefore));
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

static void compare(const char *name, size_t calls) {
    const std::vector<Call> all = recorded::read(fixture(name));
    CHECK_EQ(all.size(), calls, "%s.tsv has %zu calls", name, all.size());
    for (const Call &call : all) {
        if (!functions().contains(call.function)) continue;  // core's own test has it
        const std::string got = resultOf(call);
        CHECK(got == call.result, "%s.tsv:%d %s: got %s, recorded %s", name, call.line, call.function.c_str(), got.c_str(),
              call.result.c_str());
    }
}

int main(void) {
    @autoreleasepool {
        // The order of collection names is the user's language's.
        [NSUserDefaults.standardUserDefaults setVolatileDomain:@{@"AppleLocale": @"en_US", @"AppleLanguages": @[@"en"]}
                                                       forName:NSArgumentDomain];
        const std::vector<std::pair<const char *, size_t>> files = {
            {"dates", 203}, {"numbers", 55}, {"order", 13},
        };
        for (const auto &[name, calls] : files) {
            compare(name, calls);
        }
    }
    return testHarnessFinish("RecordedBehaviour");
}
