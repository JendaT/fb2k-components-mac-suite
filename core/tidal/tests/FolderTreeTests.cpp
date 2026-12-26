//
//  FolderTreeTests.cpp
//
//  The v2 playlist folder walk: recursion into subfolders, cursor paging, and
//  the rule that every failure or hit cap fails the whole walk. Listings are
//  served in the live item shape.
//

#include "common/Text.h"
#include "common/tests/Check.h"
#include "tidal/SyncPlanner.h"
#include "tidal/TidalLog.h"
#include <algorithm>

using namespace jl;
using namespace jl::tidal;

static std::string folderItem(const std::string &id, const std::string &name) {
    return R"({"itemType":"FOLDER","trn":"trn:folder:)" + id + R"(","name":")" + name + R"(","parent":{},"data":{"id":")" + id +
           R"(","name":")" + name + R"(","itemType":"FOLDER"}})";
}

static std::string playlistItem(const std::string &uuid) {
    return R"({"itemType":"PLAYLIST","trn":"trn:playlist:)" + uuid + R"(","name":")" + uuid + R"(","data":{"uuid":")" + uuid + R"("}})";
}

static std::string page(const std::vector<std::string> &items, const std::optional<std::string> &cursor = {}) {
    return R"({"items":[)" + text::join(items, ",") + "]" + (cursor ? R"(,"cursor":")" + *cursor + "\"" : "") + "}";
}

using Log = std::vector<std::string>;
// Keyed "folderId|cursor", with no cursor for the first page.
using Responses = std::map<std::string, std::string>;

static const Failure kBoom{ErrorCode::ServerError, "boom"};

// Logs every request as "folderId|foldersOnly|cursor". A folder without a
// response fails.
static FolderPageFetch serve(Responses responses, Log *log = nullptr) {
    return [responses = std::move(responses), log](const std::string &id, bool foldersOnly, const OptionalText &cursor,
                                                   const FolderPageDone &done) {
        if (log) log->push_back(id + (foldersOnly ? "|1|" : "|0|") + cursor.value_or(""));
        const auto found = responses.find(id + "|" + cursor.value_or(""));
        if (found == responses.end()) return done(nullptr, kBoom);
        const Json json = parseJson(found->second).value();
        done(&json, std::nullopt);
    };
}

struct Walked {
    std::optional<FolderTree> tree;
    std::optional<Failure> failure;
    int calls = 0;
};

static Walked walk(FolderPageFetch fetch, FolderWalkCaps caps = {}) {
    Walked result;
    walkFolderTree(std::move(fetch), [&](const FolderTree *tree, const std::optional<Failure> &failure) {
        if (tree) result.tree = *tree;
        result.failure = failure;
        ++result.calls;
    }, caps);
    return result;
}

static std::string failureOf(FolderPageFetch fetch, FolderWalkCaps caps = {}) {
    const Walked result = walk(std::move(fetch), caps);
    CHECK_EQ(result.calls, 1);
    if (result.tree || !result.failure) return "no failure";
    CHECK(result.failure->code == ErrorCode::InvalidResponse || result.failure->message == kBoom.message);
    return result.failure->message;
}

static std::string pathOf(const Walked &result, const std::string &playlist) {
    const TextMap paths = playlistFolderPaths(result.tree.value().folders);
    const std::string *path = lookUp(paths, playlist);
    return path ? *path : "none";
}

TEST(nestedTree) {
    Log log;
    const Walked result = walk(serve({
        {"root|", page({folderItem("A", "Moods"), folderItem("B", "Work")})},
        {"A|", page({playlistItem("p1"), folderItem("A1", "Evening"), playlistItem("p2")})},
        {"B|", page({playlistItem("p4")})},
        {"A1|", page({playlistItem("p3")})},
    }, &log));
    CHECK_EQ(result.calls, 1);
    CHECK(!result.failure);
    CHECK_EQ(result.tree->requestCount, 4);
    const auto &folders = result.tree->folders;
    CHECK_EQ(folders.size(), 2);
    CHECK_EQ(folders.at(0).name, "Moods");
    CHECK_EQ(folders.at(0).subfolders.size(), 1);
    CHECK_EQ(folders.at(0).subfolders.at(0).name, "Evening");
    CHECK(folders.at(0).playlistUuids == std::vector<std::string>({"p1", "p2"}));
    CHECK_EQ(folders.at(0).subfolders.at(0).playlistUuids.at(0), "p3");
    // The root asks for folders only, folders for everything.
    CHECK(log == Log({"root|1|", "A|0|", "B|0|", "A1|0|"}));

    CHECK_EQ(pathOf(result, "p1"), "Moods");
    CHECK_EQ(pathOf(result, "p3"), "Moods » Evening");
    CHECK_EQ(pathOf(result, "p4"), "Work");
}

TEST(emptyRoot) {
    const Walked result = walk(serve({{"root|", page({})}}));
    CHECK(!result.failure && result.tree);
    CHECK_EQ(result.tree->folders.size(), 0);
    CHECK_EQ(result.tree->requestCount, 1);
}

