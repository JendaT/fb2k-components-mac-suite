#include "queue_manager/fb2k/QueueActions.h"
#include "queue_manager/QueueReorderPlanner.h"
#include "queue_manager/fb2k/QueueOperations.h"
#include "queue_manager/fb2k/StopAfterQueue.h"
JL_COMPONENT_BEGIN(queue_manager)

namespace {

// The SDK can't reorder the queue: it's emptied and filled again.
void rebuild(const std::vector<t_playback_queue_item>& contents, const std::vector<std::size_t>& order, PanelReload& panel) {
    panel.rebuild([&] { queue_ops::rebuildInOrder(contents, order); },
                  [] { console::error("[Queue Manager] Queue rebuild failed mid-reorder"); });
}

// Has foobar2000 read the links, puts the tracks into the playlist and queues them from there
class QueueDropNotify : public process_locations_notify {
public:
    QueueDropNotify(std::vector<std::string> links, t_size playlistIndex, t_size insertAt)
        : m_links(std::move(links)), m_playlistIndex(playlistIndex), m_insertAt(insertAt) {}

    void startImport() {
        pfc::list_t<const char*> paths;
        for (const std::string& link : m_links) paths.add_item(link.c_str());
        playlist_incoming_item_filter_v2::get()->process_locations_async(
            paths,
            playlist_incoming_item_filter_v2::op_flag_no_filter | playlist_incoming_item_filter_v2::op_flag_delay_ui,
            nullptr, nullptr, nullptr,
            this);
    }

    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() > 0) {
            auto pm = playlist_manager::get();
            if (m_playlistIndex < pm->get_playlist_count()) {
                pm->playlist_undo_backup(m_playlistIndex);
                pm->playlist_insert_items(m_playlistIndex, m_insertAt, items, pfc::bit_array_val(true));
                for (t_size i = 0; i < items.get_count(); i++) {
                    pm->queue_add_item_playlist(m_playlistIndex, m_insertAt + i);
                }
            }
        }
    }
    void on_aborted() override {}

private:
    const std::vector<std::string> m_links;                        // foobar2000 gets pointers into it
    const t_size m_playlistIndex;
    const t_size m_insertAt;
};

}

std::vector<QueueEntry> readQueue() {
    const char* const titleFormat = findColumn(kColumnArtistTitle)->titleFormat;
    std::vector<QueueEntry> entries;
    for (const t_playback_queue_item& item : queue_ops::getContentsVector()) {
        entries.push_back({item.m_handle, {queue_ops::formatItem(item, titleFormat).c_str(), queue_ops::formatDuration(item).c_str()}});
    }
    return entries;
}

void playEntry(const std::vector<QueueEntry>& shown, std::size_t index, PanelReload& panel) {
    if (index >= shown.size()) return;

    // fb2k flushes the whole queue when a track is started directly, so
    // move the item to the front and let playback take it from the queue.
    // The rest of the queue stays, and Stop After Queue sees a normal advance.
    const auto contents = queue_ops::getContentsVector();
    if (index >= contents.size() || contents[index].m_handle != shown[index].track) return;

    const auto order = planMove(contents.size(), {index}, 0);
    if (!order.empty()) rebuild(contents, order, panel);           // empty when the item is already first

    queue_ops::playQueueFront();
}

bool moveRows(const std::vector<std::size_t>& rows, std::size_t before, PanelReload& panel) {
    if (rows.empty()) return false;
    const auto contents = queue_ops::getContentsVector();
    const auto order = planMove(contents.size(), rows, before);
    if (order.empty()) return false;
    rebuild(contents, order, panel);
    return true;
}

bool insertRows(const PlaylistRows& dragged, std::size_t before, PanelReload& panel) {
    const auto playlist = dragged.source(queue_ops::playlistCount(), queue_ops::activePlaylist());
    if (!playlist) {
        if (dragged.playlist) console::error("[Queue Manager] Drop references nonexistent playlist");
        return false;
    }
    const auto items = dragged.below(queue_ops::playlistItemCount(*playlist));
    if (items.empty()) return false;

    panel.rebuild([&] { queue_ops::insertFromPlaylist(queue_ops::getContentsVector(), before, *playlist, items); },
                  [] { console::error("[Queue Manager] Queue rebuild failed mid-insert"); });
    return true;
}

bool insertTracks(const std::optional<drag::OrderedDrop>& dragged, std::size_t before, PanelReload& panel) {
    if (!dragged || dragged->locations.empty()) {
        console::error("[Queue Manager] The drag has no tracks to queue");
        return false;
    }
    bool queued = false;
    panel.rebuild([&] {
        std::vector<metadb_handle_ptr> tracks;
        const auto db = metadb::get();
        for (std::size_t i = 0; i < dragged->locations.size(); ++i) {
            metadb_handle_ptr track = db->handle_create(dragged->locations[i].c_str(), dragged->subsongs[i]);
            if (track.is_valid()) tracks.push_back(std::move(track));
        }
        queue_ops::insertHandles(queue_ops::getContentsVector(), before, tracks);
        queued = !tracks.empty();
    }, [] { console::error("[Queue Manager] Queue rebuild failed mid-insert"); });
    return queued;
}

bool queueLinks(std::string_view text) {
    std::vector<std::string> links = trackLinks(text);
    if (links.empty()) return false;

    auto pm = playlist_manager::get();
    t_size playlist = pm->get_active_playlist();
    if (playlist == SIZE_MAX) {
        playlist = pm->create_playlist("Tidal", SIZE_MAX, SIZE_MAX);
        pm->set_active_playlist(playlist);
    }

    const std::size_t count = links.size();
    fb2k::service_new<QueueDropNotify>(std::move(links), playlist, pm->playlist_get_item_count(playlist))->startImport();

    console::info(("[Queue Manager] Queuing " + std::to_string(count) + " track(s) from Tidal").c_str());
    return true;
}

void refuseFiles() {
    console::info("[Queue Manager] File drop not yet implemented - use 'Add to Playback Queue' from context menu");
}

void runMenuCommand(int id) {
    if (id == MenuStopAfterQueue) stop_after_queue::setEnabled(!stop_after_queue::isEnabled());
    else if (id == MenuOnlyOnce) stop_after_queue::setOnlyOnce(!stop_after_queue::isOnlyOnce());
}

JL_COMPONENT_END
