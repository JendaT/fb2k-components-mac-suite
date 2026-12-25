#include "biography/PanelMenu.h"
#include "biography/CreditText.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
MenuItem command(int id, std::string title, bool enabled = true) { return {.id = id, .title = std::move(title), .enabled = enabled}; }
MenuItem submenu(std::string title, std::vector<MenuItem> children) {
    const bool any = !children.empty();
    return {.kind = MenuItem::Kind::Submenu, .title = std::move(title), .enabled = any, .children = std::move(children)};
}
const MenuItem kLine{.kind = MenuItem::Kind::Separator};
}

std::string backTitle(const std::string& artist) { return "Back to " + artist; }

std::vector<ArtistLink> pageLinks(const ArtistPage& page) {
    constexpr std::string_view order[] = {"Wikipedia", "Last.fm", "MusicBrainz", "Discogs", "Bandcamp", "SoundCloud", "Homepage"};
    std::vector<ArtistLink> all = page.links;
    if (!page.lastFmUrl.empty() && std::ranges::find(all, "Last.fm", &ArtistLink::title) == all.end()) all.push_back({"Last.fm", page.lastFmUrl});
    std::erase_if(all, [](const ArtistLink& l) { return webUrl(l.url).empty(); });
    std::ranges::stable_sort(all, {}, [&](const ArtistLink& l) {   // "Wikipedia (hu)" too
        return std::ranges::find_if(order, [&](std::string_view title) { return l.title.starts_with(title); }) - std::begin(order);
    });
    return all;
}

std::vector<MenuItem> panelMenu(const MenuFacts& f) {
    std::vector<MenuItem> items;
    if (!f.back.empty()) items.insert(items.end(), {command(kMenuBack, backTitle(f.back)), kLine});
    items.push_back(command(kMenuRefresh, "Refresh", f.hasArtist));
    items.push_back(command(kMenuStay, "Stay on This Artist", f.hasArtist || f.stays));
    items.back().checked = f.stays;
    items.push_back(command(kMenuChooseArtist, "Choose Artist...", f.canChoose));
    if (f.artists.size() > 1) {
        std::vector<MenuItem> all;
        for (std::size_t i = 0; i < f.artists.size(); ++i) {
            all.push_back(command(kMenuArtist + static_cast<int>(i), f.artists[i]));
            all.back().checked = i == f.artist;
        }
        items.push_back(submenu("Artists on This Track", std::move(all)));
    }
    items.push_back(kLine);

    std::vector<MenuItem> texts = textMenu(f.page);
    std::erase_if(texts, [](const MenuItem& i) { return i.kind == MenuItem::Kind::Separator || i.id == kOpenSourcePage; });
    for (MenuItem& i : texts) i.id += kMenuText;
    items.push_back(submenu("Text From", std::move(texts)));
    std::vector<MenuItem> links;
    for (const ArtistLink& l : pageLinks(f.page)) links.push_back(command(kMenuLink + static_cast<int>(links.size()), l.title));
    items.push_back(submenu("Open", std::move(links)));
    items.push_back(command(kMenuCopyText, "Copy Text", !f.page.texts.empty()));
    if (f.page.hasHidden) items.push_back(command(kMenuShowHidden, "Show Hidden Pictures"));   // maybe there is no other picture to click on
    items.insert(items.end(), {kLine, command(kMenuPreferences, "Biography Preferences...")});
    return items;
}

std::vector<MenuItem> imageMenu(const ArtistImage& image, const ArtistPage& page, bool main) {
    std::vector<MenuItem> items = {command(kMenuFullScreen, "View Full Screen"), kLine, command(kMenuMainPicture, "Use as Main Picture", page.canCorrect),
                                   command(kMenuHidePicture, "Hide This Picture", page.canCorrect), command(kMenuShowHidden, "Show Hidden Pictures", page.hasHidden), kLine,
                                   command(kMenuCopyPicture, "Copy Picture"), command(kMenuPicturePage, "Open Source Page", !webUrl(image.credit.pageUrl).empty())};
    items[2].checked = main;
    return items;
}
JL_COMPONENT_END
