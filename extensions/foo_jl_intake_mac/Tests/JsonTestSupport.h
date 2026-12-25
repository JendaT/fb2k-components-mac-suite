//
//  JsonTestSupport.h
//  foo_jl_intake_mac
//
//  Replies written as Foundation literals, for the parsers that take Json.
//

#pragma once

#import <Foundation/Foundation.h>

#include "intake/IntakeJson.h"
#include "../src/Core/IntakeNames.h"

inline jl::Json jsonOf(id value) {
    if (!value) return {};
    // In an array: the writer takes no string or null by itself.
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:@[ value ] options:0 error:nil];
    const jl::Json list =
        jl::intake::parseJsonValue({static_cast<const char *>(bytes.bytes), static_cast<size_t>(bytes.length)});
    return list.asArray()->front();
}
