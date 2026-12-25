//
//  CoreBridge.h
//  foo_jl_scrobble_mac
//
//  What this component needs beside the conversions in shared/mac/Bridge.h
//

#pragma once

#import <Foundation/Foundation.h>

#include "Bridge.h"
#include "Services.h"

/// nil for "", which is the core's "no link", and for what NSURL refuses
static inline NSURL *_Nullable ScrobbleURL(const std::string &url) {
    return url.empty() ? nil : [NSURL URLWithString:jl::ns(url)];
}

/// When the current day began for the user
static inline NSDate *_Nonnull ScrobbleLocalMidnight() {
    static const std::shared_ptr<jl::LocalCalendar> calendar = jl::makeCalendar();
    return jl::ns(calendar->startOfDay(calendar->local(*jl::wallTime([NSDate date])).date));
}
