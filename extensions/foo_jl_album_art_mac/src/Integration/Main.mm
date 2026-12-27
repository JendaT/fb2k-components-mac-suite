//
//  Main.mm
//  foo_jl_album_art_mac
//
//  The About text, the layout element and the preferences page; the callbacks are in
//  core/album_art/fb2k/ArtCallbacks.cpp
//

#include "../fb2k_sdk.h"
#include "../../../../shared/common_about.h"
#include "ComponentInfo.h"
#include "../../../../shared/version.h"

#import "../UI/AlbumArtController.h"
#import "../UI/AlbumArtPreferences.h"

// Component version declaration with unified branding
JL_COMPONENT_ABOUT(
    "Album Art (Extended)",
    ALBUMART_VERSION,
    "Extended album art viewer for foobar2000 macOS\n\n"
    "Layout element: " JL_LAYOUT_NAME "\n"
    "Layout parameters: " JL_LAYOUT_PARAMETERS "\n"
    "Preferences: " JL_PREFERENCES_PATH "\n\n"
    "Features:\n"
    "- Hero view (the default): the cover on a background made from it, with title, artist and album; "
    "Classic view is in the right-click menu. In JL Shell's Now Playing page it follows the playing track\n"
    "- Hero: arrows, dots, the arrow keys, a swipe or the menu switch between the track's images; "
    "Slideshow (on by default, 5 to 30 seconds) steps through them\n"
    "- Front, back, disc, icon and artist artwork\n"
    "- Shows the selected track, falls back to now playing\n"
    "- Classic: hover arrows cycle through the available types, the right-click menu switches type\n"
    "- Find covers: Cover Art Archive, iTunes, Deezer, and TIDAL with the suite's Tidal component; "
    "results are compared with the album in the folder\n"
    "- Look at the results in full size, pick several at once\n"
    "- Save the original picture to the album folder and/or embed it in file tags; replacing one always asks\n"
    "- Automatic covers (off by default): saves a cover when the album that plays has none, only a proved one and never over a file\n"
    "- Or shows such a cover without saving it, in every panel that asks foobar2000 for it\n"
    "- Find Covers for Selected Albums, in the right-click menu of tracks in any list: the same for the albums you select\n"
    "- Undo for every picture saved to a folder"
);

VALIDATE_COMPONENT_FILENAME("foo_jl_album_art.component");

// UI Element service registration (embeddable view)
namespace {
    static const GUID g_guid_album_art_ext = {
        0x8B2F4A1E, 0x3C5D, 0x7E9F,
        {0xAB, 0xCD, 0x12, 0x34, 0x56, 0x78, 0x9A, 0xBC}
    };

    class album_art_ext_ui_element : public ui_element_mac {
    public:
        service_ptr instantiate(service_ptr arg) override {
            @autoreleasepool {
                // Unwrap layout parameters
                NSDictionary<NSString*, NSString*>* params = nil;
                if (arg.is_valid()) {
                    id obj = fb2k::unwrapNSObject(arg);
                    if ([obj isKindOfClass:[NSDictionary class]]) {
                        params = (NSDictionary<NSString*, NSString*>*)obj;
                    }
                }

                AlbumArtController* controller = [[AlbumArtController alloc] initWithParameters:params];
                return fb2k::wrapNSObject(controller);
            }
        }

        // Layout editor recognizes components by name - use unique names to avoid clash with built-in
        bool match_name(const char* name) override {
            return JLMatchesLayoutName(name);
        }

        fb2k::stringRef get_name() override {
            return fb2k::makeString("Album Art (Extended)");
        }

        GUID get_guid() override {
            return g_guid_album_art_ext;
        }
    };

    FB2K_SERVICE_FACTORY(album_art_ext_ui_element);

    constexpr GUID g_guid_preferences_page = {0x633efbcd, 0xcd2c, 0x43f6, {0x85, 0xab, 0xec, 0xbb, 0x21, 0xf8, 0x30, 0x89}};

    class album_art_preferences_page : public preferences_page {
    public:
        service_ptr instantiate() override {
            @autoreleasepool {
                return fb2k::wrapNSObject([[AlbumArtPreferences alloc] init]);
            }
        }
        const char* get_name() override { return JL_PREFERENCES_TITLE; }
        GUID get_guid() override { return g_guid_preferences_page; }
        GUID get_parent_guid() override { return guid_display; }
    };

    FB2K_SERVICE_FACTORY(album_art_preferences_page);
}

void AlbumArtOpenPreferences(void) { ui_control::get()->show_preferences(g_guid_preferences_page); }
