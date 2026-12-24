#include "common/gzip/Gzip.h"
#include <algorithm>
#include <array>
#include <limits>
#include <zlib.h>

JL_BEGIN
namespace {

using Chunk = std::array<std::uint8_t, 32768>;

Error zlibError(const z_stream& stream, int code, ErrorKind kind) {
    return {kind, code, stream.msg ? stream.msg : zError(code)};
}

// zlib counts input in unsigned int, so a longer one goes in by parts.
void feed(z_stream& stream, ByteView& rest) {
    if (stream.avail_in > 0 || rest.empty()) return;
    const std::size_t n = std::min<std::size_t>(rest.size(), std::numeric_limits<uInt>::max());
    stream.next_in = const_cast<Bytef*>(rest.data());
    stream.avail_in = static_cast<uInt>(n);
    rest = rest.subspan(n);
}

struct EndDeflate { z_stream& stream; ~EndDeflate() { deflateEnd(&stream); } };
struct EndInflate { z_stream& stream; ~EndInflate() { inflateEnd(&stream); } };

}

Result<Bytes> deflateZlib(ByteView data, int level) {
    z_stream stream{};
    int code = deflateInit(&stream, level);
    if (code != Z_OK) return zlibError(stream, code, ErrorKind::Failed);
    const EndDeflate end{stream};

    Bytes out;
    Chunk chunk;
    do {
        feed(stream, data);
        stream.next_out = chunk.data();
        stream.avail_out = static_cast<uInt>(chunk.size());
        code = deflate(&stream, data.empty() ? Z_FINISH : Z_NO_FLUSH);
        if (code != Z_OK && code != Z_STREAM_END) return zlibError(stream, code, ErrorKind::Failed);
        out.insert(out.end(), chunk.data(), stream.next_out);
    } while (code != Z_STREAM_END);
    return out;
}

Result<Bytes> inflateZlib(ByteView data, std::size_t maxBytes) {
    z_stream stream{};
    int code = inflateInit(&stream);
    if (code != Z_OK) return zlibError(stream, code, ErrorKind::Failed);
    const EndInflate end{stream};

    Bytes out;
    Chunk chunk;
    do {
        feed(stream, data);
        stream.next_out = chunk.data();
        stream.avail_out = static_cast<uInt>(chunk.size());
        code = inflate(&stream, Z_NO_FLUSH);
        // Z_BUF_ERROR: the input ended before the stream did.
        if (code != Z_OK && code != Z_STREAM_END) {
            return zlibError(stream, code, code == Z_MEM_ERROR ? ErrorKind::Failed : ErrorKind::Malformed);
        }
        const std::size_t made = chunk.size() - stream.avail_out;
        if (made > maxBytes - out.size()) return Error{ErrorKind::TooLarge, 0, "more data than expected"};
        out.insert(out.end(), chunk.data(), chunk.data() + made);
    } while (code != Z_STREAM_END);
    return out;
}
JL_END
