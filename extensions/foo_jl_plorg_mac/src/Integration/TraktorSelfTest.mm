//
//  TraktorSelfTest.mm
//  foo_plorg_mac
//
//  [plorg traktor selftest] TEMPORARY live check of playlist links. Revert the
//  commit that added this file before merging, then run build.sh --regenerate.
//
//  Does nothing without ~/Library/Logs/foobar2000/jl_plorg_traktor_selftest.run:
//  line 1 is the phase (1 or 2), line 2 the path of a COPY of Traktor's
//  collection. The file is removed when it is read. Logs next to it. Makes two
//  playlists and removes them again; only touches playlists it made itself.
//  Phase 1 leaves one linked playlist for phase 2, at the next start.
//

#include "../fb2k_sdk.h"
#import "../Core/ConfigHelper.h"
#import "../Core/TreeModel.h"
#import "LinkService.h"
#include "../Core/MacDisk.h"
#include "Bridge.h"
#include "common/Text.h"
#include "plorg/TraktorNml.h"
#include "plorg/TraktorSync.h"

#include <cstdio>
#include <fstream>
#include <optional>

using namespace plorg_link;

void PlorgTraktorSelfTestStart();

namespace {

typedef std::vector<std::string> StringList;

NSString *logFolder() {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/foobar2000"];
}
NSString *triggerPath() {
    return [logFolder() stringByAppendingPathComponent:@"jl_plorg_traktor_selftest.run"];
}

NSString *textOrNil(const std::optional<std::string> &text) { return text ? jl::ns(*text) : nil; }

int g_failures = 0;
std::string g_collection;
NSMutableDictionary<NSString *, NSString *> *g_made;  // GUID -> tree name at the time, playlists made here

void logLine(NSString *line) {
    static FILE *file = fopen([logFolder() stringByAppendingPathComponent:@"jl_plorg_traktor_selftest.log"].fileSystemRepresentation, "a");
    NSString *text = [NSString stringWithFormat:@"%@ %@", [NSDateFormatter localizedStringFromDate:[NSDate date]
        dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle], line];
    FB2K_console_formatter() << "[plorg traktor selftest] " << (line.UTF8String ?: "");
    if (file) { fprintf(file, "%s\n", text.UTF8String ?: ""); fflush(file); }
}

BOOL check(BOOL ok, NSString *what) {
    if (!ok) g_failures++;
    logLine([NSString stringWithFormat:@"%@ %@", ok ? @"PASS" : @"FAIL", what]);
    return ok;
}

void after(double seconds, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

void waitFor(NSString *what, double seconds, BOOL (^condition)(void), void (^then)(BOOL ok)) {
    if (condition()) {
        logLine([NSString stringWithFormat:@"     %@", what]);
        then(YES);
    } else if (seconds <= 0) {
        check(NO, [NSString stringWithFormat:@"timed out: %@", what]);
        then(NO);
    } else {
        after(0.25, ^{ waitFor(what, seconds - 0.25, condition, then); });
    }
}

PlorgLinkService *service() { return [PlorgLinkService shared]; }

std::optional<LinkInfo> linkWithId(const std::string &linkId) {
    for (const LinkInfo &link : [service() links]) if (link.id == linkId) return link;
    return std::nullopt;
}

BOOL isLink(const std::string &linkId, LinkState state) {
    const auto link = linkWithId(linkId);
    return link && link->state == state;
}

NSString *describe(const std::optional<LinkInfo> &link) {
    static NSString *const names[] = {@"not checked", @"in sync", @"suggested", @"waiting", @"broken"};
    return link ? [NSString stringWithFormat:@"%@ (%@)", names[(int)link->state], jl::ns(link->sentence)] : @"no link";
}

t_size indexOf(NSString *name) {
    return playlist_manager::get()->find_playlist(name.UTF8String, pfc_infinite);
}

t_size countIn(NSString *name) {
    const t_size index = indexOf(name);
    return index == pfc_infinite ? pfc_infinite : playlist_manager::get()->playlist_get_item_count(index);
}

NSString *guidOf(t_size index) {
    return @(pfc::print_guid(playlist_manager_v5::get()->playlist_get_guid(index)).c_str());
}

void remember(NSString *name) {
    const t_size index = indexOf(name);
    if (index != pfc_infinite) g_made[guidOf(index)] = name;
}

// Only what this test made, by GUID.
void removePlaylist(NSString *name) {
    const t_size index = indexOf(name);
    if (index == pfc_infinite || !g_made[guidOf(index)]) return;
    [g_made removeObjectForKey:guidOf(index)];
    TreeModel *tree = [TreeModel shared];
    TreeNode *node = [tree findPlaylistForFoobarName:name];
    playlist_manager::get()->remove_playlist_switch(index);
    if (node) {
        if (node.parent) [node.parent removeChild:node];
        else [tree removeRootNode:node];
        [tree saveToConfig];
        [[NSNotificationCenter defaultCenter] postNotificationName:TreeModelDidChangeNotification object:tree
                                                          userInfo:@{TreeModelChangeTypeKey: @(TreeModelChangeTypeReload)}];
    }
}

void settings(BOOL on) {
    plorg_config::setConfigString(plorg_config::kTraktorCollection, on ? @(g_collection.c_str()) : @"");
    plorg_config::setConfigBool(plorg_config::kTraktorWrite, on);
    plorg_config::setConfigBool(plorg_config::kTraktorSuggest, !on);
    plorg_config::setConfigBool(plorg_config::kTraktorEnabled, on);
    [service() settingsChanged];
}

void finish(BOOL cleanUp) {
    if (cleanUp) {
        for (const LinkInfo &link : [service() links]) if (g_made[jl::ns(link.playlistId)]) playlistLinks().unlink(link.id);
        for (NSString *name in g_made.allValues) removePlaylist(name);
        if ([service() links].empty()) settings(NO);
        else check(NO, @"links are left, the settings stay as they are");
        check(!service().active, @"links are off again");
    }
    logLine(g_failures == 0 ? @"RESULT: PASS" : [NSString stringWithFormat:@"RESULT: FAIL (%d)", g_failures]);
}

std::unique_ptr<NmlDocument> readCopy() {
    std::string err;
    auto bytes = NmlBytes::read(macFiles(), g_collection, err);
    auto doc = bytes ? NmlDocument::parse(bytes, err) : nullptr;
    if (!doc) check(NO, [NSString stringWithFormat:@"the copy can't be read: %s", err.c_str()]);
    return doc;
}

StringList keysOf(const std::string &uuid) {
    auto doc = readCopy();
    const int node = doc ? doc->findPlaylist(uuid) : -1;
    return node < 0 ? StringList() : doc->playlistKeys(node);
}

// As if Traktor had saved it.
BOOL writeCopy(const std::string &text) {
    const std::string temp = g_collection + ".selftest";
    {
        std::ofstream out(temp, std::ios::binary | std::ios::trunc);
        out.write(text.data(), (std::streamsize)text.size());
        if (!out.good()) return NO;
    }
    return rename(temp.c_str(), g_collection.c_str()) == 0;
}

void collect(const RemoteNode &node, std::vector<RemoteNode> &out, size_t &total) {
    if (!node.isFolder) {
        total++;
        if (!node.problem && node.trackCount >= 5 && node.trackCount <= 60) out.push_back(node);
    }
    for (const RemoteNode &child : node.children) collect(child, out, total);
}

void applyReview(std::string linkId, void (^then)(BOOL done, NSString *message)) {
    waitFor(@"a review is there", 30, ^BOOL { return isLink(linkId, LinkState::Suggested); }, ^(BOOL ok) {
        LinkReviewPtr review;
        for (const LinkReviewPtr &r : playlistLinks().reviews()) if (r->linkId == linkId) review = r;
        if (!ok || !review) { then(NO, nil); return; }
        const LinkPreview preview = review->preview(LinkMode::Merge, LinkOrder::Auto);
        logLine([NSString stringWithFormat:@"     review: %@, %zu rows, notes: %@%@", jl::ns(preview.summary), preview.lines->size(),
            jl::ns(jl::text::join(review->notes, " ")), preview.orderConflict ? @", order conflict" : @""]);
        playlistLinks().apply({{review, LinkMode::Merge, LinkOrder::Auto}}, [then](const std::vector<LinkResult> &results) {
            if (results.empty()) then(NO, nil);
            else then(results.front().outcome == LinkOutcome::Done, jl::ns(results.front().message));
        });
    });
}

// --- Phase 1 ---------------------------------------------------------------------

void partThree(NSString *hubA, std::string linkA, NSString *hubB);

// Traktor changes its side: drops the last track.
void partTwo(NSString *hubA, std::string linkA, RemoteNode remoteA, NSString *hubB) {
    StringList keys = keysOf(remoteA.remoteId);
    keys.pop_back();
    NmlEdit edit;
    edit.playlistKeys[remoteA.remoteId] = keys;
    std::string text, err;
    {
        auto doc = readCopy();
        if (!doc || !applyEdit(*doc, edit, text, err) || !writeCopy(text)) { check(NO, @"changing the copy"); finish(YES); return; }
    }
    const t_size before = countIn(hubA);
    playlistLinks().checkNow();
    applyReview(linkA, ^(BOOL done, NSString *message) {
        check(done, [NSString stringWithFormat:@"Traktor's change is taken over: %@", message]);
        check(countIn(hubA) == before - 1, @"the track is gone here too");
        check(isLink(linkA, LinkState::InSync), [@"link A is " stringByAppendingString:describe(linkWithId(linkA))]);
        partThree(hubA, linkA, hubB);
    });
}

// A playlist that is new to Traktor, in a new folder.
void partThree(NSString *hubA, std::string linkA, NSString *hubB) {
    NSString *why = textOrNil(playlistLinks().linkToNew(jl::str(hubB), "plorg self-test", {"plorg self-test folder"}));
    const auto link = [service() linkForPlaylist:hubB];
    if (!check(!why && link.has_value(), [NSString stringWithFormat:@"link to a new playlist %@", why ?: @""])) { finish(YES); return; }
    const std::string linkB = link->id, uuid = link->remoteId;
    applyReview(linkB, ^(BOOL done, NSString *message) {
        check(done, [NSString stringWithFormat:@"the new playlist is written: %@", message]);
        auto doc = readCopy();
        const int node = doc ? doc->findPlaylist(uuid) : -1;
        if (check(node >= 0, @"it is in the collection")) {
            const NmlNode &n = doc->nodes()[(size_t)node], &folder = doc->nodes()[(size_t)n.parent];
            check(n.name == "plorg self-test" && folder.name == "plorg self-test folder", @"in its folder");
            check(n.entryCount == countIn(hubB), @"with all tracks");
        }
        playlistLinks().unlink(linkB);
        check([service() links].size() == 1 && indexOf(hubB) != pfc_infinite, @"unlinking leaves the playlist");
        removePlaylist(hubB);
        [[NSString stringWithFormat:@"2\n%s\n%@\n", g_collection.c_str(), hubA] writeToFile:triggerPath() atomically:YES
                                                                                  encoding:NSUTF8StringEncoding error:nil];
        logLine(@"     phase 1 is done, phase 2 comes at the next start");
        finish(NO);
    });
}

void partOne(RemoteNode remoteA, NSString *hubB) {
    playlistLinks().import(remoteA, {}, true, [remoteA, hubB](const std::optional<std::string> &newName, const std::string &problem) {
        NSString *name = textOrNil(newName), *message = jl::ns(problem);
        if (name) remember(name);
        const auto link = name ? [service() linkForPlaylist:name] : std::nullopt;
        if (!check(link.has_value(), [NSString stringWithFormat:@"import and link: %@", message])) { finish(YES); return; }
        check(link->state == LinkState::InSync, [@"link A is " stringByAppendingString:describe(link)]);

        StringList wanted = keysOf(remoteA.remoteId);
        check(wanted.size() == countIn(name), @"as many tracks on both sides");
        wanted.erase(wanted.begin());
        std::reverse(wanted.begin(), wanted.end());

        const t_size index = indexOf(name);
        auto pm = playlist_manager::get();
        pfc::bit_array_one first(0);
        pm->playlist_remove_items(index, first);
        std::vector<t_size> order;
        for (t_size i = pm->playlist_get_item_count(index); i-- > 0;) order.push_back(i);
        pm->playlist_reorder_items(index, order.data(), order.size());
        const std::string linkA = link->id;
        check(isLink(linkA, LinkState::Waiting), [@"after an edit link A is " stringByAppendingString:describe(linkWithId(linkA))]);
        NSDate *start = [NSDate date];
        waitFor(@"the edit is written by itself", 75, ^BOOL { return isLink(linkA, LinkState::InSync); }, ^(BOOL ok) {
            logLine([NSString stringWithFormat:@"     after %.0f s", -start.timeIntervalSinceNow]);
            check(ok && keysOf(remoteA.remoteId) == wanted, @"Traktor's playlist holds the same, in the same order");
            check(isLink(linkA, LinkState::InSync), @"and it stays in sync");
            if (ok) partTwo(name, linkA, remoteA, hubB);
            else finish(YES);
        });
    });
}

// Finds a Traktor playlist all of whose tracks are here.
void tryImport(std::shared_ptr<const std::vector<RemoteNode>> candidates, size_t at) {
    if (at >= candidates->size() || at >= 40) { check(NO, @"no playlist with all tracks here"); finish(YES); return; }
    NSDate *start = [NSDate date];
    playlistLinks().import((*candidates)[at], {}, false, [=](const std::optional<std::string> &newName, const std::string &problem) {
        const RemoteNode &node = (*candidates)[at];
        NSString *name = textOrNil(newName);
        logLine([NSString stringWithFormat:@"     import %zu: %zu tracks, %.2f s, %@", at, node.trackCount,
            -start.timeIntervalSinceNow, problem.empty() ? @"all found" : jl::ns(problem)]);
        if (name) remember(name);
        if (name && problem.empty()) { partOne(node, name); return; }
        if (name) removePlaylist(name);
        after(0.05, ^{ tryImport(candidates, at + 1); });
    });
}

void phaseOne() {
    if (![service() links].empty() || plorg_config::getConfigBool(plorg_config::kTraktorEnabled, false) ||
        plorg_config::getConfigString(plorg_config::kTraktorCollection, "").length > 0) {
        logLine(@"SKIP links are in use already");
        return;
    }
    settings(YES);
    if (!check(service().active, [NSString stringWithFormat:@"links are on %@", service().problem ?: @""])) { finish(YES); return; }
    logLine([@"     " stringByAppendingString:service().statusText]);
    auto library = library_manager_v4::tryGet();
    waitFor(@"the Media Library is loaded", 180, ^BOOL { return library.is_empty() || library->is_initialized(); }, ^(BOOL ok) {
        if (!ok) { finish(YES); return; }
        NSDate *start = [NSDate date];
        playlistLinks().loadRemote([start](std::shared_ptr<const RemoteNode> root, const std::optional<std::string> &error) {
            const auto candidates = std::make_shared<std::vector<RemoteNode>>();
            size_t total = 0;
            if (root) collect(*root, *candidates, total);
            check(total > 0, [NSString stringWithFormat:@"tree: %zu playlists, %.2f s %@", total, -start.timeIntervalSinceNow, jl::ns(error.value_or(""))]);
            logLine([@"     " stringByAppendingString:service().statusText]);
            check(!playlistLinks().savedRules(), @"no saved folder rules");
            playlistLinks().suggestRules([candidates](const std::vector<FolderRule> &rules, const std::optional<std::string> &problem) {
                check(!problem && !rules.empty(), [NSString stringWithFormat:@"%zu folder rules suggested %@", rules.size(), jl::ns(problem.value_or(""))]);
                tryImport(candidates, 0);
            });
        });
    });
}

// --- Phase 2 ----------------------------------------------------------------------

void phaseTwo(NSString *hubA) {
    if (!check([service() links].size() == 1, @"the link is still there")) { finish(NO); return; }
    const LinkInfo link = [service() links].front();
    const std::string linkA = link.id;
    NSString *playlistId = jl::ns(link.playlistId);
    g_made[playlistId] = hubA;
    check(link.playlistName == jl::str(hubA), @"with its playlist");
    waitFor(@"it is in sync after the restart", 180, ^BOOL { return isLink(linkA, LinkState::InSync); }, ^(BOOL ok) {
        logLine([@"     link A is " stringByAppendingString:describe(linkWithId(linkA))]);
        check(playlistLinks().reviews().empty(), @"nothing to review");
        const t_size index = indexOf(hubA);
        if (!check(ok && index != pfc_infinite, @"the playlist is there")) { finish(YES); return; }
        auto pm = playlist_manager::get();
        NSString *other = [hubA stringByAppendingString:@" renamed"];
        pm->playlist_rename(index, other.UTF8String, strlen(other.UTF8String));
        g_made[playlistId] = other;
        after(1, ^{
            const auto renamed = linkWithId(linkA);
            check(renamed && renamed->playlistName == jl::str(other), @"the link follows a rename");
            removePlaylist(other);
            after(1, ^{
                check(isLink(linkA, LinkState::Broken), [@"without its playlist it is " stringByAppendingString:describe(linkWithId(linkA))]);
                playlistLinks().unlink(linkA);
                finish(YES);
            });
        });
    });
}

} // namespace

void PlorgTraktorSelfTestStart() {
    NSString *trigger = [NSString stringWithContentsOfFile:triggerPath() encoding:NSUTF8StringEncoding error:nil];
    if (!trigger) return;
    [[NSFileManager defaultManager] removeItemAtPath:triggerPath() error:nil];
    NSArray<NSString *> *lines = [trigger componentsSeparatedByString:@"\n"];
    if (lines.count < 2) return;
    g_made = [NSMutableDictionary dictionary];
    g_collection = lines[1].UTF8String;
    logLine([NSString stringWithFormat:@"=== phase %@", lines[0]]);
    if (![lines[1] hasPrefix:@"/"] || [lines[1] rangeOfString:@"Native Instruments"].location != NSNotFound) {
        logLine(@"SKIP this is not a copy of the collection");
        return;
    }
    after(15, ^{
        if ([lines[0] isEqualToString:@"1"]) phaseOne();
        else if ([lines[0] isEqualToString:@"2"] && lines.count > 2) phaseTwo(lines[2]);
    });
}
