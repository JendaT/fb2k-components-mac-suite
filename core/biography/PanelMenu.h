#pragma once
#include "biography/ArtistPage.h"
#include "common/Input.h"
JL_COMPONENT_BEGIN(biography)
// The context menus of the panel and of a picture in its strip. BiographyPanel does what they say.
enum MenuCommand : int {
    kMenuBack = 1, kMenuRefresh, kMenuStay, kMenuChooseArtist, kMenuCopyText, kMenuPreferences, kMenuShowHidden,
    kMenuFullScreen, kMenuMainPicture, kMenuHidePicture, kMenuCopyPicture, kMenuPicturePage,
    kMenuText = 100,                                               // and the number of its source
    kMenuLink = 200,                                               // and the place in pageLinks()
    kMenuArtist = 300,                                             // and the place among the track's artists
};

struct MenuFacts {
    ArtistPage page = {};                                          // as it shows; without an artist: nothing is known yet
    std::vector<std::string> artists = {};                         // of the track
    std::size_t artist = 0;                                        // which of them shows; any other number: none
    std::string back = {};                                         // whom one can go back to
    bool hasArtist = false, stays = false, canChoose = false;
};
std::vector<MenuItem> panelMenu(const MenuFacts& facts);
std::vector<MenuItem> imageMenu(const ArtistImage& image, const ArtistPage& page, bool main);   // of a picture on this page; main: the user has put it first
std::vector<ArtistLink> pageLinks(const ArtistPage& page);         // the artist's pages in the web, in the menu's order
std::string backTitle(const std::string& artist);
JL_COMPONENT_END
