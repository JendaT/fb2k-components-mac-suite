#include "biography/BiographySettings.h"
#include "common/tests/Check.h"
#include <algorithm>
using namespace jl;
using namespace jl::biography;

namespace {
using Kind = SettingRow::Kind;
const std::vector<std::string> kSystem = {"cs-CZ", "de-DE"};
constexpr const char* kSwitches[] = {kKeyTextWikipedia, kKeyTextLastFm, kKeyTextAudioDb, kKeyPictures, kKeyPicturesFanartTv, kKeyPicturesAudioDb,
                                     kKeyPicturesCommons, kKeyPicturesDeezer, kKeyLogos, kKeyTags, kKeySimilar};

struct Page {
    std::unique_ptr<SettingsStore> store = makeMemorySettings();
    int cleared = 0, forgotten = 0;
    std::vector<SettingRow> rows = preferencesRows({[this] { ++cleared; }, [this] { ++forgotten; }});
    const SettingRow& row(std::string_view id) const { return *std::ranges::find(rows, id, &SettingRow::id); }
    bool enabled(std::string_view id) { return !row(id).enabled || row(id).enabled(*store); }
    double value(std::string_view id) { return settingValue(row(id), *store); }
    Rules rules() { return readRules(*store, kSystem); }
};
}

TEST(the_keys) {                                                   // they are in the users' settings
    CHECK_EQ(std::string(kKeyFollow), "foo_jl_biography.follow");
    CHECK_EQ(std::string(kKeyTextFirst), "foo_jl_biography.text_first");
    CHECK_EQ(std::string(kKeyLanguage), "foo_jl_biography.language");
    CHECK_EQ(std::string(kKeyTextSize), "foo_jl_biography.text_size");
    CHECK_EQ(std::string(kKeyKeepDays), "foo_jl_biography.keep_days");
    CHECK_EQ(std::string(kKeyPictureLimit), "foo_jl_biography.picture_limit_mb");
    CHECK_EQ(std::string(kKeyChoices), "foo_jl_biography.choices");
    const char* names[] = {"text_wikipedia", "text_lastfm", "text_audiodb", "pictures", "pictures_fanarttv", "pictures_audiodb", "pictures_commons",
                           "pictures_deezer", "logos", "tags", "similar"};
    for (std::size_t i = 0; i < std::size(names); ++i) CHECK_EQ(std::string(kSwitches[i]), "foo_jl_biography." + std::string(names[i]));
}

TEST(a_new_profile) {
    Page p;
    CHECK(p.rules() == Rules{.languages = {"cs", "de"}});
    CHECK(readRules(*p.store, {}) == Rules{});
    CHECK(readFollow(*p.store) == Follow::Last);
    CHECK_EQ(readPictureLimit(*p.store), 200u * 1024 * 1024);
    for (const char* key : kSwitches) CHECK_EQ(p.value(key), key == std::string_view(kKeyLogos) ? 0.0 : 1.0);
    CHECK_EQ(p.value(kKeyTextSize), 13.0);
    CHECK_EQ(readTextSize(*p.store), 13.0);
}

TEST(each_switch) {
    bool Rules::* const members[] = {&Rules::textFromWikipedia, &Rules::textFromLastFm, &Rules::textFromAudioDb, &Rules::pictures, &Rules::picturesFromFanartTv,
                                     &Rules::picturesFromAudioDb, &Rules::picturesFromCommons, &Rules::picturesFromDeezer, &Rules::logos, &Rules::tags, &Rules::similar};
    for (std::size_t i = 0; i < std::size(kSwitches); ++i) {
        Page p;
        Rules expected = p.rules();
        expected.*members[i] = !(expected.*members[i]);
        CHECK(changeSetting(p.row(kSwitches[i]), *p.store, expected.*members[i] ? 1 : 0));
        CHECK(p.rules() == expected);
    }
}

TEST(all_sources_off) {
    Page p;
    for (const char* key : kSwitches) p.store->setBool(key, false);
    const Rules r = p.rules();
    CHECK(!r.textFromWikipedia && !r.textFromLastFm && !r.textFromAudioDb && !r.pictures && !r.tags && !r.similar);
    CHECK(!p.enabled(kKeyTags) && !p.enabled(kKeySimilar) && !p.enabled(kKeyPicturesDeezer) && !p.enabled(kKeyPicturesCommons) && !p.enabled(kKeyLogos));
    CHECK(p.enabled(kKeyTextFirst) && p.enabled(kKeyTextLastFm) && p.enabled(kKeyPictures));
    p.store->setBool(kKeyPictures, true);
    CHECK(!p.enabled(kKeyTags) && p.enabled(kKeyPicturesDeezer) && p.enabled(kKeyLogos));
}

