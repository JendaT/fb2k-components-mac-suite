//
//  TidalSaveMenu.mm
//  foo_jl_tidal_mac
//
//  Playlist context-menu commands "Save to library (music.hq)", "Save to
//  folder..." and "Save to intake folder". Personal feature: hidden unless
//  the tidal.TI_download_on gate is set in the fb2k config store
//  (docs/hidden-options.md) and the selection contains at least one
//  tidal:// track. The library command also needs a library root configured
//  in preferences and the intake command an income folder; the folder
//  command asks for a destination instead, for when the music.hq layout is
//  not where the album belongs. Hands the selected track IDs to
//  JLTidalLibrarySaver, which runs in the background.
//
//  "Save to intake folder" also points the playlist rows at the saved files
//  as each one is ready, so the playlist plays the local copy and intake
//  colours it after the next intake scan.
//

#import "TidalSaveMenu.h"
#import <AppKit/AppKit.h>
#include <map>
#include <string>
#import "../Core/DownloadLink.h"
#include "../fb2k_sdk.h"
#include "../Core/TidalNamespace.h"
#include "tidal/fb2k/TidalConfig.h"

// The folder picker's "no album folders" checkbox: keeps the panel's
// message in step with it.
@interface JLTidalFlatToggle : NSObject
@property (nonatomic, weak) NSOpenPanel *panel;
@property (nonatomic) NSUInteger trackCount;
- (void)update:(NSButton *)sender;
@end

@implementation JLTidalFlatToggle
- (void)update:(NSButton *)sender {
    BOOL flat = sender.state == NSControlStateValueOn;
    if (self.trackCount == 1) {
        self.panel.message = flat ? @"Choose the folder to save the track into"
                                  : @"Choose the folder to save the track's album folder into";
    } else {
        self.panel.message = flat
            ? [NSString stringWithFormat:@"Choose the folder to save %lu tracks into, without album folders",
               (unsigned long)self.trackCount]
            : [NSString stringWithFormat:@"Choose the folder to save the album folders of %lu tracks into",
               (unsigned long)self.trackCount];
    }
}
@end

NSArray<NSString *> *JLTidalSaveKeysFromHandles(metadb_handle_list_cref data) {
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (t_size i = 0; i < data.get_count(); i++) {
        metadb_handle_ptr item = data.get_item(i);
        if (item.is_empty()) continue;
        NSString *key = [JLTidalDownloadLink saveKeyForPath:[NSString stringWithUTF8String:item->get_path()]];
        if (!key || [seen containsObject:key]) continue;
        [seen addObject:key];
        [keys addObject:key];
    }
    return keys;
}

JLTidalSwapContext *JLTidalCaptureSwapContext(metadb_handle_list_cref data) {
    // Exact selected paths -> save key. Every spelling counts: the key
    // dedupe above merges spellings, and each one is a row to swap.
    std::map<std::string, NSString *> keyByPath;
    for (t_size i = 0; i < data.get_count(); i++) {
        metadb_handle_ptr item = data.get_item(i);
        if (item.is_empty()) continue;
        const char *path = item->get_path();
        NSString *key = [JLTidalDownloadLink saveKeyForPath:[NSString stringWithUTF8String:path]];
        if (key) keyByPath[path] = key;
    }
    if (keyByPath.empty()) return nil;

    playlist_manager_v5::ptr pm5;
    if (!playlist_manager_v5::tryGet(pm5)) return nil;
    auto pm = playlist_manager::get();
    const t_size active = pm->get_active_playlist();
    if (active == SIZE_MAX) return nil;

    NSMutableDictionary<NSString *, NSMutableSet<NSString *> *> *pathsByKey = [NSMutableDictionary dictionary];
    const t_size count = pm->playlist_get_item_count(active);
    for (t_size i = 0; i < count; i++) {
        metadb_handle_ptr item = pm->playlist_get_item_handle(active, i);
        if (item.is_empty()) continue;
        auto it = keyByPath.find(item->get_path());
        if (it == keyByPath.end()) continue;
        NSMutableSet<NSString *> *paths = pathsByKey[it->second];
        if (!paths) {
            paths = [NSMutableSet set];
            pathsByKey[it->second] = paths;
        }
        [paths addObject:[NSString stringWithUTF8String:it->first.c_str()]];
    }
    if (pathsByKey.count == 0) return nil;

    const GUID guid = pm5->playlist_get_guid(active);
    JLTidalSwapContext *context = [[JLTidalSwapContext alloc] init];
    context.playlistGUID = [NSData dataWithBytes:&guid length:sizeof(guid)];
    context.pathsByKey = pathsByKey;
    return context;
}

