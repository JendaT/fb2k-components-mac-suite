#include "scrobble/PreferencesPage.h"

#include "scrobble/ComponentNames.h"
#include "scrobble/ServiceInfo.h"
#include "scrobble/WidgetTypes.h"

JL_COMPONENT_BEGIN(scrobble)

static constexpr std::pair<std::int64_t, const char*> kDurations[] = {
    {0, "No caching"},     {60, "1 minute"},   {120, "2 minutes"},  {300, "5 minutes"},   {600, "10 minutes"},    {1800, "30 minutes"},    {3600, "1 hour"},
    {14400, "4 hours"},    {43200, "12 hours"}, {86400, "1 day"},   {172800, "2 days"},   {604800, "7 days"},     {2592000, "30 days"},    {15552000, "180 days"},
};

/// The next longer one on offer, or the longest
static double shownDuration(SettingsStore& store) {
    const std::int64_t stored = store.getInt(Settings::kCacheDuration.key, Settings::kCacheDuration.fallback);
    for (const auto& [seconds, title] : kDurations)
        if (stored <= seconds) return static_cast<double>(seconds);
    return static_cast<double>(std::rbegin(kDurations)->first);
}

PreferencesPage preferencesPage() {
    using Kind = SettingRow::Kind;
    constexpr double kLeft = 20, kIndent = 16, kRow = 24, kGap = 16;
    PreferencesPage page{.title = JL_COMPONENT_TITLE, .size = {450, 350}, .height = 0, .titleAt = {kLeft, 20}, .rows = {}, .right = kLeft, .checkboxWidth = 170, .buttonWidth = 96, .pictureSide = 18, .serviceSpacing = 8, .queueHeight = 140,
                         .columns = {{QueueColumn::What::Service, "Service", 80, 50},
                                     {QueueColumn::What::Artist, "Artist", 120, 60},
                                     {QueueColumn::What::Title, "Title", 120, 60},
                                     {QueueColumn::What::Album, "Album", 100, 40},
                                     {QueueColumn::What::Date, "Date", 110, 80}}};
    double y = 50;
    const auto add = [&](Kind kind, std::string id, const char* label, double height) -> SettingRow& {
        SettingRow row;
        row.kind = kind;
        row.id = std::move(id);
        row.label = label;
        page.rows.push_back({std::move(row), {kind == Kind::Heading ? kLeft : kLeft + kIndent, y}});
        y += height;
        return page.rows.back().row;
    };
    const auto toggle = [&](const BoolSetting& s, const char* label, double height = kRow) {
        SettingRow& row = add(Kind::Toggle, s.key, label, height);
        row.key = s.key;
        row.fallback = s.fallback ? 1 : 0;
    };

    add(Kind::Heading, "", "Services", kRow);
    for (const ServiceInfo& info : kServices) add(Kind::Note, std::string(kServiceRow) + info.id, info.name, 26);
    y += kGap;

    add(Kind::Heading, "", "Scrobbling Options", kRow);
    toggle(Settings::kScrobbling, "Enable scrobbling");
    toggle(Settings::kNowPlaying, "Send Now Playing notifications");
    toggle(Settings::kLibraryOnly, "Only scrobble tracks in Media Library");
    toggle(Settings::kDynamicSources, "Scrobble from dynamic sources (radio, etc.)", kRow + kGap);

    add(Kind::Heading, "", "Widget Settings", kRow);
    SettingRow& duration = add(Kind::Choice, Settings::kCacheDuration.key, "Cache chart data for:", kRow);
    duration.key = Settings::kCacheDuration.key;
    for (const auto& [seconds, title] : kDurations) duration.choices.emplace_back(seconds, title);
    duration.fallback = static_cast<double>(Settings::kCacheDuration.fallback);
    duration.read = shownDuration;

    SettingRow& style = add(Kind::Choice, Settings::kDisplayStyle.key, "Display style:", kRow);
    style.key = Settings::kDisplayStyle.key;
    style.choices = {{static_cast<std::int64_t>(DisplayStyle::Grid), "Default (Grid)"}, {static_cast<std::int64_t>(DisplayStyle::Bubbles), "Playback 2025 (Bubbles)"}};
    style.read = [](SettingsStore& s) { return static_cast<double>(styleOfSetting(s.getString(Settings::kDisplayStyle.key, Settings::kDisplayStyle.fallback))); };
    style.write = [](SettingsStore& s, double v) { s.setString(Settings::kDisplayStyle.key, settingOf(static_cast<DisplayStyle>(static_cast<int>(v)))); };

    toggle(Settings::kStreakDisplay, "Show listening streak in footer");
    toggle(Settings::kGlassBackground, "Use glass background effect");
    SettingRow& colour = add(Kind::Colour, Settings::kBackgroundColor.key, "Background color:", kRow + kGap);
    colour.help = "(disabled when glass is on)";
    colour.key = Settings::kBackgroundColor.key;
    colour.fallback = static_cast<double>(Settings::kBackgroundColor.fallback);
    colour.enabled = [](SettingsStore& s) { return !s.getBool(Settings::kGlassBackground.key, Settings::kGlassBackground.fallback); };

    add(Kind::Heading, "", "Scrobble Queue", kRow);
    add(Kind::Note, kQueueListRow, "", page.queueHeight + 8);
    add(Kind::Button, kDeleteRow, "Delete Selected", 28 + kGap);
    add(Kind::Note, kFooterRow, "Scrobbles tracks after 50% or 4 minutes of playback.", kRow);
    page.height = y;
    return page;
}

JL_COMPONENT_END
