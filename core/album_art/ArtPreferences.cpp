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

    SettingRow automatic = choice(settingKey(kAutoModeKey), "Playing album has no cover:", "Ten seconds after a track of it has started", static_cast<int>(AutoMode::Off),
                                  {{static_cast<int>(AutoMode::Off), "Do nothing"}, {static_cast<int>(AutoMode::Show), "Show one without saving it"},
                                   {static_cast<int>(AutoMode::Save), "Save one to the album folder"}});
    automatic.spokenName = "When the album I play has no cover";
    automatic.read = [](SettingsStore& store) { return static_cast<double>(storedAutoMode(store)); };
    SettingRow smallest = choice(settingKey(kSmallestKey), "Smallest size:", "Of the shorter side", kSmallestDefault, {});
    for (const int pixels : kSmallestChoices) smallest.choices.emplace_back(pixels, std::to_string(pixels) + " pixels");
    smallest.read = [](SettingsStore& store) { return static_cast<double>(storedSmallest(store)); };
    SettingRow autoState = note(kRowAutoState, "");
    autoState.format = [ask = hooks.automatic](double) { return ask(); };

    SettingRow selected = note(kRowSelected, "");
    selected.format = [ask = hooks.selected](double) {
        const std::string now = ask();
        return now.empty() ? "For other albums: select them in a list and choose \"Find Covers for Selected Albums\" in the right-click menu" : "Selected albums: " + now;
    };
    SettingRow stop{.kind = Kind::Button, .id = std::string(kRowStopSelected), .label = "Stop", .sameLine = true};
    stop.spokenName = "Stop looking for covers for the selected albums";
    stop.visible = [ask = hooks.selected](SettingsStore&) { return !ask().empty(); };

    SettingRow shown = note(kRowShown, "");
    shown.format = [ask = hooks.shown](double) {
        constexpr std::uint64_t kMega = 1'000'000;
        const std::uint64_t bytes = ask();
        return "Covers shown without saving: " + (bytes == 0 ? "none" : std::to_string((bytes + kMega - 1) / kMega) + " MB");
    };
    SettingRow clear{.kind = Kind::Button, .id = std::string(kRowClearShown), .label = "Clear", .sameLine = true};
    clear.spokenName = "Clear the covers shown without saving";
    clear.visible = [ask = hooks.shown](SettingsStore&) { return ask() > 0; };

    return {
        heading("Automatic covers"),
        std::move(automatic),
        note("auto.help", "Only covers proved by the track list or a MusicBrainz id. Never replaces a file, never changes your music files. Singles need a MusicBrainz id."),
        std::move(smallest),
        note(kRowSkipFolders, "Never save in:"),
        note("auto.skip.help", "These folders and all inside. Add your Intake income folders here."),
        std::move(autoState),
        std::move(selected),
        std::move(stop),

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

        heading("Saved covers"),
        note(kRowSavedCovers, ""),
        note("saved.help", "The last 200 pictures saved to album folders. Undo moves the file to the Trash and puts a replaced one back. The album then gets no automatic one."),
        std::move(shown),
        std::move(clear),
    };
}

JL_COMPONENT_END
