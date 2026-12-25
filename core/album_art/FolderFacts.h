#pragma once

#include "album_art/TrackInfo.h"

JL_COMPONENT_BEGIN(album_art)

// One audio file of an album's folder.
struct FileFact {
    std::string location;                                          // what the host calls it
    std::uint32_t tracks = 1;                                      // in the file
    bool readable = false;                                         // its tags. If not, only the location counts
    TrackInfo info;                                                // of its first track, as the rest
    int disc = 1, number = 0, year = 0;                            // 0: unknown
    double seconds = 0;
};
// What a folder holds, to judge whether it is one album.
struct FolderFacts {
    static constexpr std::size_t kMost = 200;
    std::vector<FileFact> files;                                   // by name. Cue sheets aren't among them
    bool listed = false;                                           // false: a stream, an archive, or a disk that doesn't answer
    bool fromCueSheet = false;                                     // the track that was asked about
    bool tooMany = false;                                          // more than kMost, and none was read
};

FileFact fileFact(const std::function<const char*(const char* field)>& firstValue, const std::string& location, double seconds, std::uint32_t tracks);

// What the host calls another file in the folder of this one: a location has the bytes of the names in it. Without a name, the folder.
std::string siblingOf(std::string_view location, std::string_view name, path::Style style = path::kNative);

bool isCueSheet(std::string_view location);

JL_COMPONENT_END
