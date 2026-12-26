#include "biography/BiographyText.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
using namespace jl::biography;

TEST(emptyPanel) {
    CHECK_EQ(emptyMessage(""), "No track playing");
    CHECK(emptyMessage("Hakan Polat") != emptyMessage(""));
    CHECK_EQ(emptyMessage("Hakan Polat"), "Nothing found for Hakan Polat");
    CHECK_EQ(emptyMessage("Şevval Sam"), "Nothing found for Şevval Sam");
    CHECK_EQ(emptyMessage(" "), "Nothing found for  ");
}

TEST(loadingPanel) {
    CHECK_EQ(loadingMessage(""), "Loading biography...");
    CHECK_EQ(loadingMessage("Ørjan 🦊"), "Loading biography for Ørjan 🦊...");
}

TEST(errorPanel) {
    CHECK_EQ(offlineMessage("Ørjan"), "You're offline. Nothing is saved for Ørjan yet.");
    CHECK_EQ(kBusyMessage, "The services are busy. Trying again soon.");
    CHECK_EQ(kTryAgain, "Try Again");
}

TEST(names_of_the_sources) {
    CHECK_EQ(sourceName(BiographySource::Unknown), "Unknown");
    CHECK_EQ(sourceName(BiographySource::LastFm), "Last.fm");
    CHECK_EQ(sourceName(BiographySource::Wikipedia), "Wikipedia");
    CHECK_EQ(sourceName(BiographySource::AudioDb), "TheAudioDB");
    CHECK_EQ(sourceName(BiographySource::FanartTv), "Fanart.tv");
    CHECK_EQ(sourceName(BiographySource::Deezer), "Deezer");
    CHECK_EQ(sourceName(BiographySource::Cache), "Cache");
    CHECK_EQ(sourceName(BiographySource::WikimediaCommons), "Wikimedia Commons");
    CHECK_EQ(sourceName(BiographySource::MusicBrainz), "MusicBrainz");
    CHECK_EQ(sourceName(static_cast<BiographySource>(99)), "Unknown");
}

TEST(stored_numbers_of_the_images) {
    CHECK_EQ(static_cast<int>(BiographyImageType::Thumb), 0);
    CHECK_EQ(static_cast<int>(BiographyImageType::Background), 1);
    CHECK_EQ(static_cast<int>(BiographyImageType::Logo), 2);
    CHECK_EQ(static_cast<int>(BiographyImageType::Banner), 3);
}

namespace {
using Calendar = jl::FixedCalendar;
std::string flat(const ArtistPage& page) {
    std::string all;
    for (const TextRun& run : articleText(page, Calendar())) all += run.text;
    return all;
}
}

TEST(article) {
    ArtistPage page{.who = {.name = "Ørjan"}, .texts = {{.source = BiographySource::LastFm, .text = "Slow songs."}, {.source = BiographySource::Wikipedia, .text = "Other."}}};
    const std::vector<TextRun> runs = articleText(page, Calendar());
    CHECK_EQ(runs.size(), 3u);
    CHECK_EQ(runs[0].text, "Ørjan");
    CHECK(runs[0].font == (jl::Font{.size = 16, .weight = 700}) && runs[0].colour == jl::Role::Text);
    CHECK_EQ(runs[1].text, "\n\n");
    CHECK(!runs[1].font.has_value());
    CHECK_EQ(runs[2].text, "Slow songs.");
    CHECK(runs[2].font == (jl::Font{.size = 13}) && runs[2].colour == jl::Role::SecondaryText);

    page.texts.clear();
    page.textPending = true;                                       // pictures came first
    CHECK_EQ(flat(page), "Ørjan");
    page.textPending = false;
    CHECK_EQ(flat(page), "Ørjan\n\nNo biography available.");
    CHECK(articleText(page, Calendar()).back().colour == jl::Role::TertiaryText);
    page.trouble = ArtistPage::Trouble::Busy;                      // only for pictures
    CHECK_EQ(flat(page), "Ørjan\n\nNo biography available.");
    page.textFailed = true;
    CHECK_EQ(flat(page), "Ørjan\n\nThe services are busy. Trying again soon.");
    page.trouble = ArtistPage::Trouble::Offline;
    CHECK_EQ(flat(page), "Ørjan\n\nYou're offline. No biography is saved for Ørjan yet.");
    page.trouble = ArtistPage::Trouble::None;
    page.textFailed = false;
    page.who.name.clear();
    CHECK_EQ(flat(page), "No biography available.");
}

