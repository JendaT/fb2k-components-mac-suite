//
//  LinkPathsSelfTest.mm
//  foo_plorg_mac
//
//  [plorg linkpaths selftest] TEMPORARY acceptance check of "Store share tracks through the link". Revert the commit
//  that added this file before merging, then run build.sh --regenerate.
//
//  Does nothing without ~/Library/Logs/foobar2000/jl_plorg_linkpaths_selftest.run, which is removed when read. Its
//  line 1 (optional) is the mac-volume id foobar2000 already uses for the mounted share (never an old identity:
//  resolving one can mount the share a second time). Logs next to it, to jl_plorg_linkpaths_selftest.log.
//
//  Turns the option on for the run (link folder: the Mirror SSD share folder, else ~/Music/NAS/music) and puts every
//  setting it touched back as it was; a key that was absent is deleted again. Makes two playlists and removes them,
//  and never activates a playlist. The option-off import is not run, because it would store share tracks under a
//  volume ID again; option off is checked on the translation alone.
//

#include "../fb2k_sdk.h"
#import "../Core/ConfigHelper.h"
#import "../Core/TreeModel.h"
#import "../Core/TreeNode.h"
#import "../UI/PlaylistOrganizerController.h"
#import "../UI/OrganizerPreferencesController.h"
#import "PlorgLinkPaths.h"
#include "../../../../shared/jl_link_paths.h"

#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

void PlorgLinkPathsSelfTestStart();

