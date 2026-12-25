//
//  ReferenceLines.h
//  foo_wave_seekbar_mac
//
//  Compares what a test logged, line by line, with a recorded file in
//  Tests/fixtures/reference/. WAVESEEK_RECORD=1 writes the file.
//

#pragma once

#include "TestSupport.h"

#import <Foundation/Foundation.h>
#include <algorithm>
#include <cstdlib>
#include <string>

namespace referencelines {

using Same = bool (*)(NSString *now, NSString *recorded);

// `same`: whether a line that is written differently still says the same
inline void compare(const char *file, const std::string &log, Same same = nullptr) {
    NSString *path = [[[@(__FILE__) stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"fixtures/reference"]
        stringByAppendingPathComponent:@(file)];
    if (getenv("WAVESEEK_RECORD")) {
        [@(log.c_str()) writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    NSArray<NSString *> *now = [@(log.c_str()) componentsSeparatedByString:@"\n"];
    NSArray<NSString *> *recorded = [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]
        componentsSeparatedByString:@"\n"];
    TEST_CASE(file);
    CHECK(now.count == recorded.count && now.count > 100, "as many lines as recorded");
    for (NSUInteger i = 0; i < std::min(now.count, recorded.count); ++i) {
        CHECK([now[i] isEqualToString:recorded[i]] || (same && same(now[i], recorded[i])),
              ([NSString stringWithFormat:@"line %lu: got '%@', recorded '%@'", (unsigned long)i + 1, now[i], recorded[i]].UTF8String));
    }
}

}  // namespace referencelines
