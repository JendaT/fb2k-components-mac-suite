#pragma once

#include "album_art/ArtworkType.h"
#include "common/Path.h"

JL_COMPONENT_BEGIN(album_art)

// Whether an album has a cover. InTags: only in the tags of the track that was asked about, which says nothing of the album's others.
// Unreachable: nobody can tell now, which is never the same as Missing.
enum class CoverState { Has, InTags, Missing, Unreachable };

// What the host said when it was asked for one picture of a track.
struct HostCover {
    enum class Answer { Picture, None, Failed };
    Answer answer = Answer::Failed;
    std::vector<std::string> paths;                                // where the picture is from: files, or the track itself if it is in the tags. None: a component made it up
};

// Paths are the disk's own, or the host's locations where there is no such. track: the track's.
// A made-up picture is no cover, and neither is a general one from somewhere else than the track's folder and the one around it.
CoverState coverStateOf(const HostCover& cover, const std::string& track, const std::function<bool()>& trackThere, path::Style style = path::kNative);

// The picture that the host shows although another one was saved for this type.
struct ShownInstead {
    ArtworkType type = ArtworkType::Front;
    std::string file;                                              // empty: the one in the track's tags
    bool operator==(const ShownInstead&) const = default;
};
// Nothing: it shows the saved file, or none, or didn't say.
std::optional<ShownInstead> shownInstead(ArtworkType type, const HostCover& cover, const std::string& savedFile, const std::string& track, path::Style style = path::kNative);

// A path or location by which two are the same place: the host and the disk may write an accent in two ways, and most disks don't
// tell capitals apart.
std::string comparablePath(std::string_view path);

// Whether a location of the host is a file on a disk, mounted or not, and not a stream or a service's track.
bool onADisk(std::string_view location);

JL_COMPONENT_END
