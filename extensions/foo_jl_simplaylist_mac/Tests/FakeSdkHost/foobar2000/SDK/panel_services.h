//
//  panel_services.h
//  foo_simplaylist_mac
//
//  See foobar2000.h beside this file, which ends with this one: what a whole panel asks of foobar2000 besides its playlists.
//  The selection holders, the track menu, the columns of other components, one track's tags read and written, and the
//  preferences. What the test sets up is in fake_host, and each call is in its log.
//

#pragma once

#ifdef __OBJC__
#import <QuartzCore/QuartzCore.h>   // the SDK brings it to the Mac's files
#endif

namespace fake_host {

inline void logged(const std::string &line) { state().log.push_back(line); }
inline std::string pathsOf(metadb_handle_list_cref tracks) {
    std::string out;
    for (size_t i = 0; i < tracks.get_count(); i++) out += " " + tracks[i]->track.path;
    return out.empty() ? " nothing" : out;
}

inline int holdersMade = 0;

// One item of the host's track menu: no children is a command, no name a separator.
struct MenuItem {
    std::string name;
    uint32_t id = 0, flags = 0;
    std::vector<MenuItem> children;
};
inline std::vector<MenuItem> trackMenu;
inline bool trackMenuBuilds = true;

// The columns that other components provide, a service each.
struct ProvidedColumn {
    std::optional<std::string> name, pattern, sort;   // none: null
    unsigned flags = 0;
    GUID guid{};
};
inline std::vector<std::vector<ProvidedColumn>> columnProviders;

// The write that waits for the test: its filter and its completion.
struct TagWrite {
    metadb_handle_ptr track;
    std::shared_ptr<void> filter, notify;
};
inline std::vector<TagWrite> tagWrites;

}  // namespace fake_host

struct ui_selection_holder : service_base {
    using ptr = FakeServicePtr<ui_selection_holder>;
    const int number = ++fake_host::holdersMade;
    bool tracking = false;
    ~ui_selection_holder() override { fake_host::logged("holder " + std::to_string(number) + " goes"); }
    void set_playlist_selection_tracking() {
        fake_host::logged("holder " + std::to_string(number) + (tracking ? " tracks again" : " tracks"));
        tracking = true;
    }
    void set_selection(metadb_handle_list_cref tracks) {
        fake_host::logged("holder " + std::to_string(number) + " sets" + fake_host::pathsOf(tracks));
    }
};
struct ui_selection_manager : service_base {
    using ptr = FakeServicePtr<ui_selection_manager>;
    static ptr tryGet() { return std::make_shared<ui_selection_manager>(); }
    ui_selection_holder::ptr acquire() { return std::make_shared<ui_selection_holder>(); }
};

struct ui_control : service_base {
    using ptr = FakeServicePtr<ui_control>;
    static ptr get() { return std::make_shared<ui_control>(); }
    void show_preferences(const GUID &page) { fake_host::logged(std::string("preferences ") + pfc::print_guid(page).c_str()); }
};

using menu_flags_t = uint32_t;
namespace menu_flags {
enum : menu_flags_t { disabled = 1 << 0, checked = 1 << 1 };
}
struct menu_tree_item : service_base {
    using ptr = FakeServicePtr<menu_tree_item>;
    enum type_t { itemSeparator, itemCommand, itemSubmenu };
    fake_host::MenuItem item;
    explicit menu_tree_item(fake_host::MenuItem i) : item(std::move(i)) {}
    type_t type() const { return item.name.empty() ? itemSeparator : item.children.empty() ? itemCommand : itemSubmenu; }
    size_t childCount() const { return item.children.size(); }
    ptr childAt(size_t i) const { return std::make_shared<menu_tree_item>(item.children.at(i)); }
    uint32_t commandID() const { return item.id; }
    const char *name() const { return item.name.c_str(); }
    menu_flags_t flags() const { return item.flags; }
};
// Never made: every foobar2000 that runs the component has the newer manager.
struct contextmenu_item_node {
    enum t_type { TYPE_SEPARATOR, TYPE_COMMAND, TYPE_POPUP };
    enum { FLAG_CHECKED = 1, FLAG_DISABLED = 2 };
};
struct contextmenu_item {
    static constexpr GUID caller_active_playlist_selection = {0xCA11, 0, 0, {}};
};
struct contextmenu_node {
    size_t get_num_children() const { return 0; }
    contextmenu_node *get_child(size_t) const { return nullptr; }
    contextmenu_item_node::t_type get_type() const { return contextmenu_item_node::TYPE_SEPARATOR; }
    const char *get_name() const { return ""; }
    unsigned get_id() const { return 0; }
    unsigned get_display_flags() const { return 0; }
};
struct contextmenu_manager : service_base {
    using ptr = FakeServicePtr<contextmenu_manager>;
    static ptr g_create() { return std::make_shared<contextmenu_manager>(); }
    void init_context(metadb_handle_list_cref, unsigned) {}
    contextmenu_node *get_root() { return nullptr; }
    bool execute_by_id(unsigned) { return false; }
};
struct contextmenu_manager_v2 : service_base {
    using ptr = FakeServicePtr<contextmenu_manager_v2>;
    static ptr tryGet() { return std::make_shared<contextmenu_manager_v2>(); }
    void init_context(metadb_handle_list_cref tracks, unsigned) { fake_host::logged("track menu for" + fake_host::pathsOf(tracks)); }
    menu_tree_item::ptr build_menu() {
        if (!fake_host::trackMenuBuilds) return {};
        return std::make_shared<menu_tree_item>(fake_host::MenuItem{"root", 0, 0, fake_host::trackMenu});
    }
    bool execute_by_id(unsigned id) { return fake_host::logged("track menu command " + std::to_string(id)), true; }
};

