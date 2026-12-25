//
//  FileInfoModel.cpp
//  foo_simplaylist_mac
//

#include "FileInfoModel.h"
#include "common/DateTime.h"
#include "common/Numbers.h"
#include "common/Text.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <iterator>

JL_COMPONENT_BEGIN(simplaylist)
namespace fileinfo {

namespace {

// Seconds from 1601-01-01 to 1970-01-01.
constexpr int64_t kEpochGapSeconds = 11644473600LL;
constexpr uint64_t kFiletimePerSecond = 10000000ULL;

// The standard fields Metadata leads with, in this order (B.4).
constexpr const char *kStandardMetas[] = {"title",       "artist",     "album artist", "album",    "date",
                                          "genre",       "tracknumber", "totaltracks", "discnumber", "totaldiscs",
                                          "composer",    "comment"};

int standardRank(const std::string &name) {
    int rank = 0;
    for (const char *standard : kStandardMetas) {
        if (jl::text::equalsAsciiCase(name, standard)) return rank;
        rank++;
    }
    return -1;
}

// The friendly five of Technical (B.4): the info field's name, the row's name and the value's unit.
struct Friendly {
    const char *field;
    const char *name;
    const char *unit;  // appended to a whole-number value, "" for none
};
constexpr Friendly kFriendly[] = {
    {"codec", "Codec", ""},
    {"bitrate", "Bitrate", " kbps"},
    {"samplerate", "Sample rate", " Hz"},
    {"channels", "Channels", ""},
    {"bitspersample", "Bits per sample", ""},
};

bool isFriendly(const std::string &name) {
    for (const Friendly &friendly : kFriendly) {
        if (jl::text::equalsAsciiCase(name, friendly.field)) return true;
    }
    return false;
}

const InfoField *findInfo(const std::vector<InfoField> &infos, const char *name) {
    for (const InfoField &info : infos) {
        if (jl::text::equalsAsciiCase(info.name, name)) return &info;
    }
    return nullptr;
}

bool isWholeNumber(const std::string &text) {
    if (text.empty() || text.size() > 18) return false;
    return std::all_of(text.begin(), text.end(), [](char c) { return c >= '0' && c <= '9'; });
}

// The value with its unit when it is a whole number, else as it is.
std::string withUnit(const std::string &value, const char *unit) {
    return isWholeNumber(value) && unit[0] != '\0' ? value + unit : value;
}

// A path's folder and last component; the folder of "/a" is "/", and of "C:\a" it is "C:\".
std::string folderOf(const std::string &path, jl::path::Style style) {
    if (style == jl::path::Style::Windows) return jl::path::parent(path, style);
    const size_t slash = path.find_last_of('/');
    if (slash == std::string::npos) return "";
    return slash == 0 ? std::string("/") : path.substr(0, slash);
}

std::string fileNameOf(const std::string &path, jl::path::Style style) {
    if (style == jl::path::Style::Windows) return std::string(jl::path::fileName(path, style));
    const size_t slash = path.find_last_of('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

Section metadataSection(const TrackFacts &facts) {
    Section section{kMetadataTitle, {}};
    for (size_t index : metaOrder(facts.metas)) {
        const MetaField &meta = facts.metas[index];
        section.rows.push_back({meta.name, meta.values});
    }
    return section;
}

Section technicalSection(const TrackFacts &facts) {
    Section section{kTechnicalTitle, {}};
    if (facts.length > 0) {
        std::optional<uint64_t> rate;
        if (const InfoField *field = findInfo(facts.infos, "samplerate"); field && isWholeNumber(field->value)) {
            rate = std::stoull(field->value);
        }
        section.rows.push_back({"Length", {lengthText(facts.length, rate)}});
    }
    for (const Friendly &friendly : kFriendly) {
        if (const InfoField *field = findInfo(facts.infos, friendly.field)) {
            section.rows.push_back({friendly.name, {withUnit(field->value, friendly.unit)}});
        }
    }
    for (const InfoField &info : facts.infos) {
        if (!isFriendly(info.name)) section.rows.push_back({info.name, {info.value}});
    }
    if (facts.trackGain) section.rows.push_back({"Track gain", {gainText(*facts.trackGain)}});
    if (facts.trackPeak) section.rows.push_back({"Track peak", {peakText(*facts.trackPeak)}});
    if (facts.albumGain) section.rows.push_back({"Album gain", {gainText(*facts.albumGain)}});
    if (facts.albumPeak) section.rows.push_back({"Album peak", {peakText(*facts.albumPeak)}});
    return section;
}

Section locationSection(const TrackFacts &facts, const DateFormatter &formatDate, jl::path::Style style) {
    Section section{kLocationTitle, {}};
    const bool file = !facts.nativePath.empty();
    section.rows.push_back({"Path", {file ? facts.nativePath : facts.path}});
    if (file) {
        section.rows.push_back({"Folder", {folderOf(facts.nativePath, style)}});
        section.rows.push_back({"File name", {fileNameOf(facts.nativePath, style)}});
        if (facts.size) section.rows.push_back({"Size", {sizeText(*facts.size)}});
        if (const auto seconds = unixSecondsOfFiletime(facts.modified)) {
            section.rows.push_back({"Modified", {formatDate ? formatDate(*seconds) : utcDateText(*seconds)}});
        }
    }
    if (facts.subsong > 0) section.rows.push_back({"Subsong", {std::to_string(facts.subsong)}});
    return section;
}

// ReplayGain's texts end after 31 characters, which only a damaged value reaches.
std::string cutShort(std::string text) {
    if (text.size() > 31) text.resize(31);
    return text;
}

std::string joinedValues(const std::vector<std::string> &values) {
    std::string out;
    for (size_t i = 0; i < values.size(); i++) {
        if (i > 0) out += "; ";
        out += values[i];
    }
    return out;
}

}  // namespace

ShownTrack pickShownTrack(size_t selectionCount, std::optional<size_t> focusIndex, bool hasPlaying) {
    if (selectionCount > 0) {
        const size_t index = focusIndex && *focusIndex < selectionCount ? *focusIndex : 0;
        return {ShownSource::Selection, index};
    }
    return hasPlaying ? ShownTrack{ShownSource::Playing, 0} : ShownTrack{ShownSource::None, 0};
}

std::string captionFor(const ShownTrack &shown, size_t selectionCount) {
    switch (shown.source) {
        case ShownSource::Selection:
            if (selectionCount <= 1) return "Selected";
            return "Selected: " + groupedNumber(shown.index + 1) + " of " + groupedNumber(selectionCount);
        case ShownSource::Playing:
            return "Playing";
        case ShownSource::None:
            return "";
    }
    return "";
}

std::optional<int64_t> unixSecondsOfFiletime(uint64_t filetime) {
    if (filetime == 0) return std::nullopt;
    return (int64_t)(filetime / kFiletimePerSecond) - kEpochGapSeconds;
}

std::string utcDateText(int64_t unixSeconds) {
    constexpr int64_t kSecondsPerDay = 86400;
    const int64_t second = ((unixSeconds % kSecondsPerDay) + kSecondsPerDay) % kSecondsPerDay;
    const int64_t day = unixSeconds / kSecondsPerDay - (unixSeconds % kSecondsPerDay < 0 ? 1 : 0);
    const jl::Date date = jl::dateOfDayNumber(day);
    // A year that no int holds: the number itself.
    if (jl::dayNumber(date) != day) return std::to_string(unixSeconds);
    char text[64];
    std::snprintf(text, sizeof text, "%04d-%02d-%02d %02d:%02d:%02d UTC", date.year, date.month, date.day,
                  (int)(second / 3600), (int)(second / 60 % 60), (int)(second % 60));
    return text;
}

FileInfoView buildView(const ShownTrack &shown, size_t selectionCount, const TrackFacts *facts,
                       const DateFormatter &formatDate, jl::path::Style style) {
    FileInfoView view;
    if (shown.source == ShownSource::None || facts == nullptr) {
        view.emptyText = kEmptyText;
        return view;
    }
    view.caption = captionFor(shown, selectionCount);
    if (facts->infoLoaded) {
        view.sections.push_back(metadataSection(*facts));
        view.sections.push_back(technicalSection(*facts));
    } else {
        view.notice = kNotLoadedText;
    }
    view.sections.push_back(locationSection(*facts, formatDate, style));
    view.copyPath = facts->nativePath.empty() ? facts->path : facts->nativePath;
    view.finderPath = facts->nativePath;
    return view;
}

ShownValue shownValue(const std::string &value, size_t limit) {
    ShownValue out;
    size_t characters = 0;
    size_t cut = value.size();
    for (size_t i = 0; i < value.size(); i++) {
        // A byte that starts a character: anything but a continuation byte.
        if (((unsigned char)value[i] & 0xC0) != 0x80) {
            if (characters == limit) cut = i;
            characters++;
        }
    }
    if (characters <= limit) {
        out.text = value;
        return out;
    }
    out.text = value.substr(0, cut);
    out.more = characters - limit;
    return out;
}

std::string moreText(size_t more) {
    return "(" + groupedNumber(more) + (more == 1 ? " more character)" : " more characters)");
}

std::string groupedNumber(uint64_t value) {
    std::string digits = std::to_string(value);
    std::string out;
    const size_t lead = digits.size() % 3;
    for (size_t i = 0; i < digits.size(); i++) {
        if (i > 0 && i >= lead && (i - lead) % 3 == 0) out += ',';
        out += digits[i];
    }
    return out;
}

std::string sizeText(uint64_t bytes) {
    if (bytes == 1) return "1 byte";
    if (bytes < 1000) return std::to_string(bytes) + " bytes";
    static constexpr const char *kUnits[] = {"KB", "MB", "GB", "TB", "PB"};
    double scaled = (double)bytes / 1000.0;
    size_t unit = 0;
    // Up a unit once the one-decimal text would read 1000.0 or more.
    while (std::round(scaled * 10.0) >= 10000.0 && unit + 1 < std::size(kUnits)) {
        scaled /= 1000.0;
        unit++;
    }
    return jl::num::fixed(scaled, 1) + " " + kUnits[unit] + " (" + groupedNumber(bytes) + " bytes)";
}

std::string lengthText(double seconds, std::optional<uint64_t> sampleRate) {
    if (!(seconds > 0) || !std::isfinite(seconds)) return "0:00";
    const uint64_t whole = (uint64_t)std::llround(std::floor(seconds));
    const uint64_t hours = whole / 3600, minutes = (whole / 60) % 60, secs = whole % 60;
    char text[48];
    if (hours > 0) {
        std::snprintf(text, sizeof text, "%llu:%02llu:%02llu", (unsigned long long)hours, (unsigned long long)minutes,
                      (unsigned long long)secs);
    } else {
        std::snprintf(text, sizeof text, "%llu:%02llu", (unsigned long long)(whole / 60), (unsigned long long)secs);
    }
    std::string out = text;
    if (sampleRate && *sampleRate > 0) {
        const uint64_t samples = (uint64_t)std::llround(seconds * (double)*sampleRate);
        out += " (" + groupedNumber(samples) + (samples == 1 ? " sample)" : " samples)");
    }
    return out;
}

std::string gainText(double gain) {
    const char *plus = std::isnan(gain) || std::signbit(gain) ? "" : "+";
    return cutShort(plus + jl::num::fixed(gain, 2) + " dB");
}

std::string peakText(double peak) {
    return cutShort(jl::num::fixed(peak, 6));
}

std::vector<size_t> metaOrder(const std::vector<MetaField> &metas) {
    std::vector<size_t> order(metas.size());
    for (size_t i = 0; i < order.size(); i++) order[i] = i;
    std::vector<int> ranks(metas.size());
    std::vector<std::string> keys(metas.size());
    for (size_t i = 0; i < metas.size(); i++) {
        ranks[i] = standardRank(metas[i].name);
        keys[i] = jl::text::lowerAscii(metas[i].name);
    }
    std::stable_sort(order.begin(), order.end(), [&](size_t a, size_t b) {
        const bool standardA = ranks[a] >= 0, standardB = ranks[b] >= 0;
        if (standardA != standardB) return standardA;
        if (standardA) return ranks[a] < ranks[b];
        return keys[a] < keys[b];
    });
    return order;
}

std::string copyText(const FileInfoView &view) {
    std::string out;
    for (size_t s = 0; s < view.sections.size(); s++) {
        const Section &section = view.sections[s];
        if (s > 0) out += "\n";
        out += section.title + "\n";
        for (const Row &row : section.rows) out += row.name + "\t" + joinedValues(row.values) + "\n";
    }
    return out;
}

size_t sectionRowCount(const FileInfoView &view, const char *title) {
    for (const Section &section : view.sections) {
        if (section.title == title) return section.rows.size();
    }
    return 0;
}

}  // namespace fileinfo
JL_COMPONENT_END
