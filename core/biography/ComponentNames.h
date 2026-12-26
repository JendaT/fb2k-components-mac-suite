#pragma once
// Names and texts this component is known by. Macros, as shared/component_info.h and the About text need them so.
#define JL_COMPONENT_FILE "foo_jl_biography"
#define JL_COMPONENT_TITLE "Artist Biography"
#define JL_LAYOUT_NAME "biography"
// Other names match_name accepts. Never drop one: saved layouts refer to them.
#define JL_LAYOUT_ALIASES "Artist Biography", "Biography", "artist_biography", \
    "foo_jl_biography", "jl_biography"
#define JL_LAYOUT_PARAMETERS "follow=last|playing|selection"
#define JL_PREFERENCES_TITLE "Biography"
#define JL_PREFERENCES_PATH "Display > " JL_PREFERENCES_TITLE
#define JL_COMPONENT_FEATURES \
    "Features:\n" \
    "- Text from Wikipedia, Last.fm and TheAudioDB, in your languages where there is one\n" \
    "- Pictures from Fanart.tv, TheAudioDB, Wikimedia Commons and Deezer, with a full-screen viewer\n" \
    "- Names and links the source of every text and picture\n" \
    "- Finds the right artist by the IDs in your tags, the album or your own choice\n" \
    "- Follows the playing or the selected track, whichever changed last\n" \
    "- Tags and similar artists from Last.fm\n" \
    "- Keeps texts and pictures for offline use; writes nothing to your music folders"
