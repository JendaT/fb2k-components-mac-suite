#include <SDK/foobar2000.h>
#include <SDK/menu_helpers.h>
#include <algorithm>
#include "fb2k/SdkServices.h"
#include "playback_controls/fb2k/ControlsHost.h"

JL_COMPONENT_BEGIN(playback_controls)

namespace {
template <class F> void attempt(const char* what, F f) {
    fb2kx::guarded((std::string("[PlaybackControls] Failed to ") + what).c_str(), f);
}

struct MainCommand { mainmenu_commands::ptr owner; t_uint32 index = 0; };
struct ContextCommand { contextmenu_item::ptr owner; t_uint32 index = 0; };

std::optional<MainCommand> mainCommand(const CommandRef& ref) {
    MainCommand found;
    if (!menu_item_resolver::g_resolve_main_command(fb2kx::toGuid(ref.command), found.owner, found.index)) return std::nullopt;
    return found;
}
std::optional<ContextCommand> contextCommand(const CommandRef& ref) {
    ContextCommand found;
    if (!menu_item_resolver::g_resolve_context_command(fb2kx::toGuid(ref.command), found.owner, found.index)) return std::nullopt;
    return found;
}

mainmenu_node::ptr nodeOf(const mainmenu_node::ptr& from, const GUID& sub) {
    if (from.is_empty()) return {};
    if (from->get_type() == mainmenu_node::type_command) return from->get_guid() == sub ? from : mainmenu_node::ptr();
    if (from->get_type() != mainmenu_node::type_group) return {};
    const t_size count = from->get_children_count();
    for (t_size i = 0; i < count; i++) {
        if (const auto found = nodeOf(from->get_child(i), sub); found.is_valid()) return found;
    }
    return {};
}
// The entry of a command that makes them as it goes. Nothing if it isn't there now.
mainmenu_node::ptr subCommand(const MainCommand& command, const CommandRef& ref) {
    mainmenu_commands_v2::ptr dynamic;
    if (!command.owner->service_query_t(dynamic) || !dynamic->is_command_dynamic(command.index)) return {};
    return nodeOf(dynamic->dynamic_instantiate(command.index), fb2kx::toGuid(ref.sub));
}

const GUID& callerOf(const CommandRef& ref) {
    return ref.selection ? contextmenu_item::caller_active_playlist_selection : contextmenu_item::caller_now_playing;
}
metadb_handle_list tracksOf(const CommandRef& ref) {
    metadb_handle_list tracks;
    metadb_handle_ptr playing;
    if (ref.selection) playlist_manager::get()->activeplaylist_get_selected_items(tracks);
    else if (playback_control::get()->get_now_playing(playing)) tracks.add_item(playing);
    return tracks;
}

CommandState mainState(const CommandRef& ref) {
    const auto command = mainCommand(ref);
    if (!command) return {};
    pfc::string8 text;
    t_uint32 flags = 0;
    bool shows = true;
    if (ref.sub == Uuid{}) {
        shows = command->owner->get_display(command->index, text, flags);
    } else {
        const auto node = subCommand(*command, ref);
        if (node.is_empty()) return {};
        node->get_display(text, flags);
    }
    CommandState state{.available = true, .enabled = shows && !(flags & mainmenu_commands::flag_disabled)};
    constexpr t_uint32 checks = mainmenu_commands::flag_checked | mainmenu_commands::flag_radiochecked;
    mainmenu_commands_v3::ptr newer;
    if (flags & checks) state.checked = true;
    else if (command->owner->service_query_t(newer) && newer->allowed_check_flags(command->index, fb2kx::toGuid(ref.sub)) & checks) state.checked = false;
    return state;
}

CommandState contextState(const CommandRef& ref) {
    const auto command = contextCommand(ref);
    if (!command) return {};
    pfc::string8 text;
    unsigned flags = 0;
    const bool shows = command->owner->item_get_display_data(text, flags, command->index, fb2kx::toGuid(ref.sub), tracksOf(ref), callerOf(ref));
    CommandState state{.available = true, .enabled = shows && !(flags & contextmenu_item_node::FLAG_DISABLED_GRAYED)};
    if (shows && flags & (contextmenu_item_node::FLAG_CHECKED | contextmenu_item_node::FLAG_RADIOCHECKED)) state.checked = true;
    return state;
}

void addEntries(const menu_tree_item::ptr& menu, const std::string& path, bool context, std::vector<CommandEntry>& all) {
    if (menu.is_empty()) return;
    const std::size_t count = menu->childCount();
    for (std::size_t i = 0; i < count; i++) {
        const menu_tree_item::ptr each = menu->childAt(i);
        if (each.is_empty() || each->isSeparator()) continue;
        const char* text = each->name();
        const std::string name = text ? text : "";
        const std::string here = path.empty() ? name : path + "/" + name;
        if (each->isSubmenu()) {
            addEntries(each, here, context, all);
            continue;
        }
        const GUID command = each->commandGuid();
        if (command == pfc::guid_null || name.empty()) continue;
        pfc::string8 description;
        if (!each->get_description(description)) description.reset();
        all.push_back({{.context = context, .command = fb2kx::fromGuid(command), .sub = fb2kx::fromGuid(each->subCommandGuid())},
                       here, name, description.c_str()});
    }
}

void addMainMenu(std::vector<CommandEntry>& all) {
    std::vector<std::pair<GUID, std::string>> menus = {
        {mainmenu_groups::file, "File"}, {mainmenu_groups::edit, "Edit"}, {mainmenu_groups::view, "View"},
        {mainmenu_groups::playback, "Playback"}, {mainmenu_groups::library, "Library"}, {mainmenu_groups::help, "Help"}};
    for (const auto& group : mainmenu_group::enumerate()) {    // the menus that components add
        mainmenu_group_popup::ptr menu;
        if (group->get_parent() != pfc::guid_null || !group->service_query_t(menu)) continue;
        const GUID id = menu->get_guid();
        if (std::ranges::any_of(menus, [&](const auto& known) { return known.first == id; })) continue;
        pfc::string8 name;
        menu->get_display_string(name);
        menus.emplace_back(id, name.c_str());
    }
    for (const auto& [id, name] : menus) {
        mainmenu_manager_v2::ptr manager;
        if (!mainmenu_manager_v2::tryGet(manager)) return;
        manager->instantiate(id);
        addEntries(manager->generate_menu(mainmenu_manager::flag_view_full), name, false, all);
    }
}

// The menu of the playing track. While nothing plays that of the focused one, or of the first in the playlist.
void addContextMenu(std::vector<CommandEntry>& all) {
    metadb_handle_ptr track;
    const auto playlists = playlist_manager::get();
    if (!playback_control::get()->get_now_playing(track) && !playlists->activeplaylist_get_focus_item_handle(track)
        && !playlists->activeplaylist_get_item_handle(track, 0)) return;
    contextmenu_manager_v2::ptr manager;
    if (!contextmenu_manager_v2::tryGet(manager)) return;
    manager->init_context_ex(pfc::list_single_ref_t<metadb_handle_ptr>(track), contextmenu_manager::flag_view_full, contextmenu_item::caller_now_playing);
    addEntries(manager->build_menu(), "", true, all);
}

// The selected tracks may be others.
class SelectionCallback final : public playlist_callback_impl_base {
public:
    SelectionCallback() : playlist_callback_impl_base(flag_on_items_selection_change | flag_on_items_added | flag_on_items_removed
                                                      | flag_on_items_replaced | flag_on_playlist_activate) {}
    void on_items_selection_change(t_size, const bit_array&, const bit_array&) override { menuCommands().changed(); }
    void on_items_added(t_size, t_size, metadb_handle_list_cref, const bit_array&) override { menuCommands().changed(); }
    void on_items_removed(t_size, const bit_array&, t_size, t_size) override { menuCommands().changed(); }
    void on_items_replaced(t_size, const bit_array&, const pfc::list_base_const_t<t_on_items_replaced_entry>&) override { menuCommands().changed(); }
    void on_playlist_activate(t_size, t_size) override { menuCommands().changed(); }
};

class SdkMenuCommands final : public MenuCommands, private mainmenu_commands_v3::state_callback {
public:
    std::vector<CommandEntry> list() override {
        std::vector<CommandEntry> all;
        attempt("list the main menu", [&] { addMainMenu(all); });
        attempt("list the context menu", [&] { addContextMenu(all); });
        return all;
    }

