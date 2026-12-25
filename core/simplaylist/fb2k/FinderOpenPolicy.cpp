//
//  FinderOpenPolicy.cpp
//  foo_simplaylist_mac
//
//  Every undo and redo raises the same clear and add, whatever edit it undoes, so the detector also takes the redo state on
//  either side of them. Without that, Undo would run the override, which unwinds another undo step and adds tracks.
//
//  Modifying a playlist isn't allowed inside its callbacks, so the override runs a turn of main later. Its own events are
//  suppressed during that run and for one more turn, as its playlist_undo_restore raises them too.
//
//  With Browsing on (p7-design D217), a clear of a role playlist never reaches the detector: the play router fills the
//  Browser and Now Playing with a clear and an add, the same shape as a Finder open, and the override would undo a Play or
//  a Show and move its tracks elsewhere. A role playlist is the router's resolved owner (K15), so a user's duplicate that
//  carries the tag keeps the override like any playlist.
//

#include "FinderOpenPolicy.h"

#include "simplaylist/SettingsReader.h"

#include <memory>
#include <utility>

JL_COMPONENT_BEGIN(simplaylist)

namespace {

class ReplacedPlaylist : public FinderOpenHost {
public:
    ReplacedPlaylist(const GUID &playlist, const metadb_handle_list &tracks, SettingsStore &settings)
        : guid_(playlist), tracks_(tracks), settings_(settings), pm_(playlist_manager::get()) {}

    bool replacementInPlace() override {
        // By GUID, as its index may name another playlist by now. No playlist without playlist_manager_v5 (since 2.0).
        playlist_manager_v5::ptr pm5;
        playlist_ = playlist_manager_v5::tryGet(pm5) ? pm5->find_playlist_by_guid(guid_) : SIZE_MAX;
        return playlist_ < pm_->get_playlist_count() && playlist_ == pm_->get_active_playlist() && holdsExactlyTracks();
    }
    bool undoAvailable() override { return pm_->playlist_is_undo_available(playlist_); }
    bool replacedAllows(LockFilter filter) override { return allows(playlist_, filter); }
    bool undo() override { return pm_->playlist_undo_restore(playlist_); }
    void clear() override { pm_->playlist_clear(playlist_); }
    void appendToReplaced() override { append(playlist_); }

    std::string targetName() override { return readFinderOpenTarget(settings_); }
    bool openTarget(const std::string &name) override {
        target_ = pm_->find_or_create_playlist(name.c_str(), pfc_infinite);
        return target_ != SIZE_MAX;
    }
    bool targetAllows(LockFilter filter) override { return allows(target_, filter); }
    void appendToTarget() override { append(target_); }

    void say(const std::string &text) override { FB2K_console_formatter() << "[SimPlaylist] " << text.c_str(); }

private:
    bool holdsExactlyTracks() {
        metadb_handle_list current;
        pm_->playlist_get_all_items(playlist_, current);
        const t_size count = current.get_count();
        if (count != tracks_.get_count()) return false;
        for (t_size i = 0; i < count; i++) {
            if (current[i] != tracks_[i]) return false;
        }
        return true;
    }
    bool allows(t_size playlist, LockFilter filter) {
        return lockAllows(pm_->playlist_lock_is_present(playlist) ? pm_->playlist_lock_get_filter_mask(playlist) : 0, filter);
    }
    void append(t_size playlist) {
        pm_->playlist_insert_items(playlist, pm_->playlist_get_item_count(playlist), tracks_, pfc::bit_array_false());
    }

    const GUID guid_;
    const metadb_handle_list &tracks_;
    SettingsStore &settings_;
    const playlist_manager::ptr pm_;
    t_size playlist_ = SIZE_MAX, target_ = SIZE_MAX;
};

}  // namespace

FinderOpenPolicy::FinderOpenPolicy(Executor &executor, SettingsStore &settings, std::function<int(t_size playlist)> roleOf,
                                   FinderOpenTrace &trace)
    : playlist_callback_impl_base(flag_on_items_added | flag_on_items_removing | flag_on_items_removed), executor_(executor),
      settings_(settings), roleOf_(std::move(roleOf)), trace_(trace) {}

void FinderOpenPolicy::run(const GUID &playlist, int64_t behavior, const metadb_handle_list &tracks) {
    detector_.setSuppressed(true);
    // Nothing above here on the stack catches.
    FinderOpenResult result{FinderOpenEnd::Failed};
    try {
        ReplacedPlaylist host(playlist, tracks, settings_);
        result = applyFinderOpenOverride(host, behavior);
    } catch (const std::exception &e) {
        FB2K_console_formatter() << "[SimPlaylist] Finder-open override failed: " << e.what();
    } catch (...) {
        FB2K_console_formatter() << "[SimPlaylist] Finder-open override failed";
    }
    trace_.finished(result, behavior);
    executor_.postMain(life_.guard([this] { detector_.setSuppressed(false); }));
}

void FinderOpenPolicy::on_items_removing(t_size playlist, const bit_array &, t_size, t_size newCount) {
    if (newCount != 0) return;
    // Before the clear, so there's no armed state to ask yet. Only a clear of the active
    // playlist with the override on can lead anywhere, and with no note a clear doesn't arm.
    auto pm = playlist_manager::get();
    if (playlist != pm->get_active_playlist() || readFinderOpenBehavior(settings_) == 0) return;
    if (const int role = roleOf_(playlist)) {
        trace_.roleSkipped(role, playlist);
        return;
    }
    detector_.noteRemoving(playlist, pm->playlist_is_redo_available(playlist));
}

void FinderOpenPolicy::on_items_removed(t_size playlist, const bit_array &, t_size, t_size newCount) {
    if (newCount != 0 || playlist != playlist_manager::get()->get_active_playlist()) return;
    detector_.noteCleared(playlist);
    trace_.cleared(detector_.isArmedFor(playlist), playlist);
    // An add raised by the same host operation arrives before this runs; a later, unrelated add does not.
    executor_.postMain(life_.guard([this] { detector_.disarm(); }));
}

void FinderOpenPolicy::on_items_added(t_size playlist, t_size start, metadb_handle_list_cref tracks, const bit_array &) {
    // First, as most adds have no clear before them, and in mode 0 none does.
    if (!detector_.isArmedFor(playlist)) return;
    const bool redoAfter = playlist_manager::get()->playlist_is_redo_available(playlist);
    const bool detected = detector_.noteAdded(playlist, start, tracks.get_count(), redoAfter);
    trace_.added(detected, start, tracks.get_count());
    if (!detected) return;
    const int64_t behavior = readFinderOpenBehavior(settings_);
    if (behavior == 0) return;
    // Stays guid_null on a host without playlist_manager_v5 (since 2.0), which
    // then resolves to nothing, so the replacement stays as-is.
    GUID guid = pfc::guid_null;
    playlist_manager_v5::ptr pm5;
    if (playlist_manager_v5::tryGet(pm5)) guid = pm5->playlist_get_guid(playlist);
    auto held = std::make_shared<const metadb_handle_list>(tracks);
    executor_.postMain(life_.guard([this, guid, behavior, held] { run(guid, behavior, *held); }));
}

JL_COMPONENT_END
