//
//  FolderTree.h
//
//  The playlist folders on TIDAL. A listing returns one level only, so the
//  tree is walked one listing at a time: the root for folders, then each folder
//  for its subfolders and playlists.
//
//  Every failure fails the whole walk: a listing error, an unreadable page, an
//  item that cannot be placed, a cursor that does not advance, or a hit cap.
//  A cut-off tree would make the pull planner move foldered playlists back to
//  flat names, so an incomplete tree is never returned as if complete.
//

#pragma once

#include "common/Json.h"
#include "tidal/Models.h"
#include "tidal/TidalErrors.h"

JL_COMPONENT_BEGIN(tidal)

struct FolderNode {
    std::string id;
    std::string name;
    std::vector<FolderNode> subfolders;
    std::vector<std::string> playlistUuids;
};

/// Result of a complete walk.
struct FolderTree {
    std::vector<FolderNode> folders;  // top level
    std::int64_t requestCount = 0;    // listing pages requested, including the root listing
};

/// folderId of the top level of the playlist tree.
inline constexpr std::string_view kRootFolderId = "root";

struct FolderWalkCaps {
    std::int64_t depth = 8;              // folder nesting levels; top-level folders are depth 1
    std::int64_t pagesPerListing = 100;
};

/// The answer, or why there is none. Exactly one of the two.
using FolderPageDone = std::function<void(const Json *json, const std::optional<Failure> &failure)>;

/// Fetches one page of the listing of `folderId`. `foldersOnly` asks for
/// folders only (includeOnly=FOLDER). `cursor` is missing for the first page.
/// May call `done` before it returns.
using FolderPageFetch = std::function<void(const std::string &folderId, bool foldersOnly, const OptionalText &cursor,
                                           FolderPageDone done)>;

using FolderTreeDone = std::function<void(const FolderTree *tree, const std::optional<Failure> &failure)>;

/// Calls `done` once. A folder below caps.depth fails the walk, as does a
/// listing that still has a cursor after caps.pagesPerListing pages.
void walkFolderTree(FolderPageFetch fetch, FolderTreeDone done, FolderWalkCaps caps = {});

JL_COMPONENT_END
