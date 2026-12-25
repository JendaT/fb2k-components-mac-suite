//
//  FileInfoModel.h
//  foo_simplaylist_mac
//
//  The File Info element's model (display-profiles design B.2-B.4, jl_fileinfo): which track the panel shows, and what it
//  shows of it, from plain facts the SDK side reads (Integration/FileInfoReader.h). Three sections:
//  - Metadata: every tag, standard fields first in a fixed order (title, artist, album artist, album, date, genre, track,
//    disc, composer, comment), then the rest A-Z; names as stored; a tag with several values is one row, a value a line.
//  - Technical: the length (m:ss and samples), the friendly five (codec, bitrate in kbps, sample rate in Hz, channels,
//    bits per sample), every other info field as it is, then ReplayGain, only the values present.
//  - Location: Path, Folder and File name for a file (a non-file URL shows Path alone), Size, Modified (absent for an
//    unknown timestamp) and Subsong (only above 0).
//  With no info known the view has Location alone and kNotLoadedText. A value longer than kShownValueLimit characters is
//  cut on screen with "(N more characters)" (shownValue); Copy always gives it whole (copyText).
//
//  Pure C++, no SDK, no Foundation. Tested by tests/FileInfoModelTests.cpp.
//

#pragma once

#include "common/Base.h"
#include "common/Path.h"

#include <cstddef>
#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace fileinfo {

inline constexpr const char *kEmptyText = "No track selected or playing";
inline constexpr const char *kNotLoadedText = "Tag info not loaded yet";
inline constexpr const char *kMetadataTitle = "Metadata";
inline constexpr const char *kTechnicalTitle = "Technical";
inline constexpr const char *kLocationTitle = "Location";
// The layout line Preferences' [Copy File Info Panel Line] copies: the element's name alone, which match_name takes.
inline constexpr const char *kLayoutLine = "jl_fileinfo";
// Characters of one value shown on screen; the rest is "(N more characters)".
inline constexpr size_t kShownValueLimit = 4000;

// The layout name the element answers to (B.1): kLayoutLine exactly, case-sensitive, no aliases, as jl_search
// (Core/SearchElementPolicy.h).
inline bool fileInfoElementMatches(const char *name) {
    if (name == nullptr) return false;
    const char *want = kLayoutLine;
    while (*name != '\0' && *name == *want) {
        name++;
        want++;
    }
    return *name == '\0' && *want == '\0';
}

// --- Which track (B.2) ---

enum class ShownSource { Selection, Playing, None };

struct ShownTrack {
    ShownSource source = ShownSource::None;
    size_t index = 0;  // its place in the selection, for Selection; 0 otherwise
};

inline bool operator==(const ShownTrack &a, const ShownTrack &b) {
    return a.source == b.source && a.index == b.index;
}

// selectionCount: the tracks selected. focusIndex: where the active playlist's focus track first is in the selection,
// nullopt when there's no focus or it isn't selected. hasPlaying: a track is playing (or paused).
// The focus track when it is selected, else the first selected; with nothing selected the playing track; else none.
ShownTrack pickShownTrack(size_t selectionCount, std::optional<size_t> focusIndex, bool hasPlaying);

// "Selected" for one, "Selected: 3 of 12" (the shown track's place) for several, "Playing", "" for none.
std::string captionFor(const ShownTrack &shown, size_t selectionCount);

// --- The facts the SDK side reads ---

struct MetaField {
    std::string name;
    std::vector<std::string> values;  // at least one, as file_info keeps them
};

struct InfoField {
    std::string name;
    std::string value;
};

struct TrackFacts {
    bool infoLoaded = false;        // false: no cached info; metas and infos are empty
    std::vector<MetaField> metas;   // in file order
    std::vector<InfoField> infos;   // in file order
    double length = 0;              // seconds; 0 is unknown
    std::optional<double> trackGain, albumGain, trackPeak, albumPeak;
    std::string path;               // the host's location, verbatim
    std::string nativePath;         // its path on this system, "" when it has none (not a local file)
    uint32_t subsong = 0;
    std::optional<uint64_t> size;   // bytes; nullopt unknown
    uint64_t modified = 0;          // 100 ns since 1601-01-01 UTC; 0 is unknown (filetimestamp_invalid)
};

// --- What the view shows ---

struct Row {
    std::string name;
    std::vector<std::string> values;  // whole; shownValue cuts each for the screen
};

struct Section {
    std::string title;
    std::vector<Row> rows;
};

struct FileInfoView {
    std::string caption;
    std::vector<Section> sections;
    std::string notice;      // kNotLoadedText with no info, else ""
    std::string emptyText;   // kEmptyText when no track is shown, else ""
    std::string copyPath;    // Copy Path's text: the file's path, else the host's; "" with no track
    std::string finderPath;  // the file Show in Finder selects, "" when it has none (a URL, or no track)
};

// Seconds since 1970 for a timestamp in 100 ns since 1601; nullopt for 0, which is unknown.
std::optional<int64_t> unixSecondsOfFiletime(uint64_t filetime);

using DateFormatter = std::function<std::string(int64_t unixSeconds)>;
// "2026-12-18 14:05:09 UTC": the tests' formatter; the panel formats with NSDateFormatter.
std::string utcDateText(int64_t unixSeconds);

// The view for the track picked, from its facts. facts is ignored for None and may be null then; for Selection or Playing
// with no facts the view is the empty state. style says whose path nativePath is.
FileInfoView buildView(const ShownTrack &shown, size_t selectionCount, const TrackFacts *facts,
                       const DateFormatter &formatDate = utcDateText,
                       jl::path::Style style = jl::path::kNative);

// --- Text helpers, each tested on its own ---

struct ShownValue {
    std::string text;  // the first limit characters (UTF-8 code points), never a split character
    size_t more = 0;   // characters left out
};
ShownValue shownValue(const std::string &value, size_t limit = kShownValueLimit);
// "(1 more character)", "(12,345 more characters)".
std::string moreText(size_t more);

// 40123456 -> "40,123,456".
std::string groupedNumber(uint64_t value);
// "512 bytes", "1 byte", "40.1 MB (40,123,456 bytes)": decimal units, as Finder shows them.
std::string sizeText(uint64_t bytes);
// "4:05", "1:02:03"; with a sample rate " (10,804,500 samples)" after it.
std::string lengthText(double seconds, std::optional<uint64_t> sampleRate);
// "-6.21 dB", "+2.10 dB".
std::string gainText(double gain);
// "0.988321".
std::string peakText(double peak);

// The order Metadata shows metas in: indices into metas.
std::vector<size_t> metaOrder(const std::vector<MetaField> &metas);

// Copy All: each section's title line, then a name<TAB>value line per row, several values joined by "; ", whole; a blank
// line between sections. "" for the empty state.
std::string copyText(const FileInfoView &view);

// Row counts per section, for the probe: 0 for a section the view lacks.
size_t sectionRowCount(const FileInfoView &view, const char *title);

}  // namespace fileinfo
JL_COMPONENT_END
