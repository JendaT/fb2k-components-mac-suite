//
//  RecordedAnswersTests.mm
//  foo_jl_tidal_mac
//
//  Reads the answers in core/tidal/tests/fixtures through Foundation and
//  compares the Objective-C models with the results recorded there, among
//  them results that are defects.
//

#import <Foundation/Foundation.h>
#include "AnswerCalls.h"
#include "TestHarness.h"

static std::string result(const answers::recorded::Call &call) {
    @try {
        return answers::recorded::escaped(answers::functions().at(call.function)(call.args));
    } @catch (NSException *e) {
        return "(raises " + std::string(e.name.UTF8String) + ")";
    }
}

int main() {
    @autoreleasepool {
        const auto calls = answers::recorded::read(JL_FIXTURES "/answers.tsv");
        CHECK_EQ(calls.size(), 1349u, "answers.tsv has %zu calls", calls.size());
        size_t compared = 0;
        for (const auto &call : calls) {
            if (!answers::functions().contains(call.function)) continue;  // core's own test has it
            const std::string now = result(call);
            CHECK(now == call.result, "answers.tsv:%d %s: %s, recorded %s", call.line, call.function.c_str(), now.c_str(),
                  call.result.c_str());
            ++compared;
        }
        CHECK(compared > 1200, "compared %zu calls", compared);
    }
    return testHarnessFinish("RecordedAnswers");
}