namespace {

// {D4B7A1C2-9E35-4F6B-8A21-3C5D7E90F412}
static const GUID g_saveToLibraryGUID =
    { 0xd4b7a1c2, 0x9e35, 0x4f6b, { 0x8a, 0x21, 0x3c, 0x5d, 0x7e, 0x90, 0xf4, 0x12 } };
// {6E2F9B14-7C3A-4D85-B1E0-5A8C2F4D9E37}
static const GUID g_saveToFolderGUID =
    { 0x6e2f9b14, 0x7c3a, 0x4d85, { 0xb1, 0xe0, 0x5a, 0x8c, 0x2f, 0x4d, 0x9e, 0x37 } };
// {4B497995-B558-450C-8013-94AA7F70F6B1}
static const GUID g_saveToIntakeGUID =
    { 0x4b497995, 0xb558, 0x450c, { 0x80, 0x13, 0x94, 0xaa, 0x7f, 0x70, 0xf6, 0xb1 } };

enum : unsigned { kItemLibrary = 0, kItemFolder = 1, kItemIntake = 2, kItemCount = 3 };

// Asks where to save, and whether without album folders (remembered in
// tidal.save_flat). Opens at the last folder used, else the library root.
// nil when cancelled.
static NSString *chooseDestinationFolder(NSUInteger trackCount, BOOL *outFlat) {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.canCreateDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.prompt = @"Save Here";

    JLTidalFlatToggle *toggle = [[JLTidalFlatToggle alloc] init];
    toggle.panel = panel;
    toggle.trackCount = trackCount;
    NSButton *flatBox = [NSButton checkboxWithTitle:@"Put all tracks directly in this folder (no album folders)"
                                             target:toggle
                                             action:@selector(update:)];
    flatBox.state = tidal::TidalConfig::isSaveFlat() ? NSControlStateValueOn : NSControlStateValueOff;
    [flatBox sizeToFit];
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, NSWidth(flatBox.frame) + 40,
                                                                 NSHeight(flatBox.frame) + 16)];
    [flatBox setFrameOrigin:NSMakePoint(20, 8)];
    [accessory addSubview:flatBox];
    panel.accessoryView = accessory;
    panel.accessoryViewDisclosed = YES;
    [toggle update:flatBox];

    std::string start = tidal::TidalConfig::getLastSaveFolder();
    if (start.empty()) start = tidal::TidalConfig::getLibraryRoot();
    if (!start.empty()) {
        panel.directoryURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:start.c_str()]
                                        isDirectory:YES];
    }

    NSModalResponse response = [panel runModal];
    // The checkbox is remembered even when the panel is cancelled; a
    // deliberate click on it is a preference either way.
    const bool flat = flatBox.state == NSControlStateValueOn;
    tidal::TidalConfig::setSaveFlat(flat);
    if (response != NSModalResponseOK || panel.URL.path.length == 0) return nil;
    NSString *folder = panel.URL.path;
    tidal::TidalConfig::setLastSaveFolder(std::string(folder.UTF8String));
    if (outFlat) *outFlat = flat;
    return folder;
}

class TidalSaveMenu : public contextmenu_item_simple {
public:
    unsigned get_num_items() override { return kItemCount; }