    bool available(const CommandRef& ref) override {
        bool there = false;
        attempt("look for a menu command", [&] {
            if (ref.context) there = contextCommand(ref).has_value();
            else if (const auto command = mainCommand(ref)) there = ref.sub == Uuid{} || subCommand(*command, ref).is_valid();
        });
        return there;
    }

    CommandState state(const CommandRef& ref) override {
        CommandState now;
        attempt("read a menu command", [&] { now = ref.context ? contextState(ref) : mainState(ref); });
        return now;
    }

    bool run(const CommandRef& ref) override {
        bool ran = false;
        attempt("run a menu command", [&] {
            const GUID command = fb2kx::toGuid(ref.command), sub = fb2kx::toGuid(ref.sub);
            if (ref.context) ran = menu_helpers::run_command_context_ex(command, sub, tracksOf(ref), callerOf(ref));
            else if (ref.sub == Uuid{}) ran = mainmenu_commands::g_execute(command);
            else ran = mainmenu_commands::g_execute_dynamic(command, sub);
        });
        return ran;
    }

    std::size_t tracks(const CommandRef& ref, std::size_t atMost) override {
        std::size_t count = 0;
        attempt("count the tracks for a menu command", [&] {
            metadb_handle_ptr playing;
            if (ref.selection) count = playlist_manager::get()->activeplaylist_get_selection_count(atMost);
            else count = playback_control::get()->get_now_playing(playing) ? 1 : 0;
        });
        return count;
    }

