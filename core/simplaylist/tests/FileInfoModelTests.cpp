//
//  FileInfoModelTests.cpp
//  foo_simplaylist_mac
//
//  The File Info element's model (core/simplaylist/FileInfoModel.h, display-profiles design B.2-B.4): which track it shows
//  (pickShownTrack, where the playing fallback is tested, I6: the sandbox can't play), the captions, the metadata order,
//  several values, a long value cut on screen and whole in Copy, the friendly technical names, ReplayGain present and
//  partly absent, the size text, the 1601 epoch and timestamp 0 as unknown, the subsong, a URL's path, info not loaded and
//  the empty state. Pure C++, compiled standalone; run by Scripts/build.sh.
//

#include "simplaylist/FileInfoModel.h"
#include "TestHarness.h"

#include <cstdint>
#include <optional>
#include <string>
#include <vector>

using namespace jl::simplaylist;

using namespace jl::simplaylist::fileinfo;
using jl::path::Style;

namespace {

const Section *sectionTitled(const FileInfoView &view, const char *title) {
    for (const Section &section : view.sections) {
        if (section.title == title) return &section;
    }
    return nullptr;
}

const Row *rowNamed(const Section *section, const char *name) {
    if (!section) return nullptr;
    for (const Row &row : section->rows) {
        if (row.name == name) return &row;
    }
    return nullptr;
}

std::string firstValue(const Section *section, const char *name) {
    const Row *row = rowNamed(section, name);
    return row && !row->values.empty() ? row->values[0] : std::string("<none>");
}

std::vector<std::string> rowNames(const Section *section) {
    std::vector<std::string> names;
    if (section) {
        for (const Row &row : section->rows) names.push_back(row.name);
    }
    return names;
}

TrackFacts fileFacts() {
    TrackFacts facts;
    facts.infoLoaded = true;
    facts.metas = {
        {"COMMENT", {"ripped"}},
        {"zeta", {"z"}},
        {"ARTIST", {"A", "B"}},
        {"Album", {"The Album"}},
        {"TITLE", {"Song"}},
        {"alpha", {"a"}},
        {"TRACKNUMBER", {"3"}},
    };
    facts.infos = {
        {"encoding", "lossless"},
        {"samplerate", "44100"},
        {"codec", "FLAC"},
        {"bitrate", "912"},
        {"channels", "2"},
        {"bitspersample", "16"},
        {"tool", "reference libFLAC 1.4.3"},
    };
    facts.length = 245.0;
    facts.trackGain = -6.21;
    facts.trackPeak = 0.988321;
    facts.path = "file:///Volumes/Music/A/The Album/03 Song.flac";
    facts.nativePath = "/Volumes/Music/A/The Album/03 Song.flac";
    facts.size = 40123456;
    // 2026-12-18 14:05:09 UTC in 100 ns since 1601.
    facts.modified = (uint64_t)(1797602709LL + 11644473600LL) * 10000000ULL;
    return facts;
}

}  // namespace

