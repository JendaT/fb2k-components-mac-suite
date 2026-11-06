//
//  PlaylistImport.mm
//  foo_simplaylist_mac
//
//  See PlaylistImport.h. Moved from SimPlaylistController.
//

#import "PlaylistImport.h"
#import "../Core/ImportSorter.h"
#import "../Core/TitleFormatHelper.h"
#include "SDKGuard.h"
#include "SdkPlaylistHost.h"

#include <cstdlib>
#include <string>
#include <vector>

// =============================================================================
// ASYNC FILE IMPORT (copied from Plorg's working implementation)
// =============================================================================

class SimPlaylistImportNotify : public process_locations_notify {
public:
    simplaylist::PlaylistRef m_playlist;
    t_size m_insertAt;
    bool m_keepOrder;  // the source chose the order; do not re-sort
    pfc::string_list_impl m_paths;  // Keeps paths alive during async operation

    SimPlaylistImportNotify(const simplaylist::PlaylistRef &playlist, t_size insertAt, bool keepOrder = false)
        : m_playlist(playlist), m_insertAt(insertAt), m_keepOrder(keepOrder) {}

    void on_completion(metadb_handle_list_cref items) override {
        simplaylist::runGuarded("Import completion", ^{
            if (items.get_count() > 0) {
                auto pm = playlist_manager::get();
                // Looked up now: tabs can move or close while an import runs.
                const t_size playlist = simplaylist::SdkPlaylistHost().indexOf(m_playlist);
                if (playlist == SIZE_MAX) {
                    FB2K_console_formatter() << "[SimPlaylist] The playlist being imported into was removed; "
                                             << items.get_count() << " tracks not added";
                } else {
                    metadb_handle_list itemsCopy(items);
                    t_size count = itemsCopy.get_count();
                    metadb_handle_list sortedItems;
                    if (m_keepOrder) {
                        sortedItems = itemsCopy;
                    } else {
                        // Ordering lives in the pure simplaylist::planImportOrder so the
                        // compilation rule (see ImportSorter.h) is unit-tested; here we
                        // only format the titleformat fields it needs.
                        auto albumArtistScript = simplaylist::TitleFormatHelper::compileWithCache("%album artist%");
                        auto albumScript       = simplaylist::TitleFormatHelper::compileWithCache("%album%");
                        auto discNumScript     = simplaylist::TitleFormatHelper::compileWithCache("%discnumber%");
                        auto trackNumScript    = simplaylist::TitleFormatHelper::compileWithCache("%tracknumber%");
                        auto pathScript        = simplaylist::TitleFormatHelper::compileWithCache("%path_sort%");

                        std::vector<simplaylist::ImportSortKey> keys;
                        keys.reserve(count);
                        for (t_size i = 0; i < count; i++) {
                            auto h = itemsCopy.get_item(i);
                            simplaylist::ImportSortKey k;
                            k.albumArtist = simplaylist::TitleFormatHelper::format(h, albumArtistScript);
                            k.album       = simplaylist::TitleFormatHelper::format(h, albumScript);
                            k.path        = simplaylist::TitleFormatHelper::format(h, pathScript);
                            std::string discStr  = simplaylist::TitleFormatHelper::format(h, discNumScript);
                            std::string trackStr = simplaylist::TitleFormatHelper::format(h, trackNumScript);
                            // atoi yields 0 for the "?" titleformat emits when a field is absent
                            k.disc  = discStr.empty()  ? 0 : std::atoi(discStr.c_str());
                            k.track = trackStr.empty() ? 0 : std::atoi(trackStr.c_str());
                            keys.push_back(std::move(k));
                        }

                        std::vector<size_t> order = simplaylist::planImportOrder(keys);

                        sortedItems.prealloc(count);
                        for (t_size i : order) {
                            sortedItems.add_item(itemsCopy.get_item(i));
                        }
                    }

                    pm->playlist_undo_backup(playlist);
                    // Clear existing selection before inserting new items
                    pm->playlist_set_selection(playlist, pfc::bit_array_true(), pfc::bit_array_false());
                    // Insert and select only the new items
                    pm->playlist_insert_items(playlist, m_insertAt, sortedItems, pfc::bit_array_val(true));
                    // Set focus to first inserted item
                    pm->playlist_set_focus_item(playlist, m_insertAt);
                }
            }
        });
    }

    void on_aborted() override {}

    void startImport() {
        if (m_paths.get_count() == 0) return;

        pfc::list_t<const char*> pathPtrs;
        for (t_size i = 0; i < m_paths.get_count(); i++) {
            pathPtrs.add_item(m_paths[i]);
        }

        playlist_incoming_item_filter_v2::get()->process_locations_async(
            pathPtrs,
            playlist_incoming_item_filter_v2::op_flag_no_filter |
            playlist_incoming_item_filter_v2::op_flag_delay_ui |
            playlist_incoming_item_filter_v2::op_flag_background,
            nullptr, nullptr, nullptr,
            this
        );
    }
};

namespace simplaylist {

void importURLsAsync(const PlaylistRef &playlist, t_size insertAt, NSArray<NSURL*>* urls, bool keepOrder) {
    if (urls.count == 0) return;
    if (!SdkPlaylistHost().exists(playlist)) return;

    // Sort URLs by filename (last path component) for proper track ordering
    // Files are typically named with track numbers (e.g., "01 - Song.mp3")
    NSArray<NSURL*>* sortedURLs = keepOrder ? urls : [urls sortedArrayUsingComparator:^NSComparisonResult(NSURL* a, NSURL* b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];

    auto notify = fb2k::service_new<SimPlaylistImportNotify>(playlist, insertAt, keepOrder);

    for (NSURL* url in sortedURLs) {
        // Scheme-less absolute path: a file, and absoluteString would stay percent-encoded.
        BOOL schemelessPath = (url.scheme.length == 0 && [url.path hasPrefix:@"/"]);
        if (url.isFileURL || schemelessPath) {
            // File URL - use path
            NSString* path = url.path;
            if (path && path.length > 0) {
                notify->m_paths.add_item([path UTF8String]);
            }
        } else {
            // Web URL (e.g., soundcloud://, mixcloud://) - use full URL string
            NSString* urlString = url.absoluteString;
            if (urlString && urlString.length > 0) {
                // Log scheme only — full URLs may carry signed query parameters
                FB2K_console_formatter() << "[SimPlaylist] importing web URL, scheme: "
                                         << (url.scheme.UTF8String ?: "unknown");
                notify->m_paths.add_item([urlString UTF8String]);
            }
        }
    }

    notify->startImport();
}

void importFb2kPathsAsync(const PlaylistRef &playlist, t_size insertAt, NSArray<NSString*>* fb2kPaths) {
    if (fb2kPaths.count == 0) return;
    if (!SdkPlaylistHost().exists(playlist)) return;

    // Sort paths by filename for proper track ordering
    NSArray<NSString*>* sortedPaths = [fb2kPaths sortedArrayUsingComparator:^NSComparisonResult(NSString* a, NSString* b) {
        return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
    }];

    auto notify = fb2k::service_new<SimPlaylistImportNotify>(playlist, insertAt);

    for (NSString* path in sortedPaths) {
        if (path && path.length > 0) {
            // Pass foobar2000 native paths directly (file://, mac-volume://, etc.)
            notify->m_paths.add_item([path UTF8String]);
        }
    }

    notify->startImport();
}

}  // namespace simplaylist
