//
//  TidalShareMenu.mm
//  foo_jl_tidal_mac
//
//  Playlist context-menu command "Copy TIDAL share link". Copies the public
//  https://tidal.com/browse/track/<id> link of each selected TIDAL track,
//  one per line, so it opens in a web browser or the TIDAL app. Shown only
//  when the selection has at least one TIDAL track path (tidal:// or a
//  tidal.com track link); other items in a mixed selection are skipped.
//  Not gated on the download feature flag.
//

#include "../fb2k_sdk.h"
#import <AppKit/AppKit.h>
#include <string>
#include <vector>
#include "../Core/TidalNamespace.h"
#include "tidal/URLUtils.h"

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

static void writeToPasteboard(NSString *text) {
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:text forType:NSPasteboardTypeString];
}

class TidalShareMenu : public contextmenu_item_simple {
public:
    unsigned get_num_items() override { return 1; }

    void get_item_name(unsigned, pfc::string_base &out) override {
        out = "Copy TIDAL share link";
    }

    GUID get_item_guid(unsigned) override { return g_copyShareLinkGUID; }

    bool get_item_description(unsigned, pfc::string_base &out) override {
        out = "Copies https://tidal.com links of the selected TIDAL tracks, "
              "which open in a web browser or the TIDAL app.";
        return true;
    }

    GUID get_parent() override { return contextmenu_groups::root; }

    bool context_get_display(unsigned p_index, metadb_handle_list_cref p_data,
                             pfc::string_base &p_out, unsigned &p_displayflags,
                             const GUID &p_caller) override {
        size_t count = 0;
        @autoreleasepool {
            count = shareLinksFromHandles(p_data).size();
        }
        if (count == 0) return false;
        if (count > 1) {
            p_out << "Copy " << (unsigned)count << " TIDAL share links";
        } else {
            get_item_name(p_index, p_out);
        }
        return true;
    }

    void context_command(unsigned, metadb_handle_list_cref p_data, const GUID &) override {
        @autoreleasepool {
            std::vector<std::string> links = shareLinksFromHandles(p_data);
            if (links.empty()) return;
            NSMutableArray<NSString *> *lines = [NSMutableArray arrayWithCapacity:links.size()];
            for (const std::string &link : links) {
                NSString *line = [NSString stringWithUTF8String:link.c_str()];
                if (line) [lines addObject:line];
            }
            NSString *text = [lines componentsJoinedByString:@"\n"];
            // Context-menu commands arrive on the main thread; the hop is a
            // guard, NSPasteboard is not safe to touch from anywhere else.
            if ([NSThread isMainThread]) {
                writeToPasteboard(text);
            } else {
                dispatch_async(dispatch_get_main_queue(), ^{ writeToPasteboard(text); });
            }
        }
    }
};

FB2K_SERVICE_FACTORY(TidalShareMenu);

} // anonymous namespace
