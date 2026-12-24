//
//  TestHarness.h
//  foo_simplaylist_mac
//
//  The check macros of core/simplaylist's tests, and one for an NSArray.
//

#pragma once

#include "simplaylist/tests/TestHarness.h"

#ifdef __OBJC__
#import <Foundation/Foundation.h>

static inline void checkArrayImpl(NSArray *got, NSArray *want, const char *what,
                                  const char *file, int line) {
    g_checks++;
    if (![got isEqualToArray:want]) {
        g_failures++;
        printf("FAIL %s:%d [%s] %s: got %s, expected %s\n", file, line,
               g_context.c_str(), what,
               got.description.UTF8String, want.description.UTF8String);
    }
}

// Function-like macro so failures report the call site like the CHECK_* macros.
// Variadic because array literal arguments (@[@0, @1]) contain bare commas
// that the preprocessor would otherwise split into separate arguments.
#define checkArray(...) checkArrayImpl(__VA_ARGS__, __FILE__, __LINE__)
#endif
