#include "simplaylist/StyleMenu.h"
JL_COMPONENT_BEGIN(simplaylist)
namespace {
using Kind = MenuItem::Kind;
MenuItem title(std::string text) { return {.kind = Kind::Heading, .title = std::move(text), .enabled = false}; }
MenuItem separator() { return {.kind = Kind::Separator}; }
}

std::optional<DisplayStyle> layoutStyleOf(std::int64_t value) {
    for (const DisplayStyle style : {kDisplayStyleList, kDisplayStyleRows, kDisplayStyleGrid}) if (value == style) return style;
    return std::nullopt;
}

std::optional<std::int64_t> styleChoiceOf(int id) {
    if (id < kStyleChoiceId || id > kStyleChoiceId + kStyleChoiceSameAsPlaylists) return std::nullopt;
    return id - kStyleChoiceId;
}

std::vector<MenuItem> styleMenu(const StyleMenuFacts& facts) {
    std::vector<MenuItem> menu;
    const bool kind = !facts.layoutStyle && !facts.kindTitle.empty(), follows = kind && facts.kindFollowsPlaylists;
    if (facts.layoutStyle) {
        menu.push_back(title(kStyleMenuLayoutTitle));
        menu.push_back(separator());
    } else if (kind) {
        menu.push_back(title(facts.kindTitle));
        menu.push_back({.id = kStyleChoiceId + static_cast<int>(kStyleChoiceSameAsPlaylists), .title = kStyleMenuSameAsTitle, .checked = follows});
        menu.push_back(separator());
    }
    std::optional<DisplayStyle> section;
    for (std::size_t i = 0; i < kDisplayStyleChoiceCount; ++i) {
        const DisplayStyleChoice& choice = kDisplayStyleChoices[i];
        if (section != choice.style) {
            if (section) menu.push_back(separator());
            section = choice.style;
            menu.push_back(title(displayStyleSectionTitle(choice.style)));
        }
        // One check mark: on "Same as Playlists" while the kind follows, else on what the settings show.
        menu.push_back({.id = kStyleChoiceId + static_cast<int>(i), .title = choice.title, .enabled = !facts.layoutStyle || choice.style == *facts.layoutStyle,
                        .checked = facts.settings && !follows && choiceMatches(*facts.settings, choice)});
    }
    // No style, so the layout doesn't fix it.
    menu.push_back(separator());
    menu.push_back({.id = kAlbumColorsId, .title = kStyleMenuAlbumColorsTitle, .enabled = facts.settings.has_value(), .checked = facts.settings && facts.settings->albumColors});
    return menu;
}

void StyleMenuPreview::menuOpened() {
    // Opened again right after it closed: the same preview goes on.
    revertTimer_.reset();
    endTimer_.reset();
    if (!panel_.styleFixed()) panel_.beginPreview();
}

void StyleMenuPreview::highlighted(std::int64_t choice) {
    waiting_.reset();
    previewTimer_.reset();
    if (panel_.styleFixed()) return;
    waiting_ = choice;
    previewTimer_ = after_(kDelay, [this] { previewWaiting(); });
}

void StyleMenuPreview::menuClosed() {
    waiting_.reset();
    previewTimer_.reset();
    if (panel_.styleFixed()) return;
    // A turn later: an option's action comes after the close, and a submenu that the pointer left can open again at once.
    revertTimer_ = after_(Millis(0), [this] { panel_.revertPreview(); });
}

void StyleMenuPreview::menuReturned() {
    endTimer_.reset();
    if (!panel_.styleFixed()) endTimer_ = after_(Millis(0), [this] { panel_.endPreview(); });
}

void StyleMenuPreview::choiceTaken() {
    albumColorsTaken();
    revertTimer_.reset();
}

void StyleMenuPreview::albumColorsTaken() {
    waiting_.reset();
    previewTimer_.reset();
}

bool StyleMenuPreview::flush() {
    if (!waiting_) return false;
    previewTimer_.reset();
    previewWaiting();
    return true;
}

void StyleMenuPreview::previewWaiting() {
    if (const auto choice = std::exchange(waiting_, std::nullopt)) panel_.preview(*choice);
}
JL_COMPONENT_END
