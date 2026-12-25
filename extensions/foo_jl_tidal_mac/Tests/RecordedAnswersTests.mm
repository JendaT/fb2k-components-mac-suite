//
//  RecordedAnswersTests.mm
//  foo_jl_tidal_mac
//
//  Reads the answers in core/tidal/tests/fixtures and compares the models
//  with the results recorded there, among them results that are defects.
//  JL_RECORD=1 writes the results instead: only for a change of behaviour
//  that is wanted.
//

#import <Foundation/Foundation.h>
#include "MappingCalls.h"
#include "TestHarness.h"
#include <fstream>

using Functions = std::map<std::string, std::function<answers::Value(const answers::Args &)>>;

static std::string result(const Functions &functions, const answers::recorded::Call &call) {
    const auto f = functions.find(call.function);
    if (f == functions.end()) return "(no such function)";
    @try {
        return answers::recorded::escaped(f->second(call.args));
    } @catch (NSException *e) {
        return "(raises " + std::string(e.name.UTF8String) + ")";
    }
}

static std::string pathOf(const std::string &name) { return std::string(JL_FIXTURES "/") + name + ".tsv"; }

static void record(const std::string &name, const Functions &functions) {
    const auto calls = answers::recorded::read(pathOf(name));
    std::ifstream in(pathOf(name), std::ios::binary);
    std::string line, out;
    size_t next = 0;
    for (int number = 1; std::getline(in, line); ++number) {
        if (next < calls.size() && calls[next].line == number) {
            line = line.substr(0, line.rfind('\t') + 1) + result(functions, calls[next]);
            ++next;
        }
        out += line + "\n";
    }
    in.close();
    std::ofstream(pathOf(name), std::ios::binary) << out;
}

static void compare(const std::string &name, size_t count, const Functions &functions) {
    const auto calls = answers::recorded::read(pathOf(name));
    CHECK(calls.size() == count, "%s.tsv has %zu calls", name.c_str(), calls.size());
    for (const auto &call : calls) {
        const std::string now = result(functions, call);
        CHECK(now == call.result, "%s.tsv:%d %s: %s, recorded %s", name.c_str(), call.line, call.function.c_str(),
              now.c_str(), call.result.c_str());
    }
}

int main() {
    @autoreleasepool {
        if (getenv("JL_RECORD")) {
            record("answers", answers::functions());
            record("manifests", mapping::functions());
            record("mapping", mapping::functions());
        }
        compare("answers", 1349, answers::functions());
        compare("manifests", 211, mapping::functions());
        compare("mapping", 203, mapping::functions());
    }
    return testHarnessFinish("RecordedAnswers");
}