namespace {

namespace lp = jl_link_paths;

NSString *logFolder() {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/foobar2000"];
}
NSString *triggerPath() {
    return [logFolder() stringByAppendingPathComponent:@"jl_plorg_linkpaths_selftest.run"];
}

int g_failures = 0;
NSMutableDictionary<NSString *, NSString *> *g_made;  // GUID -> name, playlists made here
std::string g_volumeId;                               // from the .run file, may be empty
int g_notifications = 0;
id g_observer = nil;

void logLine(NSString *line) {
    static FILE *file = fopen([logFolder() stringByAppendingPathComponent:@"jl_plorg_linkpaths_selftest.log"].fileSystemRepresentation, "a");
    NSString *text = [NSString stringWithFormat:@"%@ %@", [NSDateFormatter localizedStringFromDate:[NSDate date]
        dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterMediumStyle], line];
    FB2K_console_formatter() << "[plorg linkpaths selftest] " << (line.UTF8String ?: "");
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

NSString *str(const std::string &s) {
    return [[NSString alloc] initWithBytes:s.data() length:s.size() encoding:NSUTF8StringEncoding] ?: @"(not UTF-8)";
}

std::string utf8(NSString *s) {
    const char *u = s.UTF8String;
    return u ? std::string(u) : std::string();
}

bool hasNonASCII(const std::string &s) {
    for (unsigned char c : s) if (c >= 0x80) return true;
    return false;
}

// ---- settings, saved before the run and put back after

struct SavedInt { std::string key; bool present = false; int64_t value = 0; };
struct SavedString { std::string key; bool present = false; std::string value; };

SavedInt saveInt(const std::string &key) {
    auto store = fb2k::configStore::get();
    SavedInt s;
    s.key = key;
    const int64_t a = store->getConfigInt(key.c_str(), INT64_MIN);
    const int64_t b = store->getConfigInt(key.c_str(), INT64_MAX);
    s.present = a == b;  // an absent key returns each fallback
    s.value = a;
    return s;
}

SavedString saveString(const std::string &key) {
    auto store = fb2k::configStore::get();
    SavedString s;
    s.key = key;
    fb2k::stringRef a = store->getConfigString(key.c_str(), "\x01" "absent-a");
    fb2k::stringRef b = store->getConfigString(key.c_str(), "\x01" "absent-b");
    s.present = a.is_valid() && b.is_valid() && strcmp(a->c_str(), b->c_str()) == 0;
    if (s.present) s.value = a->c_str();
    return s;
}

void restore(const SavedInt &s) {
    auto store = fb2k::configStore::get();
    if (s.present) store->setConfigInt(s.key.c_str(), s.value);
    else store->deleteConfigInt(s.key.c_str());
}

void restore(const SavedString &s) {
    auto store = fb2k::configStore::get();
    if (s.present) store->setConfigString(s.key.c_str(), s.value.c_str());
    else store->deleteConfigString(s.key.c_str());
}

std::vector<SavedInt> g_savedInts;
std::vector<SavedString> g_savedStrings;

const std::string kScratchPrefix = "foo_plorg.linkpaths_selftest.";

void saveSettings() {
    g_savedInts = {saveInt(lp::kSharedEnabledKey), saveInt(lp::ownEnabledKey(PlorgLinkPathsPrefix)),
                   saveInt(lp::ownSyncKey(PlorgLinkPathsPrefix)), saveInt(lp::ownEnabledKey(kScratchPrefix)),
                   saveInt(lp::ownSyncKey(kScratchPrefix))};
    g_savedStrings = {saveString(lp::kSharedFolderKey)};
    for (const SavedInt &s : g_savedInts) {
        logLine([NSString stringWithFormat:@"     saved %s = %@", s.key.c_str(),
                 s.present ? [NSString stringWithFormat:@"%lld", (long long)s.value] : @"(absent)"]);
    }
    for (const SavedString &s : g_savedStrings) {
        logLine([NSString stringWithFormat:@"     saved %s = %@", s.key.c_str(), s.present ? str(s.value) : @"(absent)"]);
    }
}

void restoreSettings() {
    for (const SavedInt &s : g_savedInts) restore(s);
    for (const SavedString &s : g_savedStrings) restore(s);
    bool same = true;
    for (const SavedInt &s : g_savedInts) {
        const SavedInt now = saveInt(s.key);
        same = same && now.present == s.present && (!s.present || now.value == s.value);
    }
    for (const SavedString &s : g_savedStrings) {
        const SavedString now = saveString(s.key);
        same = same && now.present == s.present && (!s.present || now.value == s.value);
    }
    check(same, @"every setting the test touched is back as it was (absent keys deleted)");
    // Tell the preferences page and the resolver
    [[NSNotificationCenter defaultCenter] postNotificationName:lp::kChangedNotification object:nil];
}

// ---- playlists made here

t_size indexOf(NSString *name) {
    return playlist_manager::get()->find_playlist(name.UTF8String, pfc_infinite);
}

t_size countIn(NSString *name) {
    const t_size index = indexOf(name);
    return index == pfc_infinite ? 0 : playlist_manager::get()->playlist_get_item_count(index);
}

NSString *guidOf(t_size index) {
    return @(pfc::print_guid(playlist_manager_v5::get()->playlist_get_guid(index)).c_str());
}

NSString *makePlaylist(NSString *base) {
    NSString *name = [NSString stringWithFormat:@"%@ %ld", base, (long)[NSDate date].timeIntervalSince1970];
    auto pm = playlist_manager::get();
    const t_size index = pm->create_playlist(name.UTF8String, pfc_infinite, pfc_infinite);  // not activated
    if (index == pfc_infinite) return nil;
    g_made[guidOf(index)] = name;
    return name;
}

// Only what this test made, by GUID; the tree node goes too.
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

std::vector<std::string> pathsIn(NSString *name) {
    std::vector<std::string> out;
    const t_size index = indexOf(name);
    if (index == pfc_infinite) return out;
    metadb_handle_list items;
    playlist_manager::get()->playlist_get_all_items(index, items);
    for (t_size i = 0; i < items.get_count(); i++) out.push_back(items[i]->get_path());
    return out;
}

metadb_handle_ptr firstIn(NSString *name) {
    metadb_handle_ptr out;
    const t_size index = indexOf(name);
    if (index != pfc_infinite && playlist_manager::get()->playlist_get_item_count(index) > 0) {
        out = playlist_manager::get()->playlist_get_item_handle(index, 0);
    }
    return out;
}

// ---- the sample: a track already stored through the link, preferably with a non-ASCII (NFD) name

struct Sample {
    metadb_handle_ptr handle;  // the stored handle, file://<link>/<rest>
    std::string rest;          // below the link folder
};

Sample findSample(const lp::Link &link) {
    Sample plain, nonASCII;
    const std::string prefix = "file://" + link.folder + "/";
    auto pm = playlist_manager::get();
    const t_size playlists = pm->get_playlist_count();
    for (t_size p = 0; p < playlists && !nonASCII.handle.is_valid(); p++) {
        metadb_handle_list items;
        pm->playlist_get_all_items(p, items);
        for (t_size i = 0; i < items.get_count(); i++) {
            const std::string path = items[i]->get_path();
            if (path.compare(0, prefix.size(), prefix) != 0 || items[i]->get_subsong_index() != 0) continue;
            const std::string rest = path.substr(prefix.size());
            if (rest.find('/') == std::string::npos) continue;  // a folder with it is dropped too
            Sample s{items[i], rest};
            if (hasNonASCII(rest)) { nonASCII = s; break; }
            if (!plain.handle.is_valid()) plain = s;
        }
    }
    return nonASCII.handle.is_valid() ? nonASCII : plain;
}

// ---- the preferences page, light and dark, for screenshots (screencapture -l <window number>)

NSMutableArray<NSWindow *> *g_windows;

void openPrefsWindows() {
    g_windows = [NSMutableArray array];
    for (NSAppearanceName look in @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]) {
        OrganizerPreferencesController *controller = [[OrganizerPreferencesController alloc] init];
        NSScrollView *scroll = (NSScrollView *)controller.view;
        const NSSize page = scroll.documentView.frame.size;
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, page.width, MIN(page.height, 1100))
                                                       styleMask:NSWindowStyleMaskTitled
                                                         backing:NSBackingStoreBuffered
                                                           defer:NO];
        window.releasedWhenClosed = NO;
        window.title = [NSString stringWithFormat:@"plorg self-test (%@)", look];
        window.appearance = [NSAppearance appearanceNamed:look];
        window.contentViewController = controller;
        [window setContentSize:NSMakeSize(page.width, MIN(page.height, 1100))];
        [window setFrameTopLeftPoint:NSMakePoint(40 + 60 * g_windows.count, NSMaxY(NSScreen.mainScreen.visibleFrame) - 20)];
        [window orderFrontRegardless];
        [g_windows addObject:window];
    }
}

