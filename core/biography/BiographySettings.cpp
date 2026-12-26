#include "biography/BiographySettings.h"
#include "biography/TextChoice.h"
#include "common/Numbers.h"
#include "common/Text.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
using Kind = SettingRow::Kind;
constexpr std::uint64_t kMegabyte = 1024 * 1024;
constexpr std::string_view kRowClear = "clear", kRowForget = "forget";

struct Choice {
    const char* key;
    std::int64_t fallback;
    std::vector<std::pair<std::int64_t, std::string>> all;
    std::int64_t read(SettingsStore& store) const {
        const std::int64_t stored = store.getInt(key, fallback);
        return std::ranges::any_of(all, [&](const auto& one) { return one.first == stored; }) ? stored : fallback;
    }
};
Choice follow() { return {kKeyFollow, 0, {{0, "Whichever changed last"}, {1, "Playing track"}, {2, "Selected track, else playing"}}}; }
Choice textFirst() { return {kKeyTextFirst, 0, {{0, "Wikipedia"}, {1, "Last.fm"}, {2, "TheAudioDB"}}}; }
Choice textSize() { return {kKeyTextSize, 13, {{11, "Small"}, {13, "Normal"}, {15, "Large"}, {17, "Very large"}}}; }
Choice keepDays() { return {kKeyKeepDays, 7, {{1, "1 day"}, {7, "7 days"}, {30, "30 days"}}}; }
Choice pictureLimit() { return {kKeyPictureLimit, 200, {{100, "100 MB"}, {200, "200 MB"}, {500, "500 MB"}, {1000, "1 GB"}}}; }

// Wikipedia's names. New ones get the next number, wherever they stand.
struct Language { std::int64_t number; const char *code, *name; };
constexpr Language kLanguages[] = {
    {1, "en", "English"}, {2, "cs", "\xC4\x8C" "e\xC5\xA1tina"}, {3, "da", "Dansk"}, {4, "de", "Deutsch"}, {5, "es", "Espa\xC3\xB1ol"},
    {6, "fr", "Fran\xC3\xA7" "ais"}, {7, "it", "Italiano"}, {8, "hu", "Magyar"}, {9, "nl", "Nederlands"}, {10, "no", "Norsk"}, {11, "pl", "Polski"},
    {12, "pt", "Portugu\xC3\xAAs"}, {13, "sk", "Sloven\xC4\x8Dina"}, {14, "fi", "Suomi"}, {15, "sv", "Svenska"}, {16, "tr", "T\xC3\xBCrk\xC3\xA7" "e"},
    {17, "ru", "\xD0\xA0\xD1\x83\xD1\x81\xD1\x81\xD0\xBA\xD0\xB8\xD0\xB9"},
    {18, "uk", "\xD0\xA3\xD0\xBA\xD1\x80\xD0\xB0\xD1\x97\xD0\xBD\xD1\x81\xD1\x8C\xD0\xBA\xD0\xB0"},
    {19, "ja", "\xE6\x97\xA5\xE6\x9C\xAC\xE8\xAA\x9E"}, {20, "zh", "\xE4\xB8\xAD\xE6\x96\x87"}, {21, "ko", "\xED\x95\x9C\xEA\xB5\xAD\xEC\x96\xB4"}};
Choice language() {
    Choice c{kKeyLanguage, 0, {{0, "Same as the system"}}};
    for (const Language& one : kLanguages) c.all.emplace_back(one.number, one.name);
    return c;
}

bool isOn(SettingsStore& store, const char* key) { return store.getBool(key, true); }
bool hasLastFm(SettingsStore& store) { return isOn(store, kKeyTextLastFm); }
bool hasPictures(SettingsStore& store) { return isOn(store, kKeyPictures); }

SettingRow heading(const char* label) { return {.kind = Kind::Heading, .label = label}; }
SettingRow note(std::string_view id, const char* label) { return {.kind = Kind::Note, .id = std::string(id), .label = label}; }
SettingRow choice(Choice c, const char* label, const char* help) {
    SettingRow r{.kind = Kind::Choice, .id = c.key, .label = label, .help = help, .key = c.key, .fallback = static_cast<double>(c.fallback)};
    r.choices = c.all;
    r.read = [c = std::move(c)](SettingsStore& store) { return static_cast<double>(c.read(store)); };
    return r;
}
SettingRow toggle(const char* key, bool fallback, const char* label, const char* help = "", bool (*enabled)(SettingsStore&) = nullptr) {
    SettingRow r{.kind = Kind::Toggle, .id = key, .label = label, .help = help, .key = key, .fallback = fallback ? 1.0 : 0.0};
    if (enabled) r.enabled = enabled;
    return r;
}
SettingRow besides(SettingRow r, const char* spoken) { r.sameLine = true; r.spokenName = spoken; return r; }
SettingRow button(std::string_view id, const char* label, std::function<void()> action) {
    SettingRow r{.kind = Kind::Button, .id = std::string(id), .label = label};
    r.write = [action = std::move(action)](SettingsStore&, double) { if (action) action(); };
    return r;
}
}