TEST(cursorPaging) {
    Log log;
    const Walked result = walk(serve({
        {"root|", page({folderItem("A", "Moods")}, "r1")},
        {"root|r1", page({folderItem("B", "Work")})},
        {"A|", page({playlistItem("p1")}, "c1")},
        {"A|c1", page({playlistItem("p2"), folderItem("A1", "Evening")}, "c2")},
        {"A|c2", page({playlistItem("p3")}, "")},
        {"B|", page({})},
        {"A1|", page({})},
    }, &log));
    CHECK(!result.failure);
    CHECK_EQ(result.tree->folders.size(), 2);
    CHECK_EQ(result.tree->folders.at(0).playlistUuids.size(), 3);
    CHECK_EQ(result.tree->folders.at(0).subfolders.size(), 1);
    CHECK_EQ(result.tree->requestCount, 7);
    CHECK(std::ranges::find(log, "root|1|r1") != log.end());
    CHECK(std::ranges::find(log, "A|0|c2") != log.end());
}

TEST(cursorDoesNotAdvance) {
    Log log;
    CHECK_EQ(failureOf(serve({
        {"root|", page({folderItem("A", "Moods")})},
        {"A|", page({playlistItem("p1")}, "c1")},
        {"A|c1", page({playlistItem("p2")}, "c1")},
    }, &log)), "Playlist folder listing cursor did not advance");
    CHECK_EQ(log.size(), 3);   // stops at once

    CHECK_EQ(failureOf(serve({
        {"root|", page({folderItem("A", "Moods")})},
        {"A|", page({}, "c1")},
        {"A|c1", page({}, "c2")},
        {"A|c2", page({}, "c1")},
    })), "Playlist folder listing cursor did not advance");
}

TEST(pageCap) {
    int pages = 0;
    const FolderPageFetch endless = [&](const std::string &id, bool, const OptionalText &, const FolderPageDone &done) {
        const std::string n = std::to_string(++pages);
        const Json json = parseJson(id == "root" ? page({folderItem("A", "Moods")}) : page({playlistItem("p" + n)}, "c" + n)).value();
        done(&json, std::nullopt);
    };
    CHECK_EQ(failureOf(endless, {.pagesPerListing = 3}), "Playlist folder listing has more than 3 pages");
    CHECK_EQ(pages, 4);   // root + 3 pages

    // Exactly at the cap is fine.
    const Walked result = walk(serve({
        {"root|", page({folderItem("A", "Moods")})},
        {"A|", page({}, "c1")},
        {"A|c1", page({}, "c2")},
        {"A|c2", page({playlistItem("p1")})},
    }), {.pagesPerListing = 3});
    CHECK(!result.failure && result.tree);
}

TEST(depthCap) {
    const Responses responses = {
        {"root|", page({folderItem("L1", "One")})},
        {"L1|", page({folderItem("L2", "Two")})},
        {"L2|", page({folderItem("L3", "Three")})},
        {"L3|", page({playlistItem("deep")})},
    };
    CHECK_EQ(failureOf(serve(responses), {.depth = 2}), "Playlist folders are nested deeper than 2 levels");
    const Walked result = walk(serve(responses), {.depth = 3});
    CHECK(!result.failure && result.tree);
    CHECK_EQ(pathOf(result, "deep"), "One » Two » Three");
}

TEST(failures) {
    CHECK_EQ(failureOf(serve({
        {"root|", page({folderItem("A", "Moods"), folderItem("B", "Work")})},
        {"A|", page({playlistItem("p1")})},
    })), "boom");
    CHECK_EQ(failureOf(serve({})), "boom");
    CHECK_EQ(failureOf(serve({{"root|", page({folderItem("A", "Moods")})}, {"A|", R"({"status":404})"}})),
             "Playlist folder listing has no items");
    CHECK_EQ(failureOf(serve({
        {"root|", page({folderItem("A", "Moods")})},
        {"A|", page({playlistItem("p1"), R"({"itemType":"PLAYLIST","data":{}})"})},
    })), "Playlist folder listing has 1 item(s) without an id");
    CHECK_EQ(failureOf(serve({{"root|", page({R"({"itemType":"FOLDER","name":"No id"})"})}})),
             "Playlist folder listing has 1 item(s) without an id");
}

static std::string logged;

TEST(repeatedFolders) {
    setLogBackend([](LogLevel, const char *message) { logged += message; logged += '\n'; });
    const Walked result = walk(serve({
        {"root|", page({folderItem("A", "Moods"), folderItem("B", "Work")})},
        // A lists itself and B again: neither is listed twice or re-parented.
        {"A|", page({folderItem("A", "Moods"), folderItem("B", "Work"), playlistItem("p1")})},
        {"B|", page({folderItem("root", "Root?")})},
    }));
    setLogBackend(nullptr);
    CHECK(!result.failure && result.tree);
    CHECK_EQ(result.tree->requestCount, 3);
    CHECK_EQ(result.tree->folders.at(0).subfolders.size(), 0);
    CHECK_EQ(result.tree->folders.at(1).subfolders.size(), 0);
    CHECK_EQ(logged, "[Tidal] Playlist folders: folder \"Moods\" listed more than once; keeping the first place\n"
                     "[Tidal] Playlist folders: folder \"Work\" listed more than once; keeping the first place\n"
                     "[Tidal] Playlist folders: folder \"Root?\" listed more than once; keeping the first place\n");
}
