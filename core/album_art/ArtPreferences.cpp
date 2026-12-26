#include "album_art/ArtPreferences.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

using Kind = SettingRow::Kind;

SettingRow heading(const char* label) { return {.kind = Kind::Heading, .label = label}; }
SettingRow note(std::string_view id, const char* label) { return {.kind = Kind::Note, .id = std::string(id), .label = label}; }
SettingRow besides(SettingRow row) { row.sameLine = true; return row; }

SettingRow toggle(std::string key, const char* label) {
    SettingRow row{.kind = Kind::Toggle, .id = key, .label = label, .key = std::move(key), .fallback = 1};
    return row;
}
SettingRow source(const char* id, const char* label) {
    SettingRow row = toggle(sourceKey(id), label);
    row.spokenName = std::string("Covers from ") + label;
    return row;
}
SettingRow choice(std::string key, const char* label, const char* help, int fallback, std::vector<std::pair<std::int64_t, std::string>> choices) {
    SettingRow row{.kind = Kind::Choice, .id = key, .label = label, .help = help, .key = std::move(key), .fallback = static_cast<double>(fallback)};
    row.choices = std::move(choices);
    return row;
}

}  // namespace

const char* tidalStateText(TidalState state) {
    switch (state) {
        case TidalState::Ready: return "Ready";
        case TidalState::SignedOut: return "Sign in in the Tidal component";
        case TidalState::Offline: return "Offline";
        case TidalState::NotInstalled: return "Tidal component not installed";
        case TidalState::DeveloperAccount: return "Using your developer account";
    }
    return "";
}

std::vector<SettingRow> artPage(const ArtPageHooks& hooks) {
    SettingRow tidal = source("tidal", "TIDAL");
    tidal.enabled = [ask = hooks.tidal](SettingsStore&) { return ask() != TidalState::NotInstalled; };
    SettingRow tidalState = note(kRowTidalState, "");
    tidalState.format = [ask = hooks.tidal](double) { return std::string(tidalStateText(ask())); };

    // What the panels make of a number or word that isn't on offer, the page shows too: the rows read as they do.
    SettingRow name = choice(settingKey(kSaveNameKey), "File name for front covers:", "The ending follows the picture: .jpg or .png", static_cast<int>(CoverName::Cover),
                             {{static_cast<int>(CoverName::Cover), "cover"}, {static_cast<int>(CoverName::Front), "front"}, {static_cast<int>(CoverName::Folder), "folder"}});
    name.read = [](SettingsStore& store) { return static_cast<double>(storedCoverName(store)); };
    SettingRow manual = choice(settingKey(kSaveManualKey), "When I save a cover myself:", "Before a file is replaced you are always asked", static_cast<int>(SaveManual::Ask),
                               {{static_cast<int>(SaveManual::Ask), "Ask every time"}, {static_cast<int>(SaveManual::Folder), "Album folder"},
                                {static_cast<int>(SaveManual::Tags), "Audio file tags"}, {static_cast<int>(SaveManual::Both), "Both"}});
    manual.read = [](SettingsStore& store) { return static_cast<double>(storedSaveManual(store)); };

    SettingRow layout = choice(settingKey(viewKey(HostSlot::Classic)), "Panels in layouts:", "", static_cast<int>(ViewChoice::Hero),
                               {{static_cast<int>(ViewChoice::Hero), "Hero"}, {static_cast<int>(ViewChoice::Classic), "Classic"}});
    layout.read = [](SettingsStore& store) { return static_cast<double>(resolveView(std::nullopt, false, storedView(store, HostSlot::Classic))); };
    layout.write = [](SettingsStore& store, double view) { storeView(store, HostSlot::Classic, static_cast<ViewChoice>(static_cast<int>(view))); };
    SettingRow slideshow = toggle(settingKey(kSlideshowKey), "Slideshow");
    slideshow.help = "In the Hero view";
    SettingRow every = choice(settingKey(kSlideshowSecondsKey), "Change every:", "", kSlideshowSecondsDefault, {});
    for (const int seconds : kSlideshowSecondsChoices) every.choices.emplace_back(seconds, std::to_string(seconds) + " seconds");
    every.read = [](SettingsStore& store) { return static_cast<double>(storedSlideshow(store).seconds); };
    every.enabled = [](SettingsStore& store) { return storedSlideshow(store).on; };

    return {
        heading("Sources"),
        note("sources", "Look for covers in:"),
        besides(source("caa", "Cover Art Archive (MusicBrainz)")),
        std::move(tidal),
        besides(std::move(tidalState)),
        source("itunes", "iTunes"),
        source("deezer", "Deezer"),
        note("sources.help", "Artist and album names are sent to the sources that are on. Pictures belong to their owners; see each service's terms."),

        heading("Saving"),
        std::move(name),
        std::move(manual),

        heading("View"),
        std::move(layout),
        std::move(slideshow),
        std::move(every),
        note("view.help", "Per panel: view=hero or view=classic in the layout. In JL Shell each place keeps its own choice, in the panel's right-click menu."),
    };
}

JL_COMPONENT_END