void logShot(NSString *state) {
    NSMutableArray<NSString *> *numbers = [NSMutableArray array];
    for (NSWindow *w in g_windows) [numbers addObject:[NSString stringWithFormat:@"%ld", (long)w.windowNumber]];
    logLine([NSString stringWithFormat:@"SHOT %@ light=%@ dark=%@", state, numbers.firstObject ?: @"-",
             numbers.lastObject ?: @"-"]);
}

void closePrefsWindows() {
    for (NSWindow *w in g_windows) [w close];
    g_windows = nil;
}

// ---- the parts

void finish();

void checkLinkStates(const lp::Link &link) {
    logLine(@"--- link folder states: no translation, no wait");
    NSString *tmp = NSTemporaryDirectory();
    struct Case { std::string folder; lp::LinkState want; NSString *what; };
    const std::vector<Case> cases = {
        {"/nonexistent-plorg-selftest/music", lp::LinkState::NotALink, @"missing folder: Not a link."},
        {utf8(tmp), lp::LinkState::NotALink, @"a plain folder: Not a link."},
        {link.roots[0] + "/plorg-selftest", lp::LinkState::NotOnThisMac, @"a folder on the share: on this Mac only"},
        {"", lp::LinkState::NotSet, @"not set"},
    };
    for (const Case &c : cases) {
        const CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        const lp::LinkTarget target = lp::linkTarget(c.folder);
        const lp::Link l = lp::currentLink(c.folder);
        const double ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
        check(target.state == c.want && !l.usable() && ms < 100,
              [NSString stringWithFormat:@"%@ (%@, %.1f ms)", c.what, lp::statusText(target), ms]);
    }
}

void checkSync() {
    logLine(@"--- sync (scratch prefix; the shared value is put back at the end)");
    const char *p = kScratchPrefix.c_str();
    const int before = g_notifications;
    lp::setSync(p, true);
    lp::setEnabled(p, true);
    check(lp::sharedEnabled() && lp::isEnabled(p), @"sync on: ticking sets the shared value");
    lp::setSync(p, false);
    check(lp::ownEnabled(p), @"sync off copies the shared value into its own");
    lp::setEnabled(p, false);
    check(!lp::isEnabled(p) && lp::sharedEnabled(), @"sync off: unticking leaves the shared value alone");
    lp::setSync(p, true);
    check(lp::isEnabled(p) == lp::sharedEnabled() && lp::isEnabled(p), @"sync on again adopts the shared value");
    after(0.2, ^{
        // setters post on main, synchronously when called there
        check(g_notifications - before >= 5, [NSString stringWithFormat:@"each change posted the notification (%d)",
                                                                         g_notifications - before]);
    });
}

