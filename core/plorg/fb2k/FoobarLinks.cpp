//
//  FoobarLinks.cpp
//  foo_plorg
//

#include "plorg/fb2k/FoobarLinks.h"

#include "fb2k/SdkServices.h"
#include "plorg/TraktorSync.h"

#include <SDK/foobar2000.h>

#include <atomic>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

std::vector<std::string> valuesOf(const file_info &info, const char *field) {
    std::vector<std::string> out;
    const t_size index = info.meta_find(field);
    if (index == pfc::infinite_size) return out;
    for (t_size i = 0; i < info.meta_enum_value_count(index); i++) out.emplace_back(info.meta_enum_value(index, i));
    return out;
}

struct Tracks final : HubTracks {
    metadb_handle_list handles;

    size_t count() const override { return handles.get_count(); }
    TrackPlace place(size_t i) const override { return {handles[i]->get_path(), handles[i]->get_subsong_index()}; }
    bool hasInfo(size_t i) const override { return handles[i]->is_info_loaded_async(); }
    std::optional<TrackInfo> info(size_t i) const override {
        metadb_info_container::ptr container;
        if (!handles[i]->get_info_ref(container) || container.is_empty()) return std::nullopt;
        const file_info &info = container->info();
        return TrackInfo{valuesOf(info, "ARTIST"), valuesOf(info, "TITLE"),          valuesOf(info, "ALBUM"),
                         valuesOf(info, "ISRC"),   valuesOf(info, "TIDAL_TRACK_ID"), info.get_length()};
    }
};

class FoobarHub final : public LinkHub {
public:
    explicit FoobarHub(std::shared_ptr<Executor> executor) : executor_(std::move(executor)) {}

    bool libraryReady() override {
        const auto library = library_manager_v4::tryGet();
        return library.is_empty() || library->is_initialized();
    }
    HubTracksPtr library() override {
        const auto out = make();
        library_manager::get()->get_all_items(out->handles);
        return out;
    }
    HubTracksPtr tracks(size_t playlist) override {
        const auto out = make();
        playlist_manager::get()->playlist_get_all_items(playlist, out->handles);
        return out;
    }
    std::optional<HubTracksPtr> tracksAt(const std::vector<TrackPlace> &places) override {
        const auto out = make();
        const auto database = metadb::get();
        for (const TrackPlace &place : places) {
            metadb_handle_ptr handle;
            database->handle_create(handle, make_playable_location(place.location.c_str(), place.subsong));
            if (handle.is_empty()) return std::nullopt;
            out->handles.add_item(handle);
        }
        return out;
    }
    void loadTags(const HubTracks &tracks, const std::vector<size_t> &rows) override {
        metadb_handle_list handles;
        for (const size_t row : rows) handles.add_item(handlesOf(tracks)[row]);
        if (handles.get_count() == 0) return;
        metadb_io_v2::get()->load_info_async(handles, metadb_io::load_info_default, core_api::get_main_window(),
                                             metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui | metadb_io_v2::op_flag_no_errors |
                                                 metadb_io_v2::op_flag_silent,
                                             nullptr);
    }

    bool locked(size_t playlist) override {
        constexpr t_uint32 needed = playlist_lock::filter_add | playlist_lock::filter_remove | playlist_lock::filter_reorder;
        const auto playlists = playlist_manager::get();
        return playlists->playlist_lock_is_present(playlist) && (playlists->playlist_lock_get_filter_mask(playlist) & needed) != 0;
    }
    void backUp(size_t playlist) override { playlist_manager::get()->playlist_undo_backup(playlist); }
    bool remove(size_t playlist, const std::vector<size_t> &rows) override {
        const auto playlists = playlist_manager::get();
        pfc::bit_array_bittable mask(playlists->playlist_get_item_count(playlist));
        for (const size_t row : rows) mask.set(row, true);
        return playlists->playlist_remove_items(playlist, mask);
    }
    bool insert(size_t playlist, size_t position, const HubTracks &tracks) override {
        return playlist_manager::get()->playlist_insert_items(playlist, position, handlesOf(tracks), pfc::bit_array_false()) != pfc::infinite_size;
    }
    bool reorder(size_t playlist, const std::vector<size_t> &order) override {
        return playlist_manager::get()->playlist_reorder_items(playlist, order.data(), order.size());
    }

    std::string nativePath(const std::string &location) override {
        try {
            pfc::string8 path;
            if (filesystem::g_get_native_path(location.c_str(), path)) return path.c_str();
        } catch (...) {  // its disk is gone
        }
        return "";
    }

    void quit() override { quit_->store(true); }

private:
    static const metadb_handle_list &handlesOf(const HubTracks &tracks) { return static_cast<const Tracks &>(tracks).handles; }

    // A worker may be the last to hold it.
    std::shared_ptr<Tracks> make() const {
        return {new Tracks, [executor = executor_, quit = quit_](Tracks *tracks) {
            executor->postMain([tracks, quit] {
                if (!quit->load()) delete tracks;
            });
        }};
    }

    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<std::atomic<bool>> quit_ = std::make_shared<std::atomic<bool>>(false);
};

class plorg_links_library_callback : public library_callback_v2 {
public:
    void on_items_added(metadb_handle_list_cref) override { changed(); }
    void on_items_removed(metadb_handle_list_cref) override { changed(); }
    // Tags only matter for finding TIDAL tracks' local files. They change all
    // the time, e.g. with play counts, so that alone starts nothing.
    void on_items_modified(metadb_handle_list_cref) override { tagsChanged(); }
    void on_items_modified_v2(metadb_handle_list_cref, metadb_io_callback_v2_data &) override { tagsChanged(); }
    void on_library_initialized() override {
        fb2kx::guarded("[Plorg] Exception in on_library_initialized", [] { linkEngine().libraryLoaded(); });
    }

private:
    static void changed() {
        fb2kx::guarded("[Plorg] Exception in on_library_changed", [] { linkEngine().libraryChanged(); });
    }
    static void tagsChanged() {
        fb2kx::guarded("[Plorg] Exception in on_library_changed", [] { linkEngine().libraryTagsChanged(); });
    }
};

FB2K_SERVICE_FACTORY(plorg_links_library_callback);

} // namespace

std::shared_ptr<LinkHub> makeLinkHub(std::shared_ptr<Executor> executor) {
    return std::make_shared<FoobarHub>(std::move(executor));
}

void tellReplaced(LinkEngine &engine, size_t playlist, const ReplacedItems &items) {
    if (!engine.isLinked(playlist)) return;
    const auto native = [](const metadb_handle_ptr &track) { return hubNative(track->get_path(), track->get_subsong_index()); };
    Replacements replaced;
    for (t_size i = 0; i < items.get_count(); i++) replaced.emplace_back(native(items[i].m_old), native(items[i].m_new));
    engine.itemsReplaced(playlist, replaced);
}

JL_COMPONENT_END