Rules readRules(SettingsStore& store, std::span<const std::string> system) {
    const std::int64_t chosen = language().read(store);
    const auto known = std::ranges::find(kLanguages, chosen, &Language::number);
    return {
        .textFirst = static_cast<Rules::TextFirst>(textFirst().read(store)),
        .textFromWikipedia = isOn(store, kKeyTextWikipedia),
        .textFromLastFm = isOn(store, kKeyTextLastFm),
        .textFromAudioDb = isOn(store, kKeyTextAudioDb),
        .languages = known == std::end(kLanguages) ? wikipediaLanguages(system) : std::vector<std::string>{known->code},
        .pictures = isOn(store, kKeyPictures),
        .picturesFromFanartTv = isOn(store, kKeyPicturesFanartTv),
        .picturesFromAudioDb = isOn(store, kKeyPicturesAudioDb),
        .picturesFromCommons = isOn(store, kKeyPicturesCommons),
        .picturesFromDeezer = isOn(store, kKeyPicturesDeezer),
        .logos = store.getBool(kKeyLogos, false),
        .tags = isOn(store, kKeyTags),
        .similar = isOn(store, kKeySimilar),
        .keepFor = std::chrono::hours(24 * keepDays().read(store)),
    };
}

Follow readFollow(SettingsStore& store) { return static_cast<Follow>(follow().read(store)); }
double readTextSize(SettingsStore& store) { return static_cast<double>(textSize().read(store)); }
std::uint64_t readPictureLimit(SettingsStore& store) { return static_cast<std::uint64_t>(pictureLimit().read(store)) * kMegabyte; }

std::optional<Follow> followNamed(std::string_view name) {
    const std::string low = text::lowerAscii(name);
    if (low == "last") return Follow::Last;
    if (low == "playing") return Follow::Playing;
    if (low == "selection") return Follow::SelectionFirst;
    return std::nullopt;
}

std::vector<SettingRow> preferencesRows(PageActions actions) {
    std::vector<SettingRow> rows{
        heading("Artist"),
        choice(follow(), "Follow:", "Which track the panels show. A panel's layout line can say something else: biography follow=playing"),

        heading("Text"),
        choice(textFirst(), "Prefer:", "This source's text comes first, the others step in where it has none"),
        note("text", "Use:"),
        besides(toggle(kKeyTextWikipedia, true, "Wikipedia"), "Text from Wikipedia"),
        besides(toggle(kKeyTextLastFm, true, "Last.fm", "Tags and similar artists come from Last.fm too"), "Text from Last.fm"),
        besides(toggle(kKeyTextAudioDb, true, "TheAudioDB"), "Text from TheAudioDB"),
        choice(language(), "Language:", "Of Wikipedia's and TheAudioDB's texts. English is the last resort"),
        choice(textSize(), "Size:", ""),
        toggle(kKeyTags, true, "Show tags", "", hasLastFm),
        toggle(kKeySimilar, true, "Show similar artists", "", hasLastFm),
        note("about", "Every text and picture names its source. Artist names are sent to the services that are switched on, and to MusicBrainz."),

        heading("Pictures"),
        toggle(kKeyPictures, true, "Show pictures", "Without them no service is asked for any"),
        note("pictures", "From:"),
        besides(toggle(kKeyPicturesFanartTv, true, "Fanart.tv", "", hasPictures), "Pictures from Fanart.tv"),
        besides(toggle(kKeyPicturesAudioDb, true, "TheAudioDB", "", hasPictures), "Pictures from TheAudioDB"),
        besides(toggle(kKeyPicturesDeezer, true, "Deezer", "", hasPictures), "Pictures from Deezer"),
        toggle(kKeyPicturesCommons, true, "Wikimedia Commons", "", hasPictures),
        toggle(kKeyLogos, false, "Include logos and banners", "At the end of the strip", hasPictures),

        heading("Saved data"),
        choice(keepDays(), "Look again after:", "What is older still shows while it is renewed, Last.fm's for at most 30 days"),
        choice(pictureLimit(), "Picture storage:", "The pictures that weren't used for longest go first"),
        button(kRowClear, "Clear Saved Texts and Pictures...", std::move(actions.clearSaved)),
        note(kRowUsed, ""),
        button(kRowForget, "Forget My Corrections...", std::move(actions.forgetCorrections)),
        note("folders", "Nothing is written to your music folders."),
    };
    std::ranges::find(rows, kKeyPicturesCommons, &SettingRow::id)->spokenName = "Pictures from Wikimedia Commons";
    std::ranges::find(rows, kRowForget, &SettingRow::id)->enabled = [](SettingsStore& store) { return !store.getString(kKeyChoices, "").empty(); };
    return rows;
}

Prompt questionBefore(const SettingRow& button) {
    if (button.id == kRowClear)
        return {.title = "Clear the saved texts and pictures?", .message = "They are looked up again when an artist is shown. Your corrections stay.",
                .buttons = {"Clear", "Cancel"}, .cancel = 1};
    return {.title = "Forget your corrections?", .message = "The artists you chose, and the pictures you hid or made the main one. This can't be undone.",
            .buttons = {"Forget", "Cancel"}, .cancel = 1, .warning = true};
}

std::string usedText(std::uint64_t bytes) {
    if (bytes < kMegabyte) return "Less than 1 MB used";
    return num::fixed(static_cast<double>(bytes) / static_cast<double>(kMegabyte), 0) + " MB used";
}
JL_COMPONENT_END
