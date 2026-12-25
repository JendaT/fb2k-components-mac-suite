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
#include "plorg/TraktorNml.h"
#include "../Core/TraktorSync.h"

#include <cstdio>
#include <fstream>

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

PlorgLinkInfo *linkWithId(NSString *linkId) {
    for (PlorgLinkInfo *link in service().links) if ([link.linkId isEqualToString:linkId]) return link;
    return nil;
}

NSString *describe(PlorgLinkInfo *link) {
    static NSString *const names[] = {@"not checked", @"in sync", @"suggested", @"waiting", @"broken"};
    return link ? [NSString stringWithFormat:@"%@ (%@)", names[link.state], link.sentence] : @"no link";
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
        for (PlorgLinkInfo *link in service().links) if (g_made[link.playlistGUID]) [service() unlink:link.linkId];
        for (NSString *name in g_made.allValues) removePlaylist(name);
        if (service().links.count == 0) settings(NO);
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

StringList keysOf(NSString *uuid) {
    auto doc = readCopy();
    const int node = doc ? doc->findPlaylist(uuid.UTF8String) : -1;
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

void collect(PlorgRemoteNode *node, NSMutableArray<PlorgRemoteNode *> *out, NSUInteger *total) {
    if (!node.isFolder) {
        (*total)++;
        if (!node.problem && node.trackCount >= 5 && node.trackCount <= 60) [out addObject:node];
    }
    for (PlorgRemoteNode *child in node.children) collect(child, out, total);
}

void applyReview(NSString *linkId, void (^then)(PlorgLinkResult *result)) {
    waitFor(@"a review is there", 30, ^BOOL { return linkWithId(linkId).state == PlorgLinkStateSuggested; }, ^(BOOL ok) {
        PlorgLinkReview *review = nil;
        for (PlorgLinkReview *r in service().reviews) if ([r.linkId isEqualToString:linkId]) review = r;
        if (!ok || !review) { then(nil); return; }
        PlorgLinkPreview *preview = [review previewForMode:LinkMode::Merge order:LinkOrder::Auto];
        logLine([NSString stringWithFormat:@"     review: %@, %zu rows, notes: %@%@", preview.summary, (size_t)preview.rows.count,
            [review.notes componentsJoinedByString:@" "], preview.orderConflict ? @", order conflict" : @""]);
        [service() apply:@[[PlorgLinkChoice choiceWithReview:review mode:LinkMode::Merge order:LinkOrder::Auto]]
              completion:^(NSArray<PlorgLinkResult *> *results) { then(results.firstObject); }];
    });
}

// --- Phase 1 ---------------------------------------------------------------------

void partThree(NSString *hubA, NSString *linkA, NSString *hubB);

// Traktor changes its side: drops the last track.
void partTwo(NSString *hubA, NSString *linkA, PlorgRemoteNode *remoteA, NSString *hubB) {
    StringList keys = keysOf(remoteA.remoteId);
    keys.pop_back();
    NmlEdit edit;
    edit.playlistKeys[remoteA.remoteId.UTF8String] = keys;
    std::string text, err;
    {
        auto doc = readCopy();
        if (!doc || !applyEdit(*doc, edit, text, err) || !writeCopy(text)) { check(NO, @"changing the copy"); finish(YES); return; }
    }
    const t_size before = countIn(hubA);
    [service() checkNow];
    applyReview(linkA, ^(PlorgLinkResult *result) {
        check(result && result.outcome == PlorgLinkOutcomeDone, [NSString stringWithFormat:@"Traktor's change is taken over: %@", result.message]);
        check(countIn(hubA) == before - 1, @"the track is gone here too");
        check(linkWithId(linkA).state == PlorgLinkStateInSync, [@"link A is " stringByAppendingString:describe(linkWithId(linkA))]);
        partThree(hubA, linkA, hubB);
    });
}

// A playlist that is new to Traktor, in a new folder.
void partThree(NSString *hubA, NSString *linkA, NSString *hubB) {
    NSString *why = [service() linkPlaylist:hubB toNewPlaylist:@"plorg self-test" inFolder:@[@"plorg self-test folder"]];
    PlorgLinkInfo *link = [service() linkForPlaylist:hubB];
    if (!check(!why && link, [NSString stringWithFormat:@"link to a new playlist %@", why ?: @""])) { finish(YES); return; }
    NSString *linkB = link.linkId, *uuid = link.remoteId;
    applyReview(linkB, ^(PlorgLinkResult *result) {
        check(result && result.outcome == PlorgLinkOutcomeDone, [NSString stringWithFormat:@"the new playlist is written: %@", result.message]);
        auto doc = readCopy();
        const int node = doc ? doc->findPlaylist(uuid.UTF8String) : -1;
        if (check(node >= 0, @"it is in the collection")) {
            const NmlNode &n = doc->nodes()[(size_t)node], &folder = doc->nodes()[(size_t)n.parent];
            check(n.name == "plorg self-test" && folder.name == "plorg self-test folder", @"in its folder");
            check(n.entryCount == countIn(hubB), @"with all tracks");
        }
        [service() unlink:linkB];
        check(service().links.count == 1 && indexOf(hubB) != pfc_infinite, @"unlinking leaves the playlist");
        removePlaylist(hubB);
        [[NSString stringWithFormat:@"2\n%s\n%@\n", g_collection.c_str(), hubA] writeToFile:triggerPath() atomically:YES
                                                                                  encoding:NSUTF8StringEncoding error:nil];
        logLine(@"     phase 1 is done, phase 2 comes at the next start");
        finish(NO);
    });
}

void partOne(PlorgRemoteNode *remoteA, NSString *hubB) {
    [service() importTraktorPlaylist:remoteA toFolder:@[] linked:YES completion:^(NSString *name, NSString *message) {
        if (name) remember(name);
        PlorgLinkInfo *link = name ? [service() linkForPlaylist:name] : nil;
        if (!check(link != nil, [NSString stringWithFormat:@"import and link: %@", message])) { finish(YES); return; }
        check(link.state == PlorgLinkStateInSync, [@"link A is " stringByAppendingString:describe(link)]);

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
        NSString *linkA = link.linkId;
        check(linkWithId(linkA).state == PlorgLinkStateWaiting, [@"after an edit link A is " stringByAppendingString:describe(linkWithId(linkA))]);
        NSDate *start = [NSDate date];
        waitFor(@"the edit is written by itself", 75, ^BOOL { return linkWithId(linkA).state == PlorgLinkStateInSync; }, ^(BOOL ok) {
            logLine([NSString stringWithFormat:@"     after %.0f s", -start.timeIntervalSinceNow]);
            check(ok && keysOf(remoteA.remoteId) == wanted, @"Traktor's playlist holds the same, in the same order");
            check(linkWithId(linkA).state == PlorgLinkStateInSync, @"and it stays in sync");
            if (ok) partTwo(name, linkA, remoteA, hubB);
            else finish(YES);
        });
    }];
}

// Finds a Traktor playlist all of whose tracks are here.
void tryImport(NSArray<PlorgRemoteNode *> *candidates, NSUInteger at) {
    if (at >= candidates.count || at >= 40) { check(NO, @"no playlist with all tracks here"); finish(YES); return; }
    PlorgRemoteNode *node = candidates[at];
    NSDate *start = [NSDate date];
    [service() importTraktorPlaylist:node toFolder:@[] linked:NO completion:^(NSString *name, NSString *message) {
        logLine([NSString stringWithFormat:@"     import %zu: %zu tracks, %.2f s, %@", (size_t)at, (size_t)node.trackCount,
            -start.timeIntervalSinceNow, message.length ? message : @"all found"]);
        if (name) remember(name);
        if (name && message.length == 0) { partOne(node, name); return; }
        if (name) removePlaylist(name);
        after(0.05, ^{ tryImport(candidates, at + 1); });
    }];
}

void phaseOne() {
    if (service().links.count > 0 || plorg_config::getConfigBool(plorg_config::kTraktorEnabled, false) ||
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
        [service() loadTraktorTree:^(PlorgRemoteNode *root, NSString *error) {
            NSMutableArray<PlorgRemoteNode *> *candidates = [NSMutableArray array];
            NSUInteger total = 0;
            if (root) collect(root, candidates, &total);
            check(total > 0, [NSString stringWithFormat:@"tree: %zu playlists, %.2f s %@", (size_t)total, -start.timeIntervalSinceNow, error ?: @""]);
            logLine([@"     " stringByAppendingString:service().statusText]);
            std::vector<FolderRule> saved;
            check(![service() getSavedFolderRules:saved], @"no saved folder rules");
            [service() suggestFolderRules:^(std::vector<FolderRule> rules, NSString *problem) {
                check(!problem && !rules.empty(), [NSString stringWithFormat:@"%zu folder rules suggested %@", rules.size(), problem ?: @""]);
                tryImport(candidates, 0);
            }];
        }];
    });
}

// --- Phase 2 ----------------------------------------------------------------------

void phaseTwo(NSString *hubA) {
    if (!check(service().links.count == 1, @"the link is still there")) { finish(NO); return; }
    PlorgLinkInfo *link = service().links.firstObject;
    NSString *linkA = link.linkId;
    g_made[link.playlistGUID] = hubA;
    check([link.playlistName isEqualToString:hubA], @"with its playlist");
    waitFor(@"it is in sync after the restart", 180, ^BOOL { return linkWithId(linkA).state == PlorgLinkStateInSync; }, ^(BOOL ok) {
        logLine([@"     link A is " stringByAppendingString:describe(linkWithId(linkA))]);
        check(service().reviews.count == 0, @"nothing to review");
        const t_size index = indexOf(hubA);
        if (!check(ok && index != pfc_infinite, @"the playlist is there")) { finish(YES); return; }
        auto pm = playlist_manager::get();
        NSString *other = [hubA stringByAppendingString:@" renamed"];
        pm->playlist_rename(index, other.UTF8String, strlen(other.UTF8String));
        g_made[link.playlistGUID] = other;
        after(1, ^{
            check([linkWithId(linkA).playlistName isEqualToString:other], @"the link follows a rename");
            removePlaylist(other);
            after(1, ^{
                check(linkWithId(linkA).state == PlorgLinkStateBroken, [@"without its playlist it is " stringByAppendingString:describe(linkWithId(linkA))]);
                [service() unlink:linkA];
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
