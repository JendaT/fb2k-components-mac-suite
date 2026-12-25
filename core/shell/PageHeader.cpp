//
//  PageHeader.cpp
//  foo_jl_shell
//

#include "shell/PageHeader.h"

#include "shell/ShellGeometry.h"

#include <cmath>

JL_COMPONENT_BEGIN(shell)

namespace {

struct BuiltInTitle {
    std::string_view element, title;
};

constexpr BuiltInTitle kTitles[] = {
    {"simplaylist", "Playlist"},
    {"playlist", "Playlist"},  // foobar2000's playlist view, a Preferences choice for the Playlist page
    {"jl_search", "Browser"},  // SimPlaylist's search element, the "SimPlaylist with Browser" choice's page
    {"albumart_ext", "Now Playing"},
    {"spectrum", "Spectrum"},
    {"vectorscope", "Vectorscope"},
    {"biography", "Biography"},
    {"jl_fileinfo", "File Info"},  // SimPlaylist's File Info panel, the inspector's second page (B2)
    {"queue_manager", "Queue"},
    {"plorg", "Playlists"},
    {"playlist-picker", "Playlists"},
};

}  // namespace

std::vector<std::string> pageTitles(const std::vector<std::string>& elements, const std::vector<std::string>& titles,
                                    const std::function<std::string(const std::string&)>& displayName) {
    std::vector<std::string> out;
    for (std::size_t i = 0; i < elements.size(); ++i) {
        const std::string& element = elements[i];
        std::string title = i < titles.size() ? titles[i] : std::string();
        if (title.empty()) {
            const auto* known = std::find_if(std::begin(kTitles), std::end(kTitles), [&](const BuiltInTitle& t) { return t.element == element; });
            title = known != std::end(kTitles) ? std::string(known->title) : displayName(element);
        }
        out.push_back(title.empty() ? element : std::move(title));
    }
    return out;
}

std::optional<SinglePageLabel> singlePageLabel(const std::string& slot, const std::vector<std::string>& elements,
                                               const std::vector<std::string>& titles) {
    if (titles.size() != 1 || elements.size() != 1 || (slot != "sidebar" && slot != "inspector" && slot != "drawer")) return std::nullopt;
    SinglePageLabel label{titles[0], PageIcon::None};
    const std::string& element = elements[0];
    if (element == "biography") label.icon = PageIcon::Person;
    else if (element == "jl_fileinfo") label.icon = PageIcon::Info;
    else if (element == "plorg" || element == "playlist-picker") label.icon = PageIcon::Playlists;
    return label;
}

double accessoryInset(bool corner, double trailingReserve) {
    return std::max(kHeaderSpacing + (corner ? kCompactButtonReserve : 0), trailingReserve);
}

double accessoryRoom(double inset, std::optional<double> accessoryWidth) {
    return inset + (accessoryWidth ? *accessoryWidth + kHeaderSpacing : 0);
}

HeaderDrawing headerDrawing(double width, const HeaderRooms& rooms, bool hasTitle, bool hasIcon, bool increaseContrast) {
    constexpr double kLeastForIcon = 18, kLeastForTitle = 42, kIconAdvance = 21;
    HeaderDrawing out;
    out.sheen = rooms.leading == 0 && rooms.trailing == 0 && !increaseContrast;
    out.separator = {rooms.leading, std::max(0.0, width - rooms.leading - rooms.trailing)};

    double x = std::max(12.0, rooms.leading);
    const double right = width - std::max(10.0, rooms.buttons);
    if (!hasTitle || right - x < kLeastForIcon) return out;
    if (hasIcon) {
        out.icon = {x, kHeaderIconSize};
        x += kIconAdvance;
    }
    if (right - x >= kLeastForTitle) out.title = {x, right - x};
    return out;
}

double headerTitleStart(double headerHeight, double titleHeight) { return std::floor(headerHeight / 2 - titleHeight / 2); }

bool switcherMayHaveIcons(const std::string& slot, const std::vector<std::string>& elements) {
    return slot == "page" && elements.size() == 2 && elements[1] == "albumart_ext" &&
           (elements[0] == "simplaylist" || elements[0] == "playlist");
}

bool switcherIconsFit(double headerWidth, double leadingReserve, double buttons, double textWidth) {
    return headerWidth - switcherMargin(leadingReserve) - buttons >= textWidth + 110;
}

JL_COMPONENT_END
