//
//  WebMIndexTests.mm
//  foo_jl_cloud_streamer_mac
//
//  Unit tests for the WebM seek index: a small file built here, cut and broken
//  ones, and the Void element that hides skipped clusters. No SDK.
//

#include "../src/Core/WebMIndex.h"
#include <cstdio>
#include <string>

using namespace cloud_streamer;
using Bytes = std::vector<uint8_t>;

static int g_failures = 0;
static int g_checks = 0;
#define CHECK(cond, what)                                  \
    do {                                                   \
        g_checks++;                                        \
        if (!(cond)) {                                     \
            g_failures++;                                  \
            printf("FAIL %s\n", what);                     \
        }                                                  \
    } while (0)

static Bytes join(std::initializer_list<Bytes> parts) {
    Bytes out;
    for (const auto& part : parts) out.insert(out.end(), part.begin(), part.end());
    return out;
}
static Bytes box(Bytes id, const Bytes& payload) {
    id.push_back(0x40 | (uint8_t)(payload.size() >> 8));  // two-byte size
    id.push_back((uint8_t)payload.size());
    return join({id, payload});
}
static Bytes be(uint64_t value, int bytes) {
    Bytes out;
    while (bytes-- > 0) out.push_back((uint8_t)(value >> (8 * bytes)));
    return out;
}
static Bytes cue(uint64_t time, uint64_t position) {
    return box({0xBB}, join({box({0xB3}, be(time, 3)), box({0xB7}, join({box({0xF7}, {1}), box({0xF1}, be(position, 4))}))}));
}

int main() {
    const Bytes ebml = box({0x1A, 0x45, 0xDF, 0xA3}, Bytes(20, 1));
    const Bytes info = box({0x15, 0x49, 0xA9, 0x66}, box({0x2A, 0xD7, 0xB1}, be(1000000, 3)));
    const Bytes cues = box({0x1C, 0x53, 0xBB, 0x6B}, join({cue(0, 500), cue(10001, 9000), cue(20001, 18000)}));
    const Bytes cluster = join({{0x1F, 0x43, 0xB6, 0x75}, {0x10, 0x20, 0x00, 0x00}, Bytes(50, 7)});  // not whole here
    const Bytes segmentHead = {0x18, 0x53, 0x80, 0x67, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF};
    const Bytes file = join({ebml, segmentHead, info, cues, cluster});
    const uint64_t segment = ebml.size() + segmentHead.size();

    const WebMIndex index = parseWebMIndex(file.data(), file.size());
    CHECK(index.firstCluster == segment + info.size() + cues.size(), "first cluster");
    CHECK(index.cues.size() == 3, "every cue");
    CHECK(index.cues[1].offset == segment + 9000, "positions count from the segment");
    CHECK(index.cues[1].seconds > 10.0 && index.cues[1].seconds < 10.002, "times in seconds");
    CHECK(index.clusterFor(15).offset == segment + 9000, "the cluster a time is in");
    CHECK(index.clusterFor(10.0).offset != segment + 9000, "not one that starts after it");
    CHECK(index.clusterFor(99999).offset == segment + 18000, "past the end: the last");
    CHECK(index.clusterFor(-1).offset == 0, "before the start: none");

    CHECK(index.clusterFor(15).seconds == index.cues[1].seconds, "with its time");
    CHECK(opusPacketStart(index.cues[1].seconds) == 10.0, "a time rounded up in the file");
    CHECK(opusPacketStart(10.019) == 10.02, "and one rounded down");

    const Bytes slow = join({ebml, segmentHead, box({0x15, 0x49, 0xA9, 0x66}, box({0x2A, 0xD7, 0xB1}, be(2000000, 3))), cues, cluster});
    CHECK(parseWebMIndex(slow.data(), slow.size()).cues[2].seconds > 40.0, "the file's own time scale");
    const Bytes late = join({ebml, segmentHead, info, cluster, cues});
    CHECK(parseWebMIndex(late.data(), late.size()).cues.empty(), "an index after the audio isn't there");
    CHECK(parseWebMIndex(late.data(), late.size()).clusterFor(15).offset == 0, "and gives no place");

    bool safe = true;
    for (size_t cut = 0; cut < file.size(); ++cut) {  // each on its own allocation, for the address sanitizer
        const Bytes part(file.begin(), file.begin() + (ptrdiff_t)cut);
        const WebMIndex some = parseWebMIndex(part.data(), part.size());
        safe = safe && (some.cues.empty() || some.cues.size() == 3);
    }
    CHECK(safe, "a cut file gives all of the index or none");
    for (size_t at = 0; at < file.size(); ++at) {
        for (uint8_t value : {0x00, 0x01, 0x7F, 0xFF}) {
            Bytes broken = file;
            broken[at] = value;
            parseWebMIndex(broken.data(), broken.size());
        }
    }
    const Bytes mp4 = {0, 0, 0, 24, 'f', 't', 'y', 'p', 0, 0, 0, 0};
    CHECK(parseWebMIndex(mp4.data(), mp4.size()).cues.empty(), "MP4 has none");

    const auto head = webMVoidHead(0x123456789);
    webm_detail::Element element;
    CHECK(webm_detail::readHead(head.data(), head.size(), 0, element) && element.id == 0xEC, "a Void element");
    CHECK(element.payload == kWebMVoidHead && element.payload + element.size == 0x123456789, "ends at the cluster");

    printf("\n%s: %d checks, %d failures\n", g_failures == 0 ? "PASS" : "FAIL", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
