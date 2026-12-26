//
//  TrackMatcher.h
//
//  Matching a local file to a TIDAL catalogue track, for the jl_tidal_lookup
//  service (shared/jl_tidal_api.h): cache keys, the search query, picking a
//  search result, and TIDAL's key spelling turned into the usual notation.
//

#pragma once

#include "tidal/Models.h"
#include <span>

JL_COMPONENT_BEGIN(tidal)

/// How far a search result's length may be from the local file's, seconds.
inline constexpr double kMatchLengthTolerance = 2.0;

/// An ISRC tag reduced to its 12 characters ("US-AB1-23-45678" ->
/// "USAB12345678"), or nothing when it is not a well-formed ISRC.
std::optional<std::string> normalizedIsrc(std::string_view isrc);

/// Every name in ARTIST values, whole and split on the usual separators
/// ("A & B", "A feat. B", "A, B"), so "Simon & Garfunkel" still matches a
/// TIDAL artist of that name while "A feat. B" matches either. Names come
/// back folded (case, diacritics, width), ready for bestMatch and the
/// cache key.
std::vector<std::string> artistNames(std::span<const std::string> tagValues);

/// "Artist Title" for the search endpoint: the first artist value, and the
/// title without trailing "(...)"/"[...]" groups, which TIDAL keeps in a
/// separate version field.
std::string searchQuery(std::string_view artist, std::string_view title);

/// The index of the result that is the same recording: a shared artist, the
/// same title (with or without TIDAL's version suffix), and a length within the
/// tolerance. Closest length wins; ties keep TIDAL's ranking. Nothing when none
/// qualifies or the local length is unknown.
std::optional<std::size_t> bestMatch(std::span<const Track *const> candidates, std::span<const std::string> artists,
                                     std::string_view title, double seconds);

/// Cache key for an item: "id:<trackID>" for a tidal:// entry, else
/// "isrc:<ISRC>", else "search:<artists>\t<title>\t<seconds>". Nothing when
/// there is nothing to match on.
std::optional<std::string> cacheKey(std::string_view trackId, std::string_view isrc, std::span<const std::string> artists,
                                    std::string_view title, double seconds);

/// TIDAL's key and scale in the usual notation: ("FSharp", "MINOR") ->
/// "F#m", ("Eb", "MAJOR") -> "Eb", ("D", "DORIAN") -> "D Dorian". The tonic
/// alone when the scale is unknown; empty when the key is.
std::string keyName(std::string_view key, std::string_view scale);

JL_COMPONENT_END
