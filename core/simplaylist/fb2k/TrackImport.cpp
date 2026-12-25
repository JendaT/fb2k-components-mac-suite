//
//  TrackImport.cpp
//  foo_simplaylist_mac
//

#include "TrackImport.h"

#include "SDKGuard.h"
#include "SdkPlaylists.h"
#include "TitleFormatHelper.h"
#include "simplaylist/ImportSorter.h"

#include <SDK/foobar2000.h>

#include <cstdlib>
#include <optional>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

class ImportNotify : public process_locations_notify {
public:
    PlaylistRef m_playlist;
    InsertionPoint m_insertAt;  // nullopt: append, to the list as it is at completion
    bool m_keepOrder;  // the source chose the order; do not re-sort
    pfc::string_list_impl m_paths;  // Keeps paths alive during async operation

    ImportNotify(const PlaylistRef &playlist, InsertionPoint insertAt,
                            bool keepOrder = false)
        : m_playlist(playlist), m_insertAt(insertAt), m_keepOrder(keepOrder) {}

    void on_completion(metadb_handle_list_cref items) override {
        runGuarded("Import completion", [&] {
            if (items.get_count() > 0) {
                auto pm = playlist_manager::get();
                // Looked up now: tabs can move or close while an import runs. Where the tracks go is decided now too,
                // by its lock and count as they are after the read (planImportInsert), and before their order is worked
                // out, which reads tags and edits no playlist.
                const t_size playlist = playlistIndexOf(m_playlist);
                if (playlist == SIZE_MAX) {
                    FB2K_console_formatter() << "[SimPlaylist] The playlist being imported into was removed; "
                                             << items.get_count() << " tracks not added";
                } else if (const std::optional<size_t> insertAt = planImportInsert(
                               m_insertAt, pm->playlist_get_item_count(playlist), lockMaskAt(playlist));
                           !insertAt) {
                    FB2K_console_formatter() << "[SimPlaylist] The playlist being imported into is locked against adding; "
                                             << items.get_count() << " tracks not added";
                } else {
                    metadb_handle_list itemsCopy(items);
                    t_size count = itemsCopy.get_count();
                    metadb_handle_list sortedItems;
                    if (m_keepOrder) {
                        sortedItems = itemsCopy;
                    } else {
                        // Ordering lives in planImportOrder so the
                        // folder and compilation rules (see ImportSorter.h) are unit-tested;
                        // here we only format the titleformat fields it needs.
                        auto albumArtistScript = TitleFormatHelper::compileWithCache("%album artist%");
                        auto albumScript       = TitleFormatHelper::compileWithCache("%album%");
                        auto discNumScript     = TitleFormatHelper::compileWithCache("%discnumber%");
                        auto trackNumScript    = TitleFormatHelper::compileWithCache("%tracknumber%");
                        auto pathScript        = TitleFormatHelper::compileWithCache("%path_sort%");
                        // The folder keeps each dropped folder's tracks together (ImportSorter.h).
                        auto folderScript      = TitleFormatHelper::compileWithCache("$directory_path(%path%)");

                        std::vector<ImportSortKey> keys;
                        keys.reserve(count);
                        for (t_size i = 0; i < count; i++) {
                            auto h = itemsCopy.get_item(i);
                            ImportSortKey k;
                            k.albumArtist = TitleFormatHelper::format(h, albumArtistScript);
                            k.album       = TitleFormatHelper::format(h, albumScript);
                            k.folder      = TitleFormatHelper::format(h, folderScript);
                            k.path        = TitleFormatHelper::format(h, pathScript);
                            std::string discStr  = TitleFormatHelper::format(h, discNumScript);
                            std::string trackStr = TitleFormatHelper::format(h, trackNumScript);
                            // atoi yields 0 for the "?" titleformat emits when a field is absent
                            k.disc  = discStr.empty()  ? 0 : std::atoi(discStr.c_str());
                            k.track = trackStr.empty() ? 0 : std::atoi(trackStr.c_str());
                            keys.push_back(std::move(k));
                        }

                        std::vector<size_t> order = planImportOrder(keys);

                        sortedItems.prealloc(count);
                        for (t_size i : order) {
                            sortedItems.add_item(itemsCopy.get_item(i));
                        }
                    }

                    pm->playlist_undo_backup(playlist);
                    // Clear existing selection before inserting new items
                    pm->playlist_set_selection(playlist, pfc::bit_array_true(), pfc::bit_array_false());
                    // Insert and select only the new items
                    const t_size first =
                        pm->playlist_insert_items(playlist, *insertAt, sortedItems, pfc::bit_array_val(true));
                    // Focus the first inserted item, where the insert says it went; nothing went in at SIZE_MAX
                    if (first != SIZE_MAX) pm->playlist_set_focus_item(playlist, first);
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

}  // namespace

void startTrackImport(const PlaylistRef &playlist, InsertionPoint insertAt, std::vector<ImportSource> sources, bool keepOrder,
                      const NameOrder &nameOrder) {
    if (sources.empty() || playlistIndexOf(playlist) == SIZE_MAX) return;
    auto notify = fb2k::service_new<ImportNotify>(playlist, insertAt, keepOrder);
    for (const ImportSource &source : planImportSources(std::move(sources), keepOrder, nameOrder)) {
        if (source.isWeb) {
            // Its scheme only: a full URL may carry signed query parameters.
            FB2K_console_formatter() << "[SimPlaylist] importing web URL, scheme: "
                                     << (source.scheme.empty() ? "unknown" : source.scheme.c_str());
        }
        notify->m_paths.add_item(source.location.c_str());
    }
    notify->startImport();
}

JL_COMPONENT_END