TEST(each_choice) {
    Page p;
    CHECK(changeSetting(p.row(kKeyFollow), *p.store, 2) && readFollow(*p.store) == Follow::SelectionFirst);
    CHECK(changeSetting(p.row(kKeyFollow), *p.store, 1) && readFollow(*p.store) == Follow::Playing);
    CHECK(changeSetting(p.row(kKeyTextFirst), *p.store, 1) && p.rules().textFirst == Rules::TextFirst::LastFm);
    CHECK(changeSetting(p.row(kKeyTextFirst), *p.store, 2) && p.rules().textFirst == Rules::TextFirst::AudioDb);
    CHECK(changeSetting(p.row(kKeyKeepDays), *p.store, 30) && p.rules().keepFor == std::chrono::hours(720));
    CHECK(changeSetting(p.row(kKeyPictureLimit), *p.store, 1000) && readPictureLimit(*p.store) == 1000u * 1024 * 1024);
    CHECK(changeSetting(p.row(kKeyTextSize), *p.store, 17) && readTextSize(*p.store) == 17.0);
}

TEST(numbers_that_are_not_on_offer) {
    for (const std::int64_t wrong : {std::int64_t{-1}, std::int64_t{3}, std::int64_t{12}, std::int64_t{99}, std::int64_t{1} << 40}) {
        Page p;
        for (const char* key : {kKeyFollow, kKeyTextFirst, kKeyTextSize, kKeyKeepDays, kKeyPictureLimit}) {
            const double before = p.value(key);
            p.store->setInt(key, wrong);
            CHECK_EQ(p.value(key), before);                        // the page shows what holds
        }
        CHECK(p.rules() == Rules{.languages = {"cs", "de"}});
        CHECK(readFollow(*p.store) == Follow::Last);
        CHECK_EQ(readPictureLimit(*p.store), 200u * 1024 * 1024);
        CHECK_EQ(readTextSize(*p.store), 13.0);
        CHECK(!changeSetting(p.row(kKeyKeepDays), *p.store, static_cast<double>(wrong)));
    }
    Page p;                                                        // what another type was stored under reads as nothing, as an unreadable store does
    for (const char* key : {kKeyFollow, kKeyLanguage, kKeyKeepDays, kKeyPictureLimit, kKeyTextLastFm}) p.store->setString(key, "x");
    CHECK(p.rules() == Rules{.languages = {"cs", "de"}});
}

TEST(languages) {
    Page p;
    const auto& choices = p.row(kKeyLanguage).choices;
    CHECK_EQ(choices.front().second, "Same as the system");
    const std::vector<std::string> codes = {"en", "cs", "da", "de", "es", "fr", "it", "hu", "nl", "no", "pl", "pt", "sk", "fi", "sv", "tr", "ru", "uk", "ja", "zh", "ko"};
    CHECK_EQ(choices.size(), codes.size() + 1);
    for (std::size_t i = 0; i < codes.size(); ++i) {               // the numbers are stored, so they never move
        CHECK(changeSetting(p.row(kKeyLanguage), *p.store, static_cast<double>(i + 1)));
        CHECK(p.rules().languages == std::vector<std::string>{codes[i]});
    }
    p.store->setInt(kKeyLanguage, 1000);
    CHECK(p.rules().languages == std::vector<std::string>({"cs", "de"}));
}

TEST(the_layout_line) {
    CHECK(followNamed("last") == Follow::Last && followNamed("playing") == Follow::Playing && followNamed("Selection") == Follow::SelectionFirst);
    CHECK(!followNamed("") && !followNamed("play") && !followNamed("1"));
}

TEST(the_buttons) {
    Page p;
    CHECK(p.enabled("clear") && !p.enabled("forget"));
    p.store->setString(kKeyChoices, "{}");
    CHECK(p.enabled("forget"));
    CHECK(changeSetting(p.row("clear"), *p.store, 1));
    CHECK(p.cleared == 1 && p.forgotten == 0);
    CHECK(changeSetting(p.row("forget"), *p.store, 1));
    CHECK(p.cleared == 1 && p.forgotten == 1);
    CHECK_EQ(questionBefore(p.row("clear")).buttons.at(0), "Clear");
    CHECK_EQ(questionBefore(p.row("forget")).buttons.at(0), "Forget");
    CHECK_EQ(questionBefore(p.row("forget")).cancel, 1);
}

TEST(how_much_is_used) {
    constexpr std::uint64_t mb = 1024 * 1024;
    CHECK_EQ(usedText(0), "Less than 1 MB used");
    CHECK_EQ(usedText(mb - 1), "Less than 1 MB used");
    CHECK_EQ(usedText(51 * mb + 1000), "51 MB used");
    CHECK_EQ(usedText(1000 * mb), "1000 MB used");
}