// Link and Sample by value from here on: a block keeps a copy of a value, but only the reference of a reference.
void checkMacVolume(lp::Link link, Sample sample, void (^then)(void)) {
    if (g_volumeId.empty()) {
        logLine(@"SKIP mac-volume:// (no volume id in the .run file)");
        then();
        return;
    }
    logLine(@"--- mac-volume:// of the mounted share");
    NSString *location = str("mac-volume://" + g_volumeId + "/" + sample.rest);
    NSString *want = str(link.folder + "/" + sample.rest);
    // The first call can't know the id yet: it stays as it is and is resolved in the background. (An id that
    // doesn't resolve is left to the unit tests: asking foobar2000 for an unknown volume can bring up its dialog.)
    check([PlorgLinkPathsTranslate(@[location]).firstObject isEqualToString:location],
          @"an id not resolved yet stays as it is, without waiting");
    waitFor(@"the share's volume id resolved", 10, ^BOOL {
        return [PlorgLinkPathsTranslate(@[location]).firstObject isEqualToString:want];
    }, ^(BOOL ok) {
        check(ok, @"mac-volume:// of the share comes back through the link, byte for byte");
        then();
    });
}

void checkAlias(const lp::Link &link, const Sample &sample) {
    if (link.roots.size() < 2) {
        logLine(@"SKIP live alias: the share is mounted once (the alias rule is in the unit tests)");
        return;
    }
    NSString *alias = str(link.roots[1] + "/" + sample.rest);
    check([PlorgLinkPathsTranslate(@[alias]).firstObject isEqualToString:str(link.folder + "/" + sample.rest)],
          [NSString stringWithFormat:@"a path on the second mount %@ comes back through the link", str(link.roots[1])]);
}

void dropFolder(lp::Link link, Sample sample) {
    logLine(@"--- Finder drop of the track's folder");
    const std::string dirRest = sample.rest.substr(0, sample.rest.rfind('/'));
    NSString *folder = str(link.roots[0] + "/" + dirRest);
    NSString *name = makePlaylist(@"plorg link-paths selftest folder");
    if (!check(name != nil, @"scratch playlist made")) { finish(); return; }
    check(PlorgImportDroppedPaths(@[folder], name), @"the folder drop starts an import");
    __block t_size last = 0;
    __block int stable = 0;
    waitFor(@"the folder's tracks arrived", 60, ^BOOL {
        const t_size n = countIn(name);
        stable = (n > 0 && n == last) ? stable + 1 : 0;
        last = n;
        return stable >= 8;  // 2 s without change
    }, ^(BOOL ok) {
        const std::string prefix = "file://" + link.folder + "/" + dirRest + "/";
        const std::vector<std::string> paths = pathsIn(name);
        size_t through = 0, volume = 0;
        for (const std::string &p : paths) {
            if (p.compare(0, prefix.size(), prefix) == 0) through++;
            if (p.compare(0, 13, "mac-volume://") == 0) volume++;
        }
        check(ok && !paths.empty() && through == paths.size() && volume == 0,
              [NSString stringWithFormat:@"every track of the folder through the link (%zu of %zu, %zu mac-volume)",
                                         through, paths.size(), volume]);
        removePlaylist(name);
        check(indexOf(name) == pfc_infinite, @"scratch playlist removed");
        finish();
    });
}

void dropFile(lp::Link link, Sample sample) {
    logLine(@"--- Finder drop of one track from the share's own folder");
    NSString *share = str(link.roots[0] + "/" + sample.rest);
    NSString *name = makePlaylist(@"plorg link-paths selftest file");
    if (!check(name != nil, @"scratch playlist made")) { finish(); return; }
    check(PlorgImportDroppedPaths(@[share], name), @"the drop starts an import");
    waitFor(@"the dropped track arrived", 30, ^BOOL { return countIn(name) > 0; }, ^(BOOL ok) {
        metadb_handle_ptr h = firstIn(name);
        const std::string got = h.is_valid() ? std::string(h->get_path()) : std::string();
        const std::string expected = std::string(sample.handle->get_path());  // file://<link>/<rest>
        check(ok && got == expected, [NSString stringWithFormat:@"stored as %@", str(got)]);
        check(got.find("//", 7) == std::string::npos, @"no double slash after file://");
        check(h.is_valid() && h == sample.handle, @"the same metadb handle as the track already in the library");
        check(!hasNonASCII(sample.rest) || got.compare(got.size() - sample.rest.size(), sample.rest.size(), sample.rest) == 0,
              hasNonASCII(sample.rest) ? @"the non-ASCII name is kept byte for byte" : @"(the sample name is ASCII)");
        removePlaylist(name);
        check(indexOf(name) == pfc_infinite, @"scratch playlist removed");
        dropFolder(link, sample);
    });
}

