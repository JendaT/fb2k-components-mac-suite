#include "biography/fb2k/ArtistWatch.h"
#include "common/Text.h"
#include "fb2k/SdkServices.h"
JL_COMPONENT_BEGIN(biography)
namespace {
std::string decoded(const char* s) { return s ? text::decodeLikeNSString(s).value_or("") : std::string(); }

TagReader tagsOf(const file_info& info) {
    std::vector<Tag> tags;
    for (t_size i = 0; i < info.meta_get_count(); ++i) {
        Tag tag{decoded(info.meta_enum_name(i)), {}};
        for (t_size v = 0; v < info.meta_enum_value_count(i); ++v) tag.values.push_back(decoded(info.meta_enum_value(i, v)));
        tags.push_back(std::move(tag));
    }
    return readerOf(std::move(tags));
}

std::optional<ArtistQuery> queryOf(const metadb_handle_ptr& track) {
    metadb_info_container::ptr info;
    if (!track.is_valid() || !track->get_info_ref(info) || !info.is_valid()) return std::nullopt;
    return artistQuery(tagsOf(info->info()));
}
}

std::optional<ArtistQuery> ArtistWatch::artist(Follow follow) {
    std::optional<ArtistQuery> found;
    fb2kx::guarded("[Biography] Exception while reading a track", [&] {
        if (!looked_) {                                            // it was there before anything was reported, so the playing track is newer
            looked_ = true;
            metadb_handle_list tracks;
            ui_selection_manager_v2::get()->get_selection(tracks, ui_selection_manager_v2::flag_no_now_playing);
            look(tracks);
        }
        switch (shownTrack(follow, selected_.is_valid(), playing_.is_valid(), selectionIsNewer_)) {
            case Shown::Selection: found = queryOf(selected_); break;
            case Shown::Playing: found = stream_ ? stream_ : queryOf(playing_); break;
            case Shown::Nothing: break;
        }
    });
    return found;
}

void ArtistWatch::playing(metadb_handle_ptr track) {
    if (quit_) return;
    playing_ = track;
    stream_.reset();
    selectionIsNewer_ = false;
    tell();
}

void ArtistWatch::stopped(bool anotherFollows) {
    playing_.release();
    stream_.reset();
    if (!anotherFollows) tell();
}

void ArtistWatch::streamSays(const file_info& info) {
    ArtistQuery now = streamQuery(tagsOf(info));
    if (stream_ == now) return;
    stream_ = std::move(now);
    selectionIsNewer_ = false;
    tell();
}

void ArtistWatch::edited(metadb_handle_list_cref tracks) {
    const auto has = [&](const metadb_handle_ptr& track) { return track.is_valid() && metadb_handle_list_helper::bsearch_by_pointer(tracks, track) != pfc::infinite_size; };
    if (has(playing_) || has(selected_)) tell();
}

void ArtistWatch::selected(metadb_handle_list_cref tracks) {
    if (quit_ || !look(tracks)) return;
    selectionIsNewer_ = true;
    tell();
}

void ArtistWatch::quit() {
    quit_ = true;
    playing_.release();
    stream_.reset();
    selection_.remove_all();
    selected_.release();
    looked_ = true;                                                // the selection isn't asked for again
}

// Whether they are others than before.
bool ArtistWatch::look(metadb_handle_list_cref tracks) {
    looked_ = true;
    metadb_handle_list sorted(tracks);
    sorted.sort_by_pointer();
    bool same = sorted.get_count() == selection_.get_count();
    for (t_size i = 0; same && i < sorted.get_count(); ++i) same = sorted[i] == selection_[i];
    if (same) return false;
    selection_ = sorted;
    selected_.release();
    if (tracks.get_count() == 0) return true;
    metadb_handle_ptr focused;                                     // of several the one with the focus, else the first
    const bool isIn = playlist_manager::get()->activeplaylist_get_focus_item_handle(focused) && sorted.bsearch_by_pointer(focused) != pfc::infinite_size;
    selected_ = isIn ? focused : tracks[0];
    return true;
}

void ArtistWatch::tell() { executor_->postMain([this] { observers_.notify(); }); }

ArtistWatch& artistWatch() {
    static ArtistWatch& watch = *new ArtistWatch(hostExecutor());
    return watch;
}
JL_COMPONENT_END
