#include "album_art/SelectedCovers.h"
#include "album_art/fb2k/HostCovers.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

// {1E10EE68-04F9-4CF3-A4E6-2B7E6EDD4BF9}
constexpr GUID kFindSelectedGuid = {0x1e10ee68, 0x04f9, 0x4cf3, {0xa4, 0xe6, 0x2b, 0x7e, 0x6e, 0xdd, 0x4b, 0xf9}};

class album_art_covers_menu : public contextmenu_item_simple {
public:
    unsigned get_num_items() override { return 1; }
    void get_item_name(unsigned, pfc::string_base& out) override { out = kFindSelectedCommand; }
    GUID get_item_guid(unsigned) override { return kFindSelectedGuid; }
    bool get_item_description(unsigned, pfc::string_base& out) override {
        out = "Looks for covers of the selected tracks' albums and saves those that are proved to the album folders. Replaces no file.";
        return true;
    }
    GUID get_parent() override { return contextmenu_groups::root; }
    void context_command(unsigned, metadb_handle_list_cref tracks, const GUID&) override { findCoversOf(tracks); }
};
FB2K_SERVICE_FACTORY(album_art_covers_menu);

}  // namespace

JL_COMPONENT_END
