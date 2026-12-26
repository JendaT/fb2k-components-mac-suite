// The context menu's commands as their owners give them, and what is asked of one of them.
#include "fb2k/tests/FakeHost.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "fb2k/SdkServices.h"
#include "playback_controls/fb2k/ContextCommands.h"
#include "playback_controls/fb2k/ControlsHost.h"

using namespace jl;
using namespace jl::playback_controls;

const Services& playback_controls::services() {
    static const Services& made = *new Services{.executor = std::make_shared<ManualExecutor>(), .settings = makeMemorySettings()};
    return made;
}

namespace {
std::string calls;

GUID id(std::uint8_t n) { return fb2kx::toGuid(Uuid{{n}}); }

struct Node final : contextmenu_item_node_root {
    std::string name;
    t_type type = type_command;
    GUID guid = pfc::guid_null;
    bool there = true;
    unsigned flags = 0;
    std::vector<Node*> children;
    ~Node() override { for (Node* child : children) delete child; }
    bool get_display_data(pfc::string_base& out, unsigned& f, metadb_handle_list_cref, const GUID&) override { out = name.c_str(); f = flags; return there; }
    t_type get_type() override { return type; }
    void execute(metadb_handle_list_cref, const GUID&) override { calls += "execute " + name + ";"; }
    t_size get_children_count() override { return children.size(); }
    contextmenu_item_node* get_child(t_size i) override { return children.at(i); }
    bool get_description(pfc::string_base& out) override { out = ("About " + name).c_str(); return name == "Queue"; }
    GUID get_guid() override { return guid; }
    bool is_mappable_shortcut() override { return true; }
};
Node* leaf(const char* name, const GUID& guid = pfc::guid_null, bool there = true, unsigned flags = 0) {
    Node* n = new Node;
    n->name = name;
    n->guid = guid;
    n->there = there;
    n->flags = flags;
    return n;
}
Node* group(const char* name, std::vector<Node*> children) {
    Node* n = leaf(name);
    n->type = contextmenu_item_node::type_group;
    n->children = std::move(children);
    return n;
}
Node* separator() {
    Node* n = leaf("---", id(99));
    n->type = contextmenu_item_node::type_separator;
    return n;
}

enum { Queue, CopyTo, Rating, ForcedOff, NotThere, Nothing, Throws, NoId, Count };
struct Commands : contextmenu_item_v2 {
    unsigned get_num_items() override { return Count; }
    contextmenu_item_node_root* instantiate_item(unsigned index, metadb_handle_list_cref, const GUID&) override {
        constexpr unsigned grey = contextmenu_item_node::FLAG_DISABLED_GRAYED;
        switch (index) {
            case Queue: return leaf("Queue");
            case CopyTo: return leaf("Copy to...", id(50), true, contextmenu_item_node::FLAG_CHECKED);
            case Rating: return group("Rating", {leaf("Zero", id(60)), separator(), group("More", {leaf("Five/5", id(65), true, grey)}),
                                                 leaf("Hidden", id(66), false), leaf("Without id")});
            case ForcedOff: return leaf("Copy");
            case NotThere: return leaf("Not there", pfc::guid_null, false);
            case Throws: throw pfc::exception("no");
            case NoId: return leaf("No id");
            default: return nullptr;
        }
    }
    GUID get_item_guid(unsigned index) override { return index == NoId ? pfc::guid_null : id(static_cast<std::uint8_t>(index + 1)); }
    void get_item_name(unsigned, pfc::string_base& out) override { out = "Name"; }
    bool get_item_description(unsigned, pfc::string_base&) override { return false; }
    t_enabled_state get_enabled_state(unsigned index) override { return index == ForcedOff ? FORCE_OFF : index == Rating ? DEFAULT_OFF : DEFAULT_ON; }
    void item_execute_simple(unsigned index, const GUID& node, metadb_handle_list_cref, const GUID&) override {
        calls += "simple " + std::to_string(index) + (node == pfc::guid_null ? "" : " sub") + ";";
    }
    GUID get_parent() override { return contextmenu_groups::utilities; }
};
struct Groups : contextmenu_group_manager {
    GUID path_to_group(const char*) override { return pfc::guid_null; }
    void group_to_path(const GUID& group, pfc::string_base& path) override { path = group == contextmenu_groups::utilities ? "Utilities" : "?"; }
};

ContextCommand command(t_uint32 index) {
    static const contextmenu_item::ptr owner = [] {
        contextmenu_item::ptr made = new service_impl_t<Commands>();
        host().services.emplace_back(contextmenu_item::class_guid, made);
        host().services.emplace_back(contextmenu_group_manager::class_guid, new service_impl_t<Groups>());
        return made;
    }();
    return {owner, index};
}
metadb_handle_list oneTrack() {
    metadb_handle_list tracks;
    tracks.add_item(metadb_handle_ptr());
    return tracks;
}
const GUID& kCaller = contextmenu_item::caller_now_playing;
}

TEST(theList) {
    host();
    command(0);
    std::string paths;
    const auto all = contextCommands(oneTrack(), kCaller);
    for (const CommandEntry& e : all) paths += e.path + "=" + e.name + ";";
    CHECK_EQ(paths, "Utilities/Copy to...=Copy to...;Utilities/Queue=Queue;Utilities/Rating/More/Five/5=Five/5;Utilities/Rating/Zero=Zero;");
    CHECK(all.at(0).ref == (CommandRef{.context = true, .command = Uuid{{CopyTo + 1}}}));   // it is the command itself
    CHECK(all.at(1).ref == (CommandRef{.context = true, .command = Uuid{{Queue + 1}}}));
    CHECK(all.at(2).ref == (CommandRef{.context = true, .command = Uuid{{Rating + 1}}, .sub = Uuid{{65}}}));
    CHECK(all.at(1).description == "About Queue" && all.at(0).description.empty());
}

TEST(theStateOfOne) {
    host();
    unsigned flags = 0;
    CHECK(displayOf(command(Queue), pfc::guid_null, oneTrack(), kCaller, flags) && flags == 0);
    CHECK(displayOf(command(CopyTo), pfc::guid_null, oneTrack(), kCaller, flags) && flags == contextmenu_item_node::FLAG_CHECKED);
    CHECK(displayOf(command(Rating), id(65), oneTrack(), kCaller, flags) && flags == contextmenu_item_node::FLAG_DISABLED_GRAYED);
    CHECK(!displayOf(command(Rating), id(66), oneTrack(), kCaller, flags));
    CHECK(!displayOf(command(Rating), id(1), oneTrack(), kCaller, flags));
    CHECK(!displayOf(command(NotThere), pfc::guid_null, oneTrack(), kCaller, flags));
}

TEST(runningOne) {
    host();
    calls.clear();
    CHECK(runContextCommand(command(Queue), pfc::guid_null, oneTrack(), kCaller));
    CHECK(runContextCommand(command(CopyTo), pfc::guid_null, oneTrack(), kCaller));
    CHECK(runContextCommand(command(Rating), id(65), oneTrack(), kCaller));
    CHECK_EQ(calls, "simple 0;execute Copy to...;simple 2 sub;");
    CHECK(!runContextCommand(command(Queue), pfc::guid_null, metadb_handle_list(), kCaller));
    CHECK_EQ(calls, "simple 0;execute Copy to...;simple 2 sub;");
}
