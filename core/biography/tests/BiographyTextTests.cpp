#include "biography/BiographyText.h"
#include "common/tests/Check.h"
using namespace jl::biography;

TEST(emptyPanel) {
    CHECK_EQ(emptyMessage(""), "No track playing");
    CHECK(emptyMessage("Hakan Polat") != emptyMessage(""));
    CHECK_EQ(emptyMessage("Hakan Polat"), "No biography found for Hakan Polat");
    CHECK_EQ(emptyMessage("Şevval Sam"), "No biography found for Şevval Sam");
    CHECK_EQ(emptyMessage(" "), "No biography found for  ");
}

TEST(loadingPanel) {
    CHECK_EQ(loadingMessage(""), "Loading biography...");
    CHECK_EQ(loadingMessage("Ørjan 🦊"), "Loading biography for Ørjan 🦊...");
}

TEST(errorPanel) { CHECK_EQ(kNoBiographyTitle, "No biography available"); }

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
    CHECK_EQ(sourceLine(BiographySource::Wikipedia), "Source: Wikipedia");
    CHECK_EQ(sourceLine(BiographySource::Unknown), "");
}

TEST(stored_numbers_of_the_images) {
    CHECK_EQ(static_cast<int>(BiographyImageType::Thumb), 0);
    CHECK_EQ(static_cast<int>(BiographyImageType::Background), 1);
    CHECK_EQ(static_cast<int>(BiographyImageType::Logo), 2);
    CHECK_EQ(static_cast<int>(BiographyImageType::Banner), 3);
}

TEST(article) {
    Biography b{.artistName = "Ørjan", .biography = "Slow songs.", .summary = "Slow."};
    CHECK(b.hasBiography());
    std::vector<TextRun> runs = articleText(b);
    CHECK_EQ(runs.size(), 3u);
    CHECK_EQ(runs[0].text, "Ørjan");
    CHECK(runs[0].font == (jl::Font{.size = 16, .weight = 700}) && runs[0].colour == jl::Role::Text);
    CHECK_EQ(runs[1].text, "\n\n");
    CHECK(!runs[1].font.has_value());
    CHECK_EQ(runs[2].text, "Slow songs.");
    CHECK(runs[2].font == (jl::Font{.size = 13}) && runs[2].colour == jl::Role::SecondaryText);

    b.biography.reset();
    CHECK(b.hasBiography());
    CHECK_EQ(articleText(b).back().text, "Slow.");

    // A biography that held only markup is empty. It counts as one because of the summary, which isn't shown.
    b.biography = "";
    CHECK(b.hasBiography());
    CHECK_EQ(articleText(b).back().text, "No biography available.");
    CHECK(articleText(b).back().colour == jl::Role::TertiaryText);

    b.summary = "";
    CHECK(!b.hasBiography());
    b.summary.reset();
    CHECK(!b.hasBiography());

    b.artistName.clear();
    runs = articleText(b);
    CHECK_EQ(runs.size(), 1u);
    CHECK_EQ(runs[0].text, "No biography available.");
}
