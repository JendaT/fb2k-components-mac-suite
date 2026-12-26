#include "album_art/Picture.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr double kConvertedQuality = 0.95;

bool hasAt(ByteView file, std::size_t at, std::string_view text) {
    return file.size() >= at + text.size() && std::equal(text.begin(), text.end(), file.begin() + static_cast<std::ptrdiff_t>(at), [](char c, std::uint8_t b) { return static_cast<std::uint8_t>(c) == b; });
}

// Its end mark comes after the start of the pixels: a small picture among the camera's data has one of its own.
bool isWholeJpeg(ByteView file) {
    std::size_t at = 2;
    while (at + 4 <= file.size()) {
        const std::uint8_t mark = file[at + 1];
        if (file[at] != 0xFF || mark == 0xFF) {                    // filling
            ++at;
        } else if (mark == 0xDA) {
            for (std::size_t end = file.size() - 2; end > at; --end) if (file[end] == 0xFF && file[end + 1] == 0xD9) return true;
            return false;
        } else if (mark <= 0x01 || (mark >= 0xD0 && mark <= 0xD9)) {   // these have no length
            at += 2;
        } else {
            at += 2 + (static_cast<std::size_t>(file[at + 2]) << 8 | file[at + 3]);
        }
    }
    return false;
}

bool isWholePng(ByteView file) {
    std::uint64_t at = 8;
    while (at + 12 <= file.size()) {
        const auto chunk = static_cast<std::size_t>(at);
        if (hasAt(file, chunk + 4, "IEND")) return true;
        at += 12 + (std::uint64_t{file[chunk]} << 24 | std::uint64_t{file[chunk + 1]} << 16 | std::uint64_t{file[chunk + 2]} << 8 | file[chunk + 3]);
    }
    return false;
}

}  // namespace

std::optional<PictureFormat> pictureFormat(ByteView file) {
    using namespace std::string_view_literals;
    if (hasAt(file, 0, "\xFF\xD8\xFF")) return PictureFormat::Jpeg;
    if (hasAt(file, 0, "\x89PNG\r\n\x1A\n")) return PictureFormat::Png;
    if (hasAt(file, 0, "GIF8") || hasAt(file, 0, "BM") || hasAt(file, 0, "II*\0"sv) || hasAt(file, 0, "MM\0*"sv)) return PictureFormat::Other;
    if (hasAt(file, 0, "RIFF") && hasAt(file, 8, "WEBP")) return PictureFormat::Other;
    if (hasAt(file, 4, "ftyp") && (hasAt(file, 8, "avif") || hasAt(file, 8, "heic") || hasAt(file, 8, "heix") || hasAt(file, 8, "mif1"))) return PictureFormat::Other;
    return std::nullopt;
}

const char* pictureExtension(PictureFormat format) { return format == PictureFormat::Png ? "png" : "jpg"; }

Result<Picture> readPicture(SharedBytes file, ImageCodec& codec) {
    const std::optional<PictureFormat> format = file ? pictureFormat(*file) : std::nullopt;
    if (!format) return Error{ErrorKind::Malformed, 0, "not a picture"};
    if (*format == PictureFormat::Other) {
        const Result<Image> image = codec.decode(*file, 0);
        if (!image) return image.error();
        Result<Bytes> jpeg = codec.encodeJpeg(image.value(), kConvertedQuality);
        if (!jpeg) return jpeg.error();
        return Picture{.bytes = std::make_shared<const Bytes>(std::move(jpeg.value())), .format = PictureFormat::Jpeg,
                       .pixels = {static_cast<double>(image.value().width), static_cast<double>(image.value().height)}, .url = {}};
    }
    if (!(*format == PictureFormat::Jpeg ? isWholeJpeg(*file) : isWholePng(*file))) return Error{ErrorKind::Malformed, 0, "the picture was cut off"};
    const Result<Size> pixels = codec.readSize(*file);
    if (!pixels) return pixels.error();
    return Picture{.bytes = std::move(file), .format = *format, .pixels = pixels.value(), .url = {}};
}

JL_COMPONENT_END