    void watch(const std::vector<CommandRef>& refs) override {
        attempt("follow the menu commands", [&] {
            commands_.clear();
            std::vector<mainmenu_commands_v3::ptr> owners;
            for (const CommandRef& ref : refs) {
                if (ref.context) continue;
                const auto command = mainCommand(ref);
                mainmenu_commands_v3::ptr newer;
                if (!command || !command->owner->service_query_t(newer)) continue;
                commands_.push_back(ref.command);
                if (std::ranges::find(owners, newer) == owners.end()) owners.push_back(newer);
            }
            const auto before = std::exchange(owners_, owners);
            for (const auto& owner : before) if (std::ranges::find(owners, owner) == owners.end()) owner->remove_state_callback(this);
            for (const auto& owner : owners) if (std::ranges::find(before, owner) == before.end()) owner->add_state_callback(this);
            const bool selection = std::ranges::any_of(refs, &CommandRef::selection);
            if (!selection) selection_.reset();
            else if (!selection_) selection_ = std::make_unique<SelectionCallback>();
        });
    }

private:
    void menu_state_changed(const GUID& command, const GUID&) override {
        services().executor->postMain([this, id = fb2kx::fromGuid(command)] {   // it stays until the process ends
            if (std::ranges::find(commands_, id) != commands_.end()) menuCommands().changed();
        });
    }

    std::vector<mainmenu_commands_v3::ptr> owners_;            // that report to this
    std::vector<Uuid> commands_;                               // of theirs, those that matter
    std::unique_ptr<SelectionCallback> selection_;
};

class MenuCommandWatch : public initquit {
public:
    void on_quit() override { menuCommands().quit(); }
};

FB2K_SERVICE_FACTORY(MenuCommandWatch);
}

CommandBoard& menuCommands() {
    // Never destroyed: another component may report a command's state while the app exits.
    static CommandBoard& board = *new CommandBoard(services().executor, *new SdkMenuCommands, [] { return core_api::is_shutting_down(); });
    return board;
}

JL_COMPONENT_END
