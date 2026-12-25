#include "biography/CreditText.h"
#include "biography/BiographyText.h"
#include "common/Text.h"
#include "common/Url.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
constexpr std::string_view kDot = " \xC2\xB7 ";
constexpr std::string_view kPoweredBy = "powered by AudioScrobbler and Last.fm";   // the words of Last.fm's logo, which its terms ask for

void add(std::vector<LinkRun>& runs, std::string_view text, const std::string& url = {}) {
    runs.push_back({std::string(kDot)});
    runs.push_back({std::string(text), webUrl(url)});
}

bool isCommons(const ArtistImage& image) { return image.source == BiographySource::WikimediaCommons; }
std::string authorOf(const ArtistImage& image) { return image.credit.author.empty() ? "Unknown author" : image.credit.author; }
}

std::string webUrl(const std::string& s) {
    const auto clean = url::cleanLikeNSURL(s);
    const auto parts = clean ? url::splitLikeNSURL(*clean) : std::nullopt;
    const bool isWeb = parts && !parts->host.empty() && (text::equalsAsciiCase(parts->scheme, "https") || text::equalsAsciiCase(parts->scheme, "http"));
    return isWeb ? *clean : std::string();
}

std::string plain(const std::vector<LinkRun>& runs) {
    std::string out;
    for (const LinkRun& run : runs) out += run.text;
    return out;
}

std::vector<LinkRun> textCredit(const ArtistText& text) {
    if (text.source == BiographySource::Unknown) return {};
    const Credit& credit = text.credit;
    std::vector<LinkRun> runs = {{"Text: "}, {std::string(sourceName(text.source)), webUrl(credit.pageUrl)}};
    if (text.source == BiographySource::LastFm) add(runs, kPoweredBy, credit.pageUrl);
    if (!credit.author.empty()) add(runs, credit.author);
    if (!credit.licence.empty()) add(runs, credit.licence, credit.licenceUrl);
    if (credit.shortened) add(runs, "introduction", credit.pageUrl);
    return runs;
}

std::vector<LinkRun> pageCredit(const ArtistPage& page) {
    std::vector<LinkRun> runs = page.texts.empty() ? std::vector<LinkRun>() : textCredit(page.texts.front());
    if (page.texts.size() > 1 && runs.size() > 1) runs[1] = {runs[1].text, {}, true};
    const bool isSaid = !page.texts.empty() && page.texts.front().source == BiographySource::LastFm;
    if (!(page.tags.empty() && page.similar.empty()) && !isSaid) {
        const std::string what = page.similar.empty() ? "Tags " : page.tags.empty() ? "Similar artists " : "Tags and similar artists ";
        runs.push_back({runs.empty() ? what : std::string(kDot) + what});
        runs.push_back({std::string(kPoweredBy), webUrl(page.lastFmUrl)});
    }
    return runs;
}

std::vector<MenuItem> textMenu(const ArtistPage& page) {
    std::vector<MenuItem> items;
    if (page.texts.empty()) return items;
    const ArtistText& shown = page.texts.front();
    for (const ArtistText& t : page.texts) items.push_back({.id = static_cast<int>(t.source), .title = std::string(sourceName(t.source)), .checked = t.source == shown.source});
    std::ranges::sort(items, {}, &MenuItem::title);
    items.push_back({.kind = MenuItem::Kind::Separator});
    items.push_back({.id = kOpenSourcePage, .title = "Open Source Page", .enabled = !webUrl(shown.credit.pageUrl).empty()});
    return items;
}

std::string tileCredit(const ArtistImage& image) {
    if (image.source == BiographySource::Unknown) return {};
    if (!isCommons(image)) return std::string(sourceName(image.source));
    return authorOf(image) + (image.credit.licence.empty() ? std::string() : std::string(kDot) + image.credit.licence);
}

std::vector<LinkRun> imageCredit(const ArtistImage& image) {
    if (image.source == BiographySource::Unknown) return {};
    std::vector<LinkRun> runs = {{image.type == ArtistImageType::Logo ? "Logo: " : image.type == ArtistImageType::Banner ? "Banner: " : "Photo: "}};
    if (isCommons(image)) {
        runs.push_back({authorOf(image)});
        if (!image.credit.licence.empty()) add(runs, image.credit.licence, image.credit.licenceUrl);
        runs.push_back({std::string(kDot)});
    }
    runs.push_back({std::string(sourceName(image.source)), webUrl(image.credit.pageUrl)});
    return runs;
}

std::string spokenCredit(const ArtistImage& image, std::size_t index, std::size_t count) {
    std::string out = "Picture " + std::to_string(index + 1) + " of " + std::to_string(count);
    if (image.source == BiographySource::Unknown) return out;
    if (isCommons(image)) {
        out += image.credit.author.empty() ? ", unknown author" : ", photo by " + image.credit.author;
        if (!image.credit.licence.empty()) out += ", " + image.credit.licence;
    }
    return out + ", " + std::string(sourceName(image.source));
}
JL_COMPONENT_END
