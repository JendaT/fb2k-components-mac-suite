//
//  FolderTree.cpp
//

#include "tidal/FolderTree.h"

#include "tidal/AnswerParser.h"
#include "tidal/TidalLog.h"
#include <set>

JL_COMPONENT_BEGIN(tidal)
namespace {

struct Listing {
    std::string folderId;
    bool foldersOnly = false;
    std::set<std::string> sentCursors;
    std::int64_t pageCount = 0;
    std::vector<PlaylistFolder> folders;
    std::vector<std::string> playlistUuids;
};

/// A folder in the order it was found, which is the order it is listed in:
/// parents before their subfolders.
struct FoundFolder {
    PlaylistFolder folder;
    std::int64_t depth = 1;
    std::vector<std::size_t> subfolders;
    std::vector<std::string> playlistUuids;
};

/// State of one walk, kept alive by the callbacks it hands to fetch. Requests
/// run strictly one after another, so only one callback at a time touches it.
class FolderWalk : public std::enable_shared_from_this<FolderWalk> {
public:
    FolderWalk(FolderPageFetch fetch, FolderTreeDone done, FolderWalkCaps caps)
        : fetch_(std::move(fetch)), done_(std::move(done)), caps_(caps) {}

    void start() { list(std::string(kRootFolderId), true); }

private:
    // Breadth-first, one listing at a time.
    void listNext() {
        if (listed_ == found_.size()) {
            FolderTree tree{.requestCount = requestCount_};
            for (const std::size_t root : roots_) tree.folders.push_back(node(root));
            const auto done = std::exchange(done_, nullptr);
            fetch_ = nullptr;
            done(&tree, std::nullopt);
            return;
        }
        list(found_[listed_].folder.id, false);
    }

    void listed(Listing listing) {
        if (listing.foldersOnly) {
            // Playlists at the root need no folder path, and includeOnly=FOLDER
            // leaves them out anyway.
            for (PlaylistFolder &folder : listing.folders) add(std::move(folder), 1, roots_);
            return listNext();
        }
        const std::size_t parent = listed_++;
        found_[parent].playlistUuids = std::move(listing.playlistUuids);
        const std::int64_t depth = found_[parent].depth + 1;
        if (!listing.folders.empty() && depth > caps_.depth) {
            return fail("Playlist folders are nested deeper than " + std::to_string(caps_.depth) + " levels");
        }
        std::vector<std::size_t> subfolders;
        for (PlaylistFolder &folder : listing.folders) add(std::move(folder), depth, subfolders);
        found_[parent].subfolders = std::move(subfolders);
        listNext();
    }

    // A folder that turns up twice (a cycle, or the same folder under two
    // parents) is listed once and placed where it was first seen.
    void add(PlaylistFolder folder, std::int64_t depth, std::vector<std::size_t> &siblings) {
        if (!visited_.insert(folder.id).second) {
            logInfo(("Playlist folders: folder \"" + folder.name + "\" listed more than once; keeping the first place").c_str());
            return;
        }
        siblings.push_back(found_.size());
        found_.push_back({.folder = std::move(folder), .depth = depth});
    }

    FolderNode node(std::size_t index) const {
        const FoundFolder &found = found_[index];
        FolderNode node{.id = found.folder.id, .name = found.folder.name, .playlistUuids = found.playlistUuids};
        for (const std::size_t subfolder : found.subfolders) node.subfolders.push_back(this->node(subfolder));
        return node;
    }

    void fail(std::string message) { fail(Failure{ErrorCode::InvalidResponse, std::move(message)}); }

    void fail(const Failure &failure) {
        const auto done = std::exchange(done_, nullptr);
        fetch_ = nullptr;
        done(nullptr, failure);
    }

    void list(std::string folderId, bool foldersOnly) {
        fetchPage({.folderId = std::move(folderId), .foldersOnly = foldersOnly}, std::nullopt);
    }

    void fetchPage(Listing listing, const OptionalText &cursor) {
        ++requestCount_;
        const auto shared = std::make_shared<Listing>(std::move(listing));
        // A copy: the walk may end, and drop its own, inside the call.
        const FolderPageFetch fetch = fetch_;
        fetch(shared->folderId, shared->foldersOnly, cursor,
              [self = shared_from_this(), shared](const Json *json, const std::optional<Failure> &failure) {
                  if (failure) return self->fail(*failure);
                  self->pageArrived(std::move(*shared), json);
              });
    }

    void pageArrived(Listing listing, const Json *json) {
        const auto page = readFolderListing(json);
        if (!page) return fail("Playlist folder listing has no items");
        if (page->malformedItemCount > 0) {
            return fail("Playlist folder listing has " + std::to_string(page->malformedItemCount) + " item(s) without an id");
        }
        listing.folders.insert(listing.folders.end(), page->folders.begin(), page->folders.end());
        listing.playlistUuids.insert(listing.playlistUuids.end(), page->playlistUuids.begin(), page->playlistUuids.end());
        ++listing.pageCount;

        if (!page->cursor) return listed(std::move(listing));
        if (listing.sentCursors.contains(*page->cursor)) return fail("Playlist folder listing cursor did not advance");
        if (listing.pageCount >= caps_.pagesPerListing) {
            return fail("Playlist folder listing has more than " + std::to_string(caps_.pagesPerListing) + " pages");
        }
        listing.sentCursors.insert(*page->cursor);
        fetchPage(std::move(listing), page->cursor);
    }

    FolderPageFetch fetch_;
    FolderTreeDone done_;
    const FolderWalkCaps caps_;
    std::int64_t requestCount_ = 0;
    std::vector<FoundFolder> found_;
    std::vector<std::size_t> roots_;
    std::size_t listed_ = 0;   // folders of found_ whose listing is in
    std::set<std::string> visited_{std::string(kRootFolderId)};
};

}

void walkFolderTree(FolderPageFetch fetch, FolderTreeDone done, FolderWalkCaps caps) {
    std::make_shared<FolderWalk>(std::move(fetch), std::move(done), caps)->start();
}

JL_COMPONENT_END
