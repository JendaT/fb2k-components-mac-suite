//
//  FileInfoElement.mm
//  foo_simplaylist_mac
//
//  The jl_fileinfo layout element (display-profiles design B.1): a third ui_element_mac in SimPlaylist's binary, answering
//  only to "jl_fileinfo" (core/simplaylist/FileInfoModel.h, fileInfoElementMatches), never to SimPlaylist's or jl_search's names. Its
//  name, "File Info", is user-visible: the shell titles a page tab with it (B.6). Its GUID is final from B1, as the shell
//  keys its one-of-each rule on it.
//
//  The factory is always registered; nothing else happens until a layout names jl_fileinfo: the panel's callbacks are made
//  with its view (UI/JLFileInfoController.h) and let go of at on_quit (core/simplaylist/fb2k/FileInfoReader.h, fileInfoQuit).
//

#include "../fb2k_sdk.h"
#include "simplaylist/FileInfoModel.h"
#include "../Core/CoreNames.h"
#import "../UI/JLFileInfoController.h"

namespace {

// {4B18CCBD-9078-458B-8622-AC21AD27B8D6}, minted with uuidgen for B1.
const GUID g_guid_jl_fileinfo = {0x4b18ccbd, 0x9078, 0x458b, {0x86, 0x22, 0xac, 0x21, 0xad, 0x27, 0xb8, 0xd6}};

class jl_fileinfo_ui_element : public ui_element_mac {
public:
    service_ptr instantiate(service_ptr arg) override {
        @autoreleasepool {
            // The layout parameters, as Main.mm unwraps SimPlaylist's; the controller parses them.
            NSDictionary *params = nil;
            if (arg.is_valid()) {
                id obj = fb2k::unwrapNSObject(arg);
                if ([obj isKindOfClass:[NSDictionary class]]) params = (NSDictionary *)obj;
            }
            JLFileInfoController *controller = [[JLFileInfoController alloc] initWithParameters:params];
            return fb2k::wrapNSObject(controller);
        }
    }

    bool match_name(const char *name) override { return simplaylist::fileinfo::fileInfoElementMatches(name); }

    fb2k::stringRef get_name() override { return fb2k::makeString("File Info"); }

    GUID get_guid() override { return g_guid_jl_fileinfo; }
};

FB2K_SERVICE_FACTORY(jl_fileinfo_ui_element);

}  // namespace