void runOptionOn(lp::Link link, Sample sample, NSString *share, NSString *through);

void run() {
    logLine(@"=== start");
    saveSettings();

    NSString *mirror = plorg_config::getConfigString(plorg_config::kMirrorShareFolder, "");
    NSString *home = NSHomeDirectory();
    std::string folder = lp::normalizeFolderSetting(utf8(mirror.length ? mirror : @"~/Music/NAS/music"), utf8(home));
    const lp::Link link = lp::currentLink(folder);
    if (!link.usable()) {
        logLine([NSString stringWithFormat:@"SKIP the link folder %@ doesn't point anywhere (%@)", str(folder),
                 lp::statusText(lp::linkTarget(folder))]);
        finish();
        return;
    }
    logLine([NSString stringWithFormat:@"     link %@ -> %@ (%zu root%s)", str(link.folder), str(link.roots[0]),
             link.roots.size(), link.roots.size() == 1 ? "" : "s"]);

    const Sample sample = findSample(link);
    if (!sample.handle.is_valid()) {
        logLine(@"SKIP no playlist track is stored through the link");
        finish();
        return;
    }
    logLine([NSString stringWithFormat:@"     sample %@", str(sample.rest)]);
    NSString *share = str(link.roots[0] + "/" + sample.rest);
    NSString *through = str(link.folder + "/" + sample.rest);

    // Option off (as stored before the test, or forced off): nothing changes
    lp::setFolder(link.folder);
    lp::setSync(PlorgLinkPathsPrefix, false);
    lp::setEnabled(PlorgLinkPathsPrefix, false);
    check([PlorgLinkPathsTranslate(@[share]).firstObject isEqualToString:share], @"option off: the path stays as it is");

    // The card, option off then on (the page follows the notification), 12 s each
    openPrefsWindows();
    after(3, ^{ logShot(@"off"); });
    after(12, ^{
        lp::setSync(PlorgLinkPathsPrefix, true);
        lp::setEnabled(PlorgLinkPathsPrefix, true);
        after(3, ^{ logShot(@"on"); });
        after(12, ^{
            closePrefsWindows();
            runOptionOn(link, sample, share, through);
        });
    });
}

void runOptionOn(lp::Link link, Sample sample, NSString *share, NSString *through) {
    // Option on (set above)
    check(lp::activeLink(PlorgLinkPathsPrefix).usable(), @"option on: the link is usable");
    check([PlorgLinkPathsTranslate(@[share]).firstObject isEqualToString:through],
          @"option on: a share path comes back through the link, byte for byte");
    NSString *other = @"/Users/Shared/plorg-selftest.flac";
    check([PlorgLinkPathsTranslate(@[other]).firstObject isEqualToString:other], @"a path off the share stays as it is");
    NSString *fileForm = [@"file://" stringByAppendingString:share];
    check([PlorgLinkPathsTranslate(@[fileForm]).firstObject isEqualToString:through], @"file:// of the share: through the link");

    checkAlias(link, sample);
    checkLinkStates(link);
    checkSync();
    checkMacVolume(link, sample, ^{ dropFile(link, sample); });
}

void finish() {
    closePrefsWindows();
    for (NSString *name in g_made.allValues) removePlaylist(name);
    restoreSettings();
    if (g_observer) [[NSNotificationCenter defaultCenter] removeObserver:g_observer];
    g_observer = nil;
    logLine([NSString stringWithFormat:@"RESULT: %@ (%d failed)", g_failures ? @"FAIL" : @"PASS", g_failures]);
}

} // namespace

void PlorgLinkPathsSelfTestStart() {
    NSString *trigger = [NSString stringWithContentsOfFile:triggerPath() encoding:NSUTF8StringEncoding error:nil];
    if (!trigger) return;
    [[NSFileManager defaultManager] removeItemAtPath:triggerPath() error:nil];
    NSString *first = [[trigger componentsSeparatedByString:@"\n"].firstObject
                       stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    g_volumeId = utf8(first ?: @"");
    g_made = [NSMutableDictionary dictionary];
    g_observer = [[NSNotificationCenter defaultCenter] addObserverForName:jl_link_paths::kChangedNotification
                                                                   object:nil
                                                                    queue:nil
                                                               usingBlock:^(NSNotification *) { g_notifications++; }];
    after(10, ^{ run(); });
}
