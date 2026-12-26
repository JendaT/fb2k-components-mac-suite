#pragma once

#include "album_art/Picture.h"
#include "common/tests/Fakes.h"

// Files that are pictures by their marks, with a name and a size inside, and a codec that knows only these.
namespace samples {
using namespace jl;
using namespace jl::album_art;

inline std::string asText(ByteView b) { return {b.begin(), b.end()}; }
inline Bytes bytes(std::string_view s) { return {s.begin(), s.end()}; }
inline SharedBytes shared(std::string_view s) { return std::make_shared<const Bytes>(bytes(s)); }

inline std::string label(const std::string& name, int w, int h) { return "<" + name + "|" + std::to_string(w) + "x" + std::to_string(h) + ">"; }
inline std::string jpeg(const std::string& name, int w = 100, int h = 80) {
    const std::string inside = label(name, w, h);
    return "\xFF\xD8\xFF\xFE" + std::string{'\0', static_cast<char>(inside.size() + 2)} + inside + std::string("\xFF\xDA\0\x02pixels\xFF\xD9", 12);
}
inline std::string png(const std::string& name, int w = 100, int h = 80) {
    const std::string inside = label(name, w, h);
    return "\x89PNG\r\n\x1A\n" + std::string{'\0', '\0', '\0', static_cast<char>(inside.size())} + "tEXt" + inside + "sum." + std::string("\0\0\0\0IENDsum.", 12);
}
inline std::string gif(const std::string& name, int w = 100, int h = 80) { return "GIF89a" + label(name, w, h); }

// Of such a file, or "-".
inline std::string nameOf(ByteView file) {
    const std::string s = asText(file);
    const std::size_t start = s.find('<'), end = s.find('|');
    return start == s.npos || end == s.npos ? "-" : s.substr(start + 1, end - start - 1);
}

struct FakeCodec final : ImageCodec {
    Result<Size> readSize(ByteView file) override {
        const std::string s = asText(file);
        const std::size_t bar = s.find('|'), x = s.find('x', bar == s.npos ? 0 : bar), end = s.find('>');
        if (bar == s.npos || x == s.npos || end == s.npos) return Error{ErrorKind::Malformed, 0, "no size"};
        return Size{std::stod(s.substr(bar + 1, x - bar - 1)), std::stod(s.substr(x + 1, end - x - 1))};
    }
    Result<Image> decode(ByteView file, int maxSide) override {
        CHECK_EQ(maxSide, 0);
        const auto size = readSize(file);
        if (!size) return size.error();
        return Image{static_cast<int>(size.value().w), static_cast<int>(size.value().h), true, shared(nameOf(file))};
    }
    Result<Bytes> encodeJpeg(const Image& image, double quality) override {
        if (failsToEncode) return Error{ErrorKind::Failed, 0, "no"};
        return bytes(jpeg(asText(*image.rgba) + "@" + std::to_string(static_cast<int>(quality * 100 + 0.5)), image.width, image.height));
    }
    Result<Bytes> encodePng(const Image&) override { return Error{ErrorKind::Failed, 0, "not asked for"}; }
    bool failsToEncode = false;
};

}  // namespace samples
