//
//  TidalShareMenu.cpp
//
//  Playlist context-menu command "Copy TIDAL share link". Copies the public
//  https://tidal.com/browse/track/<id> link of each selected TIDAL track,
//  one per line, so it opens in a web browser or the TIDAL app. Shown only
//  when the selection has at least one TIDAL track path (tidal:// or a
//  tidal.com track link); other items in a mixed selection are skipped.
//  Not gated on the download feature flag.
//

#include <SDK/foobar2000.h>
#include "common/Text.h"
#include "tidal/MenuText.h"
#include "tidal/URLUtils.h"
#include "tidal/fb2k/TidalMenuActions.h"

using namespace jl;

namespace {

// {E9077D97-3933-4865-84F2-0C44461CF670}
static const GUID g_copyShareLinkGUID =
    { 0xe9077d97, 0x3933, 0x4865, { 0x84, 0xf2, 0x0c, 0x44, 0x46, 0x1c, 0xf6, 0x70 } };

static std::vector<std::string> shareLinksFromHandles(metadb_handle_list_cref data) {
    std::vector<std::string> paths;
    paths.reserve(data.get_count());
    for (t_size i = 0; i < data.get_count(); i++) {
        metadb_handle_ptr item = data.get_item(i);
        if (item.is_empty()) continue;
        paths.emplace_back(item->get_path());
    }
    return tidal::trackShareUrls(paths);
}

class TidalShareMenu : public contextmenu_item_simple {
public:
    unsigned get_num_items() override { return 1; }

    void get_item_name(unsigned, pfc::string_base &out) override {
        out = tidal::shareLinkCommandName(1).c_str();
    }

    GUID get_item_guid(unsigned) override { return g_copyShareLinkGUID; }

    bool get_item_description(unsigned, pfc::string_base &out) override {
        out = tidal::kShareLinkDescription;
        return true;
    }

    GUID get_parent() override { return contextmenu_groups::root; }

    bool context_get_display(unsigned, metadb_handle_list_cref p_data,
                             pfc::string_base &p_out, unsigned &,
                             const GUID &) override {
        const std::size_t count = shareLinksFromHandles(p_data).size();
        if (count == 0) return false;
        p_out = tidal::shareLinkCommandName(count).c_str();
        return true;
    }

    void context_command(unsigned, metadb_handle_list_cref p_data, const GUID &) override {
        const std::vector<std::string> links = shareLinksFromHandles(p_data);
        if (!links.empty()) tidal::copyTextToClipboard(text::join(links, "\n"));
    }
};

FB2K_SERVICE_FACTORY(TidalShareMenu);

}