namespace fb2k {
struct playlistColumnProvider {
    static constexpr unsigned flag_alignLeft = 0, flag_alignRight = 1 << 0, flag_alignCenter = 1 << 1, flag_positionDependant = 1 << 3;
    static std::vector<std::shared_ptr<playlistColumnProvider>> enumerate() {
        fake_host::called("playlistColumnProvider enumerate");
        std::vector<std::shared_ptr<playlistColumnProvider>> all;
        for (size_t i = 0; i < fake_host::columnProviders.size(); i++) {
            all.push_back(std::make_shared<playlistColumnProvider>());
            all.back()->m_service = i;
        }
        return all;
    }
    size_t numColumns() const { return columns().size(); }
    GUID columnID(size_t col) const { return columns()[col].guid; }
    stringRef columnFormatSpec(size_t col) const { return text(columns()[col].pattern); }
    stringRef columnSortScript(size_t col) const { return text(columns()[col].sort); }
    stringRef columnName(size_t col) const { return text(columns()[col].name); }
    unsigned columnFlags(size_t col) const { return columns()[col].flags; }

private:
    size_t m_service = 0;
    const std::vector<fake_host::ProvidedColumn> &columns() const { return fake_host::columnProviders[m_service]; }
    static stringRef text(const std::optional<std::string> &value) { return value ? stringRef(std::make_shared<string>(*value)) : stringRef(); }
};
}  // namespace fb2k

// --- One track's tags ---

struct input_info_reader : service_base {
    using ptr = FakeServicePtr<input_info_reader>;
    uint32_t get_subsong_count() const { return fake_host::state().subsongs; }
};
struct input_entry {
    static void g_open_for_info_read(input_info_reader::ptr &out, void *, const char *, abort_callback &abort) {
        fake_host::called("g_open_for_info_read");
        abort.check();
        out = std::make_shared<input_info_reader>();
    }
};
namespace pfc {
template <class T>
class list_single_ref_t : public list_base_const_t<T> {
public:
    explicit list_single_ref_t(const T &item) : m_item(item) {}
    size_t get_count() const override { return 1; }
    const T &operator[](size_t) const override { return m_item; }

private:
    const T &m_item;
};
}  // namespace pfc
struct completion_notify : std::enable_shared_from_this<completion_notify> {
    using ptr = FakeServicePtr<completion_notify>;
    virtual ~completion_notify() = default;
    virtual void on_completion(unsigned code) = 0;
};
namespace fb2k {
inline completion_notify::ptr makeCompletionNotify(std::function<void(unsigned)> done) {
    struct Notify : completion_notify {
        std::function<void(unsigned)> done;
        void on_completion(unsigned code) override { done(code); }
    };
    auto made = std::make_shared<Notify>();
    made->done = std::move(done);
    return std::shared_ptr<completion_notify>(made);
}
}  // namespace fb2k
using trackRef = const metadb_handle_ptr &;
struct file_info_filter : std::enable_shared_from_this<file_info_filter> {
    using ptr = FakeServicePtr<file_info_filter>;
    virtual ~file_info_filter() = default;
    virtual bool apply_filter(trackRef track, t_filestats stats, file_info &info) = 0;
    static ptr create(std::function<bool(trackRef, t_filestats, file_info &)> apply) {
        struct Filter : file_info_filter {
            std::function<bool(trackRef, t_filestats, file_info &)> apply;
            bool apply_filter(trackRef track, t_filestats stats, file_info &info) override { return apply(track, stats, info); }
        };
        auto made = std::make_shared<Filter>();
        made->apply = std::move(apply);
        return std::shared_ptr<file_info_filter>(made);
    }
};
namespace fake_host {
inline std::vector<completion_notify::ptr> reloads;  // those asked for, which a test ends
}
struct metadb_io {
    enum t_load_info_type { load_info_default, load_info_force };
    enum t_update_info_state { update_info_success, update_info_aborted, update_info_errors };
};
struct metadb_io_v2 : metadb_io {
    enum { op_flag_background = 1, op_flag_delay_ui = 2 };
    static FakeServicePtr<metadb_io_v2> get() { return std::make_shared<metadb_io_v2>(); }
    void load_info_async(metadb_handle_list_cref tracks, t_load_info_type, void *, uint32_t, completion_notify::ptr notify) {
        fake_host::logged("reload info of" + fake_host::pathsOf(tracks));
        fake_host::reloads.push_back(notify);
    }
    void update_info_async(metadb_handle_list_cref tracks, file_info_filter::ptr filter, void *, uint32_t, completion_notify::ptr notify) {
        fake_host::logged("write tags of" + fake_host::pathsOf(tracks));
        fake_host::tagWrites.push_back({tracks[0], filter, notify});
    }
};
struct popup_message {
    static void g_show(const char *text, const char *) { fake_host::logged(std::string("message ") + text); }
};
namespace core_api {
inline void *get_main_window() { return nullptr; }
}
