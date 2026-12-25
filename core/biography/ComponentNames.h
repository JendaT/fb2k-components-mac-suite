#pragma once
// Names and texts this component is known by. Macros, as shared/component_info.h and the About text need them so.
#define JL_COMPONENT_FILE "foo_jl_biography"
#define JL_COMPONENT_TITLE "Artist Biography"
#define JL_LAYOUT_NAME "biography"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "Artist Biography", "Biography", "artist_biography", \
    "foo_jl_biography", "jl_biography"
#define JL_LAYOUT_PARAMETERS ""
#define JL_PREFERENCES_TITLE "Biography"
#define JL_PREFERENCES_PATH "Display > " JL_PREFERENCES_TITLE
#define JL_PREFERENCES_TEXT \
    "The panel has no settings. It follows the playing track or the selected one, whichever changed last."
#define JL_COMPONENT_FEATURES \
    "Features:\n" \
    "- Artist biography from Last.fm, Wikipedia as fallback\n" \
    "- Follows the playing or the selected track, whichever changed last\n" \
    "- Artist images from Fanart.tv, TheAudioDB and Deezer\n" \
    "- Full-size image viewer with keyboard navigation\n" \
    "- Artist tags and biography source\n" \
    "- Automatic caching for offline use"
