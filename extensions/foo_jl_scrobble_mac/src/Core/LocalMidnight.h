//
//  LocalMidnight.h
//  foo_jl_scrobble_mac
//
//  Local midnight, shared by the widget controller and the streak cache.
//

#pragma once

#import <Foundation/Foundation.h>

/// Local midnight of `date` in the given calendar
static inline NSDate *_Nonnull ScrobbleLocalMidnight(NSDate *_Nonnull date,
                                                     NSCalendar *_Nonnull calendar) {
    return [calendar startOfDayForDate:date];
}
