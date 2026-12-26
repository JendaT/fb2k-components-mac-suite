//
//  ReleaseDate.h
//
//  TIDAL's calendar dates. All in UTC, so the date that arrives is the date
//  that is shown, filed and tagged. Days before 15 October 1582 are those of
//  the Julian calendar, as in Foundation's.
//

#pragma once

#include "common/DateTime.h"

JL_COMPONENT_BEGIN(tidal)

/// "2024-01-15", read as an NSDateFormatter does: it accepts " 2024/1/15 "
/// too, but nothing after the day.
std::optional<WallTime> parseReleaseDate(std::string_view text);

/// The date fields of the API: the first ten characters of a track's, all of
/// an album's. Nothing shorter than ten is a date.
std::optional<WallTime> trackReleaseDate(std::string_view text);
std::optional<WallTime> albumReleaseDate(std::string_view text);

/// When a playlist was changed: "2024-01-15T10:20:30Z" with any zone and
/// without fractions, or a date as an album's.
std::optional<WallTime> updatedDate(std::string_view text);

/// The year of a date from the year 1 on.
int calendarYear(WallTime date);

/// Such a date as "2024-01-15".
std::string dateText(WallTime date);

JL_COMPONENT_END
