#include "playback_controls/fb2k/ContextCommands.h"
#include <algorithm>
#include "fb2k/SdkServices.h"

JL_COMPONENT_BEGIN(playback_controls)

namespace {
struct Reader {
    metadb_handle_list_cref tracks;
    const GUID& caller;
    GUID command;
    std::vector<CommandEntry>& all;

    void add(contextmenu_item_node& node, const std::string& path, bool isRoot) {
        const auto type = node.get_type();
        if (type == contextmenu_item_node::type_separator) return;
        pfc::string8 text;
        unsigned flags = 0;
        if (!node.get_display_data(text, flags, tracks, caller) || text.is_empty()) return;
        const std::string name = text.c_str(), here = path.empty() ? name : path + "/" + name;
        if (type == contextmenu_item_node::type_group) {
            const t_size count = node.get_children_count();
            for (t_size i = 0; i < count; i++) {
                if (contextmenu_item_node* child = node.get_child(i)) add(*child, here, false);
            }
            return;
        }
        const GUID sub = isRoot ? pfc::guid_null : node.get_guid();
        if (!isRoot && sub == pfc::guid_null) return;          // nothing could find it again
        pfc::string8 description;
        if (!node.get_description(description)) description.reset();
        all.push_back({{.context = true, .command = fb2kx::fromGuid(command), .sub = fb2kx::fromGuid(sub)}, here, name, description.c_str()});
    }
};

std::unique_ptr<contextmenu_item_node_root> rootOf(const ContextCommand& command, metadb_handle_list_cref tracks, const GUID& caller) {
    return std::unique_ptr<contextmenu_item_node_root>(command.owner->instantiate_item(command.index, tracks, caller));
}
}

std::vector<CommandEntry> contextCommands(metadb_handle_list_cref tracks, const GUID& caller) {
    std::vector<CommandEntry> all;
    const auto attempt = [](const std::function<void()>& f) { fb2kx::guarded("[PlaybackControls] Failed to list a context menu command", f); };
    for (const auto& owner : contextmenu_item::enumerate()) {
        attempt([&] {
            pfc::string8 path;
            contextmenu_group_manager::get()->group_to_path(owner->get_parent_(), path);
            const unsigned count = owner->get_num_items();
            for (unsigned i = 0; i < count; i++) {
                attempt([&] {
                    // The menu never has those that are forced off.
                    if (owner->get_enabled_state(i) == contextmenu_item::FORCE_OFF) return;
                    const GUID id = owner->get_item_guid(i);
                    if (id == pfc::guid_null) return;
                    if (const auto root = rootOf({owner, i}, tracks, caller)) Reader{tracks, caller, id, all}.add(*root, path.c_str(), true);
                });
            }
        });
    }
    std::ranges::stable_sort(all, {}, &CommandEntry::path);
    return all;
}

bool displayOf(const ContextCommand& command, const GUID& sub, metadb_handle_list_cref tracks, const GUID& caller, unsigned& flags) {
    pfc::string8 text;
    // With a null id item_get_display_data finds only entries without one, and "Copy to..." has one.
    if (sub == pfc::guid_null) return command.owner->item_get_display_data_root(text, flags, command.index, tracks, caller);
    return command.owner->item_get_display_data(text, flags, command.index, sub, tracks, caller);
}

bool runContextCommand(const ContextCommand& command, const GUID& sub, metadb_handle_list_cref tracks, const GUID& caller) {
    if (tracks.get_count() == 0) return false;
    if (sub == pfc::guid_null) {
        const auto root = rootOf(command, tracks, caller);
        // An entry with an id of its own may not answer to a null one. This is what the menu does.
        if (root && root->get_type() == contextmenu_item_node::type_command && root->get_guid() != pfc::guid_null) {
            root->execute(tracks, caller);
            return true;
        }
    }
    command.owner->item_execute_simple(command.index, sub, tracks, caller);
    return true;
}

JL_COMPONENT_END
