// The policies against the results recorded from the component's Objective-C code.
#include "tidal/DashCachePolicy.h"
#include "tidal/HTTPResponsePolicy.h"
#include "tidal/PaginationPolicy.h"
#include "tidal/RateLimiter.h"
#include "tidal/StreamResolutionPolicy.h"
#include "tidal/tests/Recorded.h"
#include "common/Numbers.h"
#include "common/tests/Check.h"
#include <map>

using namespace jl;
using namespace jl::tidal;
using recorded::Value;
using Args = std::vector<Value>;

namespace {

std::int64_t integer(const Value& v) { return v ? std::stoll(*v) : 0; }
bool flag(const Value& v) { return integer(v) != 0; }
std::string_view view(const Value& v) { return v ? std::string_view(*v) : std::string_view(); }
std::string number(double v) { return num::significant(v, 17); }
std::string yesNo(bool v) { return v ? "yes" : "no"; }
std::string orDash(const std::string& message) { return message.empty() ? "-" : message; }
template <class E> std::string code(E e) { return std::to_string(static_cast<std::int64_t>(e)); }

std::string resolved(const ResolveDecision& d) {
    return code(d.action) + " " + code(d.nextQuality) + " " + code(d.failureCode) + " " + orDash(d.failureMessage);
}

const std::map<std::string, Value (*)(const Args&)> functions = {
    {"retryAfter", [](const Args& a) -> Value { return number(decideResponse(429, view(a[0]), false).retryAfterSeconds); }},
    {"retryDelay", [](const Args& a) -> Value { return number(retryDelay(integer(a[0]), std::stod(*a[1]))); }},
    {"response", [](const Args& a) -> Value {
         const HTTPDecision d = decideResponse(integer(a[0]), {}, flag(a[3]), {integer(a[1]), std::string(view(a[2]))});
         return code(d.action) + " " + code(d.errorCode) + " " + orDash(d.message);
     }},
    {"retries", [](const Args& a) -> Value { return yesNo(shouldRetry(view(a[0]), integer(a[1]), flag(a[2]), integer(a[3]))); }},
    {"backoffs", [](const Args& a) -> Value {
         RateLimiter limiter;
         std::vector<std::string> delays;
         for (std::int64_t i = 0; i < integer(a[0]); ++i) delays.push_back(number(limiter.recordRateLimitHit(WallTime())));
         return recorded::listed(delays);
     }},
    {"segmentUrls", [](const Args& a) -> Value { return recorded::listed(dashSegmentUrls(view(a[0]), integer(a[1]))); }},
    {"evictions", [](const Args& a) -> Value {
         std::vector<CachedBlob> blobs;
         for (const std::string& size : recorded::items(a[0])) blobs.push_back({std::to_string(blobs.size()), std::stoll(size)});
         return std::to_string(evictionKeys(blobs, integer(a[1])).size());
     }},
    {"lowerQuality", [](const Args& a) -> Value { return code(nextLowerQuality(Quality(integer(a[0])))); }},
    {"afterError", [](const Args& a) -> Value { return resolved(decideAfterError(ErrorCode(integer(a[0])), Quality(integer(a[1])))); }},
    {"afterPlayback", [](const Args& a) -> Value {
         return resolved(decideAfterPlayback(
             {flag(a[0]), integer(a[1]), view(a[2]), flag(a[3]), flag(a[4]), flag(a[5]), view(a[6])}, Quality(integer(a[7]))));
     }},
    {"nextPage", [](const Args& a) -> Value {
         return code(actionAfterPage(integer(a[0]), integer(a[1]), integer(a[2]), integer(a[3]), integer(a[4])));
     }},
    {"nextPageNoTotal", [](const Args& a) -> Value {
         return code(actionAfterPage(integer(a[0]), integer(a[1]), integer(a[2]), integer(a[3])));
     }},
};

}

TEST(sameAnswersAsRecorded) {
    const auto calls = recorded::read(JL_FIXTURES "/http.tsv");
    CHECK_EQ(calls.size(), 527);
    for (const recorded::Call& call : calls) {
        const auto f = functions.find(call.function);
        const std::string where = "http.tsv:" + std::to_string(call.line) + " ";
        CHECK_EQ(where + (f == functions.end() ? "(no such function)" : recorded::escaped(f->second(call.args))), where + call.result);
    }
}