int main() {
    g_context = "pickShownTrack (B.2, Q1)";
    {
        const ShownTrack focusIn = pickShownTrack(3, 1, false);
        CHECK(focusIn.source == ShownSource::Selection && focusIn.index == 1, "the focus track when it is selected");
        const ShownTrack focusOut = pickShownTrack(3, std::nullopt, true);
        CHECK(focusOut.source == ShownSource::Selection && focusOut.index == 0,
              "the first selected when the focus isn't in the selection, playing or not");
        const ShownTrack noFocus = pickShownTrack(1, std::nullopt, false);
        CHECK(noFocus.source == ShownSource::Selection && noFocus.index == 0, "no focus: the first selected");
        const ShownTrack past = pickShownTrack(2, 7, false);
        CHECK(past.source == ShownSource::Selection && past.index == 0, "a focus index past the selection: the first");
        const ShownTrack playing = pickShownTrack(0, std::nullopt, true);
        CHECK(playing.source == ShownSource::Playing, "nothing selected, a track playing: the playing track (I6)");
        const ShownTrack playingFocus = pickShownTrack(0, 0, true);
        CHECK(playingFocus.source == ShownSource::Playing, "a focus with nothing selected doesn't count");
        const ShownTrack none = pickShownTrack(0, std::nullopt, false);
        CHECK(none.source == ShownSource::None, "nothing selected, nothing playing: none");
        CHECK(pickShownTrack(3, 2, true) == (ShownTrack{ShownSource::Selection, 2}), "a selection wins over playback");
    }

    g_context = "captions";
    CHECK(captionFor({ShownSource::Selection, 0}, 1) == "Selected", "one selected");
    CHECK(captionFor({ShownSource::Selection, 2}, 12) == "Selected: 3 of 12", "the shown track's place, from 1");
    CHECK(captionFor({ShownSource::Selection, 0}, 12345) == "Selected: 1 of 12,345", "grouped digits");
    CHECK(captionFor({ShownSource::Playing, 0}, 0) == "Playing", "the playing track");
    CHECK(captionFor({ShownSource::None, 0}, 0).empty(), "none: no caption");

    g_context = "the empty state";
    {
        const FileInfoView none = buildView({ShownSource::None, 0}, 0, nullptr);
        CHECK(none.emptyText == kEmptyText && none.sections.empty() && none.caption.empty(), "none");
        CHECK(std::string(kEmptyText) == "No track selected or playing", "its text");
        CHECK(none.copyPath.empty() && none.finderPath.empty() && copyText(none).empty(), "nothing to copy or show");
        const FileInfoView noFacts = buildView({ShownSource::Playing, 0}, 0, nullptr);
        CHECK(noFacts.emptyText == kEmptyText, "a track with no facts read is the empty state too");
        CHECK(std::string(kLayoutLine) == "jl_fileinfo", "the panel line, the element's name alone");
        CHECK(fileInfoElementMatches("jl_fileinfo"), "the element answers to jl_fileinfo");
        for (const char *other : {"JL_FILEINFO", "jl_fileinfo ", "jl_file", "jl_fileinfo2", "", "simplaylist", "jl_search"}) {
            CHECK(!fileInfoElementMatches(other), other);
        }
        CHECK(!fileInfoElementMatches(nullptr), "no name");
    }

    g_context = "metadata order and several values";
    {
        const TrackFacts facts = fileFacts();
        const FileInfoView view = buildView({ShownSource::Selection, 0}, 1, &facts);
        CHECK(view.caption == "Selected" && view.emptyText.empty() && view.notice.empty(), "a track, info loaded");
        CHECK_EQ(view.sections.size(), 3u, "Metadata, Technical, Location");
        CHECK(view.sections.size() == 3 && view.sections[0].title == "Metadata" && view.sections[1].title == "Technical" &&
                  view.sections[2].title == "Location",
              "in that order");
        const Section *meta = sectionTitled(view, kMetadataTitle);
        const std::vector<std::string> want = {"TITLE", "ARTIST", "Album", "TRACKNUMBER", "COMMENT", "alpha", "zeta"};
        CHECK(rowNames(meta) == want, "standard fields first in their order, by name in any case; the rest A-Z; as stored");
        const Row *artist = rowNamed(meta, "ARTIST");
        CHECK(artist && artist->values == (std::vector<std::string>{"A", "B"}), "two values, one row");
        CHECK_EQ(sectionRowCount(view, kMetadataTitle), 7u, "a row per field");
    }
    {
        std::vector<MetaField> metas = {{"b", {"1"}}, {"B2", {"1"}}, {"a", {"1"}}, {"album artist", {"1"}},
                                        {"DATE", {"1"}}, {"genre", {"1"}}, {"discnumber", {"1"}}, {"composer", {"1"}},
                                        {"totaltracks", {"1"}}, {"totaldiscs", {"1"}}, {"A", {"2"}}};
        const std::vector<size_t> order = metaOrder(metas);
        std::vector<std::string> names;
        for (size_t i : order) names.push_back(metas[i].name + metas[i].values[0]);
        const std::vector<std::string> want = {"album artist1", "DATE1", "genre1", "totaltracks1", "discnumber1",
                                               "totaldiscs1", "composer1", "a1", "A2", "b1", "B21"};
        CHECK(names == want, "album artist, date, genre, track, disc, composer; the rest A-Z ignoring case, ties as stored");
        CHECK(metaOrder({}).empty(), "no metas");
    }

    g_context = "technical";
    {
        const TrackFacts facts = fileFacts();
        const FileInfoView view = buildView({ShownSource::Selection, 0}, 1, &facts);
        const Section *tech = sectionTitled(view, kTechnicalTitle);
        const std::vector<std::string> want = {"Length", "Codec", "Bitrate", "Sample rate", "Channels", "Bits per sample",
                                               "encoding", "tool", "Track gain", "Track peak"};
        CHECK(rowNames(tech) == want, "length, the friendly five, the rest in file order, then ReplayGain present");
        CHECK(firstValue(tech, "Length") == "4:05 (10,804,500 samples)", "m:ss and samples at the sample rate");
        CHECK(firstValue(tech, "Bitrate") == "912 kbps", "kbps");
        CHECK(firstValue(tech, "Sample rate") == "44100 Hz", "Hz");
        CHECK(firstValue(tech, "Channels") == "2" && firstValue(tech, "Bits per sample") == "16", "as they are");
        CHECK(firstValue(tech, "Codec") == "FLAC", "the codec");
        CHECK(firstValue(tech, "Track gain") == "-6.21 dB" && firstValue(tech, "Track peak") == "0.988321",
              "ReplayGain: dB with two decimals, the peak with six");
        CHECK(rowNamed(tech, "Album gain") == nullptr && rowNamed(tech, "Album peak") == nullptr,
              "only the ReplayGain values present");
    }
    {
        TrackFacts facts;
        facts.infoLoaded = true;
        facts.infos = {{"BITRATE", "VBR"}, {"samplerate", "unknown"}};
        facts.length = 3725.4;
        facts.albumGain = 2.1;
        facts.albumPeak = 1.0;
        facts.path = "http://example.com/stream";
        const FileInfoView view = buildView({ShownSource::Playing, 0}, 0, &facts);
        const Section *tech = sectionTitled(view, kTechnicalTitle);
        CHECK(firstValue(tech, "Length") == "1:02:05", "h:mm:ss, no samples without a whole sample rate");
        CHECK(firstValue(tech, "Bitrate") == "VBR" && firstValue(tech, "Sample rate") == "unknown",
              "a value that isn't a whole number as it is, field names in any case");
        CHECK(firstValue(tech, "Album gain") == "+2.10 dB" && firstValue(tech, "Album peak") == "1.000000",
              "album values alone, a plus sign for a positive gain");
        CHECK(rowNamed(tech, "Track gain") == nullptr && rowNamed(tech, "Track peak") == nullptr, "no track values");
        CHECK(view.caption == "Playing", "the playing track's caption");
        TrackFacts unknownLength = facts;
        unknownLength.length = 0;
        CHECK(rowNamed(sectionTitled(buildView({ShownSource::Playing, 0}, 0, &unknownLength), kTechnicalTitle), "Length") ==
                  nullptr,
              "no Length row for an unknown length");
    }
    CHECK(lengthText(59.9, std::nullopt) == "0:59", "whole seconds, rounded down");
    CHECK(lengthText(60, 48000) == "1:00 (2,880,000 samples)", "a minute at 48 kHz");
    CHECK(lengthText(1.0 / 44100.0, 44100) == "0:00 (1 sample)", "one sample");

    g_context = "location";
    {
        const TrackFacts facts = fileFacts();
        const FileInfoView view = buildView({ShownSource::Selection, 0}, 1, &facts, utcDateText, Style::Posix);
        const Section *loc = sectionTitled(view, kLocationTitle);
        const std::vector<std::string> want = {"Path", "Folder", "File name", "Size", "Modified"};
        CHECK(rowNames(loc) == want, "a file: Path, Folder, File name, Size, Modified; no Subsong at 0");
        CHECK(firstValue(loc, "Path") == "/Volumes/Music/A/The Album/03 Song.flac", "the POSIX path");
        CHECK(firstValue(loc, "Folder") == "/Volumes/Music/A/The Album" && firstValue(loc, "File name") == "03 Song.flac",
              "folder and file name");
        CHECK(firstValue(loc, "Size") == "40.1 MB (40,123,456 bytes)", "decimal units and the bytes");
        CHECK(firstValue(loc, "Modified") == "2026-12-18 14:05:09 UTC", "the 1601 epoch converted");
        CHECK(view.copyPath == facts.nativePath && view.finderPath == facts.nativePath, "Copy Path and Show in Finder");

        TrackFacts subsong = facts;
        subsong.subsong = 4;
        subsong.modified = 0;
        subsong.size.reset();
        const FileInfoView subView = buildView({ShownSource::Selection, 0}, 1, &subsong);
        const Section *subLoc = sectionTitled(subView, kLocationTitle);
        CHECK(rowNames(subLoc) == (std::vector<std::string>{"Path", "Folder", "File name", "Subsong"}),
              "timestamp 0 and an unknown size absent; a subsong above 0 shown");
        CHECK(firstValue(subLoc, "Subsong") == "4", "the subsong");

        bool formatted = false;
        const FileInfoView own = buildView({ShownSource::Selection, 0}, 1, &facts, [&](int64_t seconds) {
            formatted = seconds == 1797602709LL;
            return std::string("formatted");
        });
        CHECK(formatted && firstValue(sectionTitled(own, kLocationTitle), "Modified") == "formatted",
              "the view's formatter gets Unix seconds");
    }
    {
        struct {
            const char *path, *folder, *name, *what;
        } const rows[] = {
            {R"(C:\Music\Album\01.flac)", R"(C:\Music\Album)", "01.flac", "a drive"},
            {R"(C:\01.flac)", R"(C:\)", "01.flac", "a drive's root"},
            {R"(\\nas\music\Album\01.flac)", R"(\\nas\music\Album)", "01.flac", "a share"},
            {R"(\\nas\music\01.flac)", R"(\\nas\music\)", "01.flac", "a share's root"},
            {"C:/Music/01.flac", R"(C:\Music)", "01.flac", "slashes"},
        };
        for (const auto &row : rows) {
            TrackFacts facts = fileFacts();
            facts.nativePath = row.path;
            const FileInfoView view = buildView({ShownSource::Selection, 0}, 1, &facts, utcDateText, Style::Windows);
            const Section *loc = sectionTitled(view, kLocationTitle);
            CHECK(firstValue(loc, "Folder") == row.folder && firstValue(loc, "File name") == row.name, row.what);
            CHECK(firstValue(loc, "Path") == row.path && view.copyPath == row.path, "the path as the host has it");
        }
        TrackFacts facts = fileFacts();
        facts.nativePath = R"(C:\Music\01.flac)";
        const FileInfoView own = buildView({ShownSource::Selection, 0}, 1, &facts);
        CHECK(firstValue(sectionTitled(own, kLocationTitle), "File name") ==
                  (jl::path::kNative == Style::Windows ? "01.flac" : R"(C:\Music\01.flac)"),
              "the style of this system by default");
    }
    {
        TrackFacts facts;
        facts.infoLoaded = true;
        facts.path = "https://example.com/radio.m3u";
        facts.size = 100;
        facts.modified = 133000000000000000ULL;
        facts.subsong = 0;
        const FileInfoView view = buildView({ShownSource::Playing, 0}, 0, &facts);
        const Section *loc = sectionTitled(view, kLocationTitle);
        CHECK(rowNames(loc) == (std::vector<std::string>{"Path"}), "a URL: Path alone");
        CHECK(firstValue(loc, "Path") == facts.path, "the URL as the host has it");
        CHECK(view.copyPath == facts.path && view.finderPath.empty(), "Copy Path copies the URL; no Show in Finder");
    }
    CHECK(!unixSecondsOfFiletime(0).has_value(), "timestamp 0 is unknown");
    CHECK(unixSecondsOfFiletime(116444736000000000ULL) == std::optional<int64_t>(0), "1970-01-01 is Unix 0");
    CHECK(unixSecondsOfFiletime(116444736000000000ULL + 15ULL * 10000000ULL) == std::optional<int64_t>(15),
          "100 ns ticks to seconds");
    CHECK(utcDateText(0) == "1970-01-01 00:00:00 UTC", "the epoch");
    CHECK(utcDateText(-1) == "1969-12-31 23:59:59 UTC", "before it");
    CHECK(utcDateText(951782399) == "2000-02-28 23:59:59 UTC" && utcDateText(951782400) == "2000-02-29 00:00:00 UTC",
          "a leap day");
    CHECK(utcDateText(-11644473600LL) == "1601-01-01 00:00:00 UTC", "a FILETIME's first second");
    CHECK(utcDateText(253402300800LL) == "10000-01-01 00:00:00 UTC", "five digits of a year");
    CHECK(utcDateText(*unixSecondsOfFiletime(UINT64_MAX)) == "60056-05-28 05:36:10 UTC", "a FILETIME's last");
    CHECK(utcDateText(-62135596801LL) == "0000-12-31 23:59:59 UTC" && utcDateText(-62167219201LL) == "-001-12-31 23:59:59 UTC",
          "four characters for a year");
    CHECK(utcDateText(INT64_MAX) == "9223372036854775807" && utcDateText(INT64_MIN) == "-9223372036854775808",
          "a year past an int's: the number");

    g_context = "sizes";
    CHECK(sizeText(0) == "0 bytes" && sizeText(1) == "1 byte" && sizeText(999) == "999 bytes", "bytes");
    CHECK(sizeText(1000) == "1.0 KB (1,000 bytes)", "a kilobyte");
    CHECK(sizeText(999949) == "999.9 KB (999,949 bytes)", "just under a megabyte");
    CHECK(sizeText(999950) == "1.0 MB (999,950 bytes)", "rounds up a unit rather than 1000.0 KB");
    CHECK(sizeText(3500000000ULL) == "3.5 GB (3,500,000,000 bytes)", "gigabytes");
    CHECK(sizeText(1250) == "1.2 KB (1,250 bytes)" && sizeText(1750) == "1.8 KB (1,750 bytes)", "a tie goes to the even digit");
    CHECK(sizeText(31250000) == "31.2 MB (31,250,000 bytes)", "in megabytes too");

    g_context = "ReplayGain texts";
    CHECK(gainText(0.125) == "+0.12 dB" && gainText(-6.125) == "-6.12 dB" && gainText(0.375) == "+0.38 dB",
          "a tie goes to the even digit");
    CHECK(gainText(0) == "+0.00 dB" && gainText(-0.001) == "-0.00 dB", "the sign of what rounds to 0");
    CHECK(peakText(0.0000005) == "0.000000" && peakText(0.5 + 1.0 / 128) == "0.507812" && peakText(1) == "1.000000", "peaks");
    CHECK(gainText(1e30) == "+100000000000000001988462483865" && peakText(1e30) == "1000000000000000019884624838656",
          "a damaged value is cut after 31 characters");

    g_context = "sizes";
    CHECK(groupedNumber(0) == "0" && groupedNumber(12) == "12" && groupedNumber(123) == "123", "short numbers");
    CHECK(groupedNumber(1234) == "1,234" && groupedNumber(12345) == "12,345" && groupedNumber(123456) == "123,456" &&
              groupedNumber(1234567) == "1,234,567",
          "a comma every three digits");

    g_context = "long values: cut on screen, whole in Copy";
    {
        const std::string four(kShownValueLimit, 'x');
        const ShownValue exact = shownValue(four);
        CHECK(exact.text == four && exact.more == 0, "4,000 characters stay whole");
        const ShownValue cut = shownValue(four + "abc");
        CHECK(cut.text == four && cut.more == 3, "the first 4,000 and three more");
        CHECK(moreText(cut.more) == "(3 more characters)" && moreText(1) == "(1 more character)" &&
                  moreText(12345) == "(12,345 more characters)",
              "the more text");
        // Characters, not bytes: "é" is two bytes.
        std::string accented;
        for (int i = 0; i < 5; i++) accented += "\xC3\xA9";
        const ShownValue chars = shownValue(accented, 3);
        CHECK(chars.text == "\xC3\xA9\xC3\xA9\xC3\xA9" && chars.more == 2, "cut between characters, counted as characters");
        CHECK(shownValue("", 3).text.empty() && shownValue("", 3).more == 0, "empty");

        TrackFacts facts = fileFacts();
        const std::string lyrics = four + "\nlast line";
        facts.metas.push_back({"LYRICS", {lyrics}});
        const FileInfoView view = buildView({ShownSource::Selection, 0}, 1, &facts);
        const Row *row = rowNamed(sectionTitled(view, kMetadataTitle), "LYRICS");
        CHECK(row && row->values.size() == 1 && row->values[0] == lyrics, "the row keeps the whole value");
        CHECK(copyText(view).find(lyrics) != std::string::npos, "Copy All has it whole");
    }

    g_context = "copy text";
    {
        TrackFacts facts;
        facts.infoLoaded = true;
        facts.metas = {{"ARTIST", {"A", "B"}}, {"TITLE", {"Song"}}};
        facts.infos = {{"codec", "MP3"}};
        facts.path = "file:///a/b.mp3";
        facts.nativePath = "/a/b.mp3";
        const FileInfoView view = buildView({ShownSource::Selection, 0}, 1, &facts, utcDateText, Style::Posix);
        const std::string want =
            "Metadata\nTITLE\tSong\nARTIST\tA; B\n\nTechnical\nCodec\tMP3\n\nLocation\nPath\t/a/b.mp3\nFolder\t/a\n"
            "File name\tb.mp3\n";
        CHECK(copyText(view) == want, "a title line, name<TAB>value lines, several values joined by \"; \", a blank line between");
    }

    g_context = "info not loaded yet";
    {
        TrackFacts facts;
        facts.infoLoaded = false;
        facts.path = "file:///a/b.mp3";
        facts.nativePath = "/a/b.mp3";
        facts.length = 10;
        const FileInfoView view = buildView({ShownSource::Selection, 1}, 2, &facts);
        CHECK(view.notice == kNotLoadedText && std::string(kNotLoadedText) == "Tag info not loaded yet", "the notice");
        CHECK(view.sections.size() == 1 && view.sections[0].title == kLocationTitle, "Location alone");
        CHECK(view.caption == "Selected: 2 of 2", "the caption all the same");
        CHECK_EQ(sectionRowCount(view, kMetadataTitle), 0u, "no Metadata rows");
        CHECK_EQ(sectionRowCount(view, kLocationTitle), 3u, "Path, Folder, File name");
    }

    TEST_MAIN_END();
}
