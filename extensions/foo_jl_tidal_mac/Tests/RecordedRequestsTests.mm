//
//  RecordedRequestsTests.mm
//  foo_jl_tidal_mac
//
//  Makes every call in core/tidal/tests/fixtures/requests.tsv on the
//  Objective-C client, against the stub, and compares what it sends, logs and
//  delivers with what is recorded there.
//

#import <Foundation/Foundation.h>
#include "ApiCalls.h"
#include "TestHarness.h"

int main(void) {
    @autoreleasepool {
        const auto calls = apicalls::recorded::read(JL_FIXTURES "/requests.tsv");
        CHECK_EQ(calls.size(), 190u, "requests.tsv has %zu calls", calls.size());
        for (const auto &call : calls) {
            @autoreleasepool {
                const std::string now = apicalls::run(call);
                CHECK(now == call.result, "requests.tsv:%d %s\n  got      %s\n  recorded %s", call.line,
                      call.function.c_str(), now.c_str(), call.result.c_str());
            }
        }
    }
    return testHarnessFinish("RecordedRequests");
}