    void get_item_name(unsigned p_index, pfc::string_base &out) override {
        switch (p_index) {
            case kItemFolder: out = "Save to folder..."; break;
            case kItemIntake: out = "Save to intake folder"; break;
            default: out = "Save to library (music.hq)"; break;
        }
    }

    GUID get_item_guid(unsigned p_index) override {
        switch (p_index) {
            case kItemFolder: return g_saveToFolderGUID;
            case kItemIntake: return g_saveToIntakeGUID;
            default: return g_saveToLibraryGUID;
        }
    }

    bool get_item_description(unsigned p_index, pfc::string_base &out) override {
        switch (p_index) {
            case kItemFolder:
                out = "Downloads the selected TIDAL tracks into a folder you choose, "
                      "one \"Artist [YYYY] Album\" folder per album.";
                break;
            case kItemIntake:
                out = "Downloads the selected TIDAL tracks into the intake folder set in "
                      "preferences, one \"Artist [YYYY] Album\" folder per album, and points "
                      "their playlist entries at the saved files.";
                break;
            default:
                out = "Downloads the selected TIDAL tracks into the configured library "
                      "folder using the music.hq genre/artist/release layout.";
                break;
        }
        return true;
    }

    GUID get_parent() override { return contextmenu_groups::root; }

    bool context_get_display(unsigned p_index, metadb_handle_list_cref p_data,
                             pfc::string_base &p_out, unsigned &p_displayflags,
                             const GUID &p_caller) override {
        if (!tidal::TidalConfig::isDownloadFeatureEnabled()) return false;
        // The library and intake commands need their folder; the folder
        // command asks.
        if (p_index == kItemLibrary && tidal::TidalConfig::getLibraryRoot().empty()) return false;
        if (p_index == kItemIntake && tidal::TidalConfig::getIncomeFolder().empty()) return false;

        @autoreleasepool {
            NSArray<NSString *> *ids = JLTidalSaveKeysFromHandles(p_data);
            if (ids.count == 0) return false;
            if (ids.count > 1) {
                const char *suffix = " tracks to library (music.hq)";
                if (p_index == kItemFolder) suffix = " tracks to folder...";
                if (p_index == kItemIntake) suffix = " tracks to intake folder";
                p_out << "Save " << (unsigned)ids.count << suffix;
            } else {
                get_item_name(p_index, p_out);
            }
        }
        return true;
    }

    void context_command(unsigned p_index, metadb_handle_list_cref p_data, const GUID &) override {
        @autoreleasepool {
            NSArray<NSString *> *ids = JLTidalSaveKeysFromHandles(p_data);
            if (ids.count == 0) return;
            JLTidalLibrarySaver *saver = [JLTidalLibrarySaver shared];
            switch (p_index) {
                case kItemFolder: {
                    BOOL flat = NO;
                    NSString *folder = chooseDestinationFolder(ids.count, &flat);
                    if (!folder) return;
                    JLTidalSaveOptions *options = [[JLTidalSaveOptions alloc] init];
                    options.target = JLTidalSaveTargetFolder;
                    options.flat = flat;
                    [saver saveTrackIDs:ids toFolder:folder options:options];
                    return;
                }
                case kItemIntake: {
                    std::string income = tidal::TidalConfig::getIncomeFolder();
                    if (income.empty()) return;
                    JLTidalSaveOptions *options = [[JLTidalSaveOptions alloc] init];
                    options.target = JLTidalSaveTargetIntake;
                    // Captured now, while the selection and the active
                    // playlist are the ones the user acted on.
                    options.swap = JLTidalCaptureSwapContext(p_data);
                    [saver saveTrackIDs:ids
                               toFolder:[NSString stringWithUTF8String:income.c_str()]
                                options:options];
                    return;
                }
                default:
                    [saver saveTrackIDs:ids];
                    return;
            }
        }
    }
};

FB2K_SERVICE_FACTORY(TidalSaveMenu);

} // anonymous namespace
