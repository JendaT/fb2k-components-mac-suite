//
//  SearchElement.mm
//  foo_simplaylist_mac
//
//  The jl_search layout element (unified-search design 2.1, U2-1): a second ui_element_mac in SimPlaylist's binary,
//  answering only to "jl_search" (core/simplaylist/SearchElementPolicy.h), never to SimPlaylist's own names. Its name, "Search", is
//  user-visible: the shell titles a page tab with it (S17). Its GUID is final from U2-1, as the shell keys its
//  one-of-each rule on it.
//
//  The factory is always registered; nothing else happens until a layout names jl_search. The element's controller is
//  UI/JLSearchController.h.
//

#include "../fb2k_sdk.h"
#include "simplaylist/SearchElementPolicy.h"
#include "../Core/CoreNames.h"
#import "../UI/JLSearchController.h"

namespace {

// {27278802-A1B0-41B6-92EA-49B477F2474A}, minted with uuidgen for U2-1.
const GUID g_guid_jl_search = {0x27278802, 0xa1b0, 0x41b6, {0x92, 0xea, 0x49, 0xb4, 0x77, 0xf2, 0x47, 0x4a}};

class jl_search_ui_element : public ui_element_mac {
public:
    service_ptr instantiate(service_ptr arg) override {
        @autoreleasepool {
            // The layout parameters, as Main.mm unwraps SimPlaylist's; the controller parses them.
            NSDictionary *params = nil;
            if (arg.is_valid()) {
                id obj = fb2k::unwrapNSObject(arg);
                if ([obj isKindOfClass:[NSDictionary class]]) params = (NSDictionary *)obj;
            }
            JLSearchController *controller = [[JLSearchController alloc] initWithParameters:params];
            return fb2k::wrapNSObject(controller);
        }
    }

    bool match_name(const char *name) override { return searchElementMatches(name); }

    fb2k::stringRef get_name() override { return fb2k::makeString("Search"); }

    GUID get_guid() override { return g_guid_jl_search; }
};

FB2K_SERVICE_FACTORY(jl_search_ui_element);

}  // namespace
