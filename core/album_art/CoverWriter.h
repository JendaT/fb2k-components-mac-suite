#pragma once

#include "album_art/Picture.h"
#include "album_art/RemoteArtwork.h"
#include "common/Files.h"
#include "common/Path.h"

JL_COMPONENT_BEGIN(album_art)

// Pictures in an album's folder. Nothing here goes over a file that the user hasn't given up. Calls wait for the disk: on the
// lane of the files.

enum class CoverName : int { Cover = 0, Front = 1, Folder = 2 };   // of a front cover. The numbers are stored
const char* coverFileName(RemoteType type, CoverName name);        // "cover", "back", without an extension

struct FolderPicture {
    std::string path;
    bool damaged = false;                                          // 0 bytes, as a crash can leave one: no cover
    std::string aside;                                             // the name it would get while another takes its place: "old-cover.jpg"
};
// The folder's pictures of this type, of all names and kinds that foobar2000 may show for it, by name. An error is never "nothing there".
Result<std::vector<FolderPicture>> picturesOf(Files& files, const std::string& folder, RemoteType type, path::Style style = path::kNative);

struct SaveJob {
    std::string folder;
    RemoteType type = RemoteType::Front;
    Picture picture;
    CoverName name = CoverName::Cover;
    std::vector<std::string> replace;                              // FolderPicture::path of those that the user has given up. None: it never replaces
};
// Exists: there are pictures that `replace` doesn't name, and nothing was done.
enum class SaveEnd { Saved, Exists, ReadOnly, Unreachable, NoSpace, Failed };
struct Moved { std::string from, to; bool trash = false; };        // where an old picture went
struct SaveReport {
    SaveEnd end = SaveEnd::Saved;
    std::string path;                                              // of the new picture
    std::vector<std::string> existing;                             // with Exists
    std::vector<Moved> moved;                                      // if it wasn't saved: those that couldn't get their names back
    std::string message;                                           // why it wasn't saved, for the user: "the folder can't be written to"
};
using MoveToTrash = std::function<Result<std::string>(const std::string& file)>;   // gives the new place

// The folder never loses its only cover: the new picture is written whole under a hidden name, then the old ones get other names,
// then the new one gets its own, and only then the old ones go to the Trash, or stay if there is none. If a step fails, all is as before.
SaveReport saveCover(Files& files, const MoveToTrash& moveToTrash, const SaveJob& job, path::Style style = path::kNative);
SaveReport savedAs(const Status& written, std::string path);       // the report of a file whose place the user chose

// The hidden files that a crash during a write has left there, if they are older than a day.
void removeLeftovers(Files& files, const std::string& folder, WallTime now, path::Style style = path::kNative);

JL_COMPONENT_END
