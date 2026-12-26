#include "album_art/Picture.h"
#include "common/tests/Check.h"
#include "PictureSamples.h"

using namespace samples;

namespace {

std::optional<PictureFormat> formatOf(std::string_view file) { return pictureFormat(bytes(file)); }
Result<Picture> read(std::string_view file) {
    FakeCodec codec;
    return readPicture(shared(file), codec);
}
bool isMalformed(const Result<Picture>& r) { return !r && r.error().kind == ErrorKind::Malformed; }

TEST(formats) {
    using namespace std::string_view_literals;
    CHECK(formatOf(jpeg("a")) == PictureFormat::Jpeg);
    CHECK(formatOf(png("a")) == PictureFormat::Png);
    for (const std::string_view other : {"GIF87a"sv, "GIF89a"sv, "BM1234"sv, "II*\0"sv, "MM\0*"sv, "RIFF1234WEBPVP8 "sv, "\0\0\0 ftypavif"sv, "\0\0\0 ftypheic"sv, "\0\0\0 ftypmif1"sv})
        CHECK(formatOf(other) == PictureFormat::Other);
    for (const std::string_view none : {""sv, "\xFF"sv, "\xFF\xD8"sv, "\x89PNG"sv, "RIFF1234WAVE"sv, "\0\0\0 ftypmp42"sv, "<!DOCTYPE html><html>"sv, "{\"error\":404}"sv, " GIF89a"sv})
        CHECK(!formatOf(none));
    CHECK_EQ(std::string(pictureExtension(PictureFormat::Jpeg)), "jpg");
    CHECK_EQ(std::string(pictureExtension(PictureFormat::Png)), "png");
}

TEST(byteForByte) {
    for (const std::string& file : {jpeg("a", 1414, 1400), png("a", 1414, 1400)}) {
        const SharedBytes given = shared(file);
        FakeCodec codec;
        const auto r = readPicture(given, codec);
        CHECK(r && r.value().bytes == given);
        CHECK(r && r.value().pixels == (Size{1414, 1400}));
        CHECK(r && !r.value().thumbnail);
    }
    CHECK(read(jpeg("a")).value().format == PictureFormat::Jpeg);
    CHECK(read(png("a")).value().format == PictureFormat::Png);
}

TEST(othersBecomeJpegs) {
    const auto r = read(gif("a", 30, 20));
    CHECK(r && r.value().format == PictureFormat::Jpeg);
    CHECK_EQ(r ? asText(*r.value().bytes) : "", jpeg("a@95", 30, 20));
    CHECK(r && r.value().pixels == (Size{30, 20}));
    CHECK(isMalformed(read("GIF89a")));
    FakeCodec codec;
    codec.failsToEncode = true;
    CHECK(!readPicture(shared(gif("a")), codec));
}

TEST(cutOff) {
    for (const std::string& whole : {jpeg("a"), png("a")}) {
        CHECK(static_cast<bool>(read(whole)));
        CHECK(static_cast<bool>(read(whole + "more")));            // some files have something behind them
        for (std::size_t n = 0; n + (whole[1] == 'P' ? 4 : 0) < whole.size(); ++n) CHECK(isMalformed(read(whole.substr(0, n))));   // but for the last checksum
    }
    // The end of the small picture that a camera puts in front isn't this one's.
    const std::string preview = "<a|1x1>" + jpeg("s"), start = "\xFF\xD8\xFF\xE1" + std::string{'\0', static_cast<char>(preview.size() + 2)} + preview + "\xFF\xDA";
    CHECK(isMalformed(read(start + "pixels")));
    CHECK(static_cast<bool>(read(start + "pixels\xFF\xD9")));
}

TEST(noPicture) {
    CHECK(isMalformed(read("<!DOCTYPE html><title>403|1x1></title>")));
    CHECK(isMalformed(read("")));
    FakeCodec codec;
    CHECK(isMalformed(readPicture(nullptr, codec)));
    const std::string nameless = "\xFF\xD8" + std::string("\xFF\xDA\0\x02pixels\xFF\xD9", 12);
    CHECK(isMalformed(read(nameless)));                            // the codec can't read it
}

}  // namespace