TEST(sizes) {
    const ArtistPage page{.who = {.name = "Echo", .certainty = Certainty::Guess, .namesakes = {{.mbid = "a"}, {.mbid = "b"}}},
                          .texts = {{.source = BiographySource::LastFm, .text = "x", .nameOnly = true}}, .canCorrect = true, .similar = {{.name = "Tide"}}};
    std::vector<double> normal, large;
    for (const TextRun& run : articleText(page, Calendar())) if (run.font) normal.push_back(run.font->size);
    for (const TextRun& run : articleText(page, Calendar(), 26)) if (run.font) large.push_back(run.font->size);
    CHECK(normal == std::vector<double>({16, 11, 11, 11, 11, 13, 12, 12}));
    CHECK(large == std::vector<double>({32, 22, 22, 22, 22, 26, 24, 24}));
    CHECK(creditSize(13) == 10 && creditSize(26) == 20 && captionSize(13) == 9 && captionSize(26) == 18);
}

TEST(notes_under_the_name) {
    ArtistPage page{.who = {.name = "Echo"}, .texts = {{.source = BiographySource::LastFm, .text = "x", .severalArtists = true}}};
    CHECK_EQ(flat(page), "Echo\nThis text may mix several artists called Echo.\n\nx");
    page.texts[0] = {.source = BiographySource::LastFm, .text = "x", .nameOnly = true};
    page.savedAt = jl::WallTime();
    CHECK_EQ(flat(page), "Echo\nMatched by name only \u00B7 Saved on 1970-01-01\n\nx");
    page.texts.insert(page.texts.begin(), {.source = BiographySource::Wikipedia, .text = "y"});
    page.savedAt.reset();
    CHECK_EQ(flat(page), "Echo\n\ny");                             // the one that isn't shown needs no note
    page.imagesNameOnly = true;
    CHECK_EQ(flat(page), "Echo\nMatched by name only\n\ny");
}

TEST(a_guess_among_several) {
    ArtistPage page{.who = {.name = "Echo", .mbid = "a", .certainty = Certainty::Guess, .namesakes = {{.mbid = "a", .name = "Echo"}, {.mbid = "b", .name = "Echo"}}},
                    .texts = {{.source = BiographySource::LastFm, .text = "x", .nameOnly = true}}, .canCorrect = true};
    CHECK_EQ(flat(page), "Echo\nSeveral artists are called Echo. This may be the wrong one. Choose...\nMatched by name only\n\nx");
    const std::vector<TextRun> runs = articleText(page, Calendar());
    CHECK(runs[3].text == "Choose..." && runs[3].action == kChooseArtist && runs[1].action == kNoAction);
    page.canCorrect = false;
    CHECK_EQ(flat(page), "Echo\nSeveral artists are called Echo. This may be the wrong one.\nMatched by name only\n\nx");
    page.who.certainty = Certainty::Release;
    CHECK_EQ(flat(page), "Echo\nMatched by name only\n\nx");
    page.who = {.name = "Echo", .mbid = "a", .certainty = Certainty::Guess};   // a near miss: nobody to choose from
    CHECK_EQ(flat(page), "Echo\nMatched by name only\n\nx");
}

TEST(similar_artists) {
    ArtistPage page{.who = {.name = "Echo"}, .texts = {{.source = BiographySource::LastFm, .text = "x"}}, .similar = {{.name = "Tide"}, {.name = "Fjord"}}};
    CHECK_EQ(flat(page), "Echo\n\nx\n\nSimilar artists: Tide, Fjord");
    std::string links;
    for (const TextRun& run : articleText(page, Calendar())) if (run.action != kNoAction) links += run.text + std::to_string(run.action) + " ";
    CHECK_EQ(links, "Tide0 Fjord1 ");
    page.texts.clear();
    CHECK_EQ(flat(page), "Echo\n\nNo biography available.\n\nSimilar artists: Tide, Fjord");
}
