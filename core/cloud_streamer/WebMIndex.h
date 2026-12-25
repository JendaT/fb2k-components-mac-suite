//
//  WebMIndex.h
//  cloud_streamer
//
//  The seek index (Cues) at the start of a WebM file. foobar2000's reader
//  doesn't use it: a seek walks every cluster from the start, which over the
//  network is most of the file. Header-only.
//

#pragma once

#include "common/Base.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <vector>

JL_COMPONENT_BEGIN(cloud_streamer)

struct WebMIndex {
    struct Cue {
        double seconds = 0.0;
        uint64_t offset = 0;  // of its cluster, in the file
    };
    uint64_t firstCluster = 0;
    std::vector<Cue> cues;  // in the order of time

    // The cluster to start from for `seconds`; offset 0 when it is the first one or unknown.
    Cue clusterFor(double seconds) const {
        auto after = std::upper_bound(cues.begin(), cues.end(), seconds,
                                      [](double wanted, const Cue& cue) { return wanted < cue.seconds; });
        if (after == cues.begin()) return {};
        const Cue cue = *std::prev(after);
        return cue.offset > firstCluster ? cue : Cue{};
    }
};

// Where a cluster of YouTube's Opus begins when its packets are counted, as
// foobar2000's reader does: they are 20 ms each, and the file's times are
// rounded to a millisecond.
inline double opusPacketStart(double seconds) { return std::round(seconds * 50.0) / 50.0; }

// A Void element's head: what readers skip. The element covers `length` bytes in all, 9 at least.
constexpr size_t kWebMVoidHead = 9;
inline std::array<uint8_t, kWebMVoidHead> webMVoidHead(uint64_t length) {
    const uint64_t payload = length - kWebMVoidHead;
    std::array<uint8_t, kWebMVoidHead> head{0xEC, 0x01};
    for (int i = 0; i < 7; ++i) head[2 + i] = (uint8_t)(payload >> (8 * (6 - i)));
    return head;
}

namespace webm_detail {

struct Element {
    uint32_t id = 0;
    size_t start = 0;    // of its id
    size_t payload = 0;
    uint64_t size = 0;
    bool unknownSize = false;
};

// False when the element's head isn't whole.
inline bool readHead(const uint8_t* data, size_t end, size_t at, Element& out) {
    if (at >= end) return false;
    out.start = at;
    size_t idBytes = 1;
    while (idBytes <= 4 && !(data[at] & (0x80 >> (idBytes - 1)))) ++idBytes;
    if (idBytes > 4 || idBytes >= end - at) return false;
    out.id = 0;
    for (size_t i = 0; i < idBytes; ++i) out.id = (out.id << 8) | data[at + i];
    at += idBytes;

    size_t sizeBytes = 1;
    while (sizeBytes <= 8 && !(data[at] & (0x80 >> (sizeBytes - 1)))) ++sizeBytes;
    if (sizeBytes > 8 || sizeBytes > end - at) return false;
    out.size = data[at] & (0xFF >> sizeBytes);
    for (size_t i = 1; i < sizeBytes; ++i) out.size = (out.size << 8) | data[at + i];
    out.unknownSize = out.size == (1ULL << (7 * sizeBytes)) - 1;
    out.payload = at + sizeBytes;
    return true;
}

// Calls `each` for the elements in [at, end) that are whole; stops when it returns false.
template <typename Each>
inline void forChildren(const uint8_t* data, size_t at, size_t end, Each each) {
    Element element;
    while (readHead(data, end, at, element)) {
        if (element.unknownSize || element.size > end - element.payload) return;
        if (!each(element)) return;
        at = element.payload + (size_t)element.size;
    }
}

inline uint64_t number(const uint8_t* data, const Element& element) {
    uint64_t value = 0;
    for (uint64_t i = 0; i < element.size && i < 8; ++i) value = (value << 8) | data[element.payload + i];
    return value;
}

} // namespace webm_detail

// From the start of the file. No cues when it isn't WebM, or when the index
// isn't whole in these bytes and before the first cluster.
inline WebMIndex parseWebMIndex(const uint8_t* data, size_t length) {
    using namespace webm_detail;
    WebMIndex index;
    Element element;
    if (!readHead(data, length, 0, element) || element.id != 0x1A45DFA3 || element.unknownSize ||
        element.size > length - element.payload) return {};
    if (!readHead(data, length, element.payload + (size_t)element.size, element) || element.id != 0x18538067) return {};

    const size_t segment = element.payload;  // positions in the index count from here
    uint64_t scale = 1000000;                // nanoseconds in a tick
    std::vector<std::pair<uint64_t, uint64_t>> found;
    size_t at = segment;
    while (readHead(data, length, at, element)) {
        if (element.id == 0x1F43B675) {  // Cluster
            index.firstCluster = element.start;
            break;
        }
        if (element.unknownSize || element.size > length - element.payload) return {};
        const size_t end = element.payload + (size_t)element.size;
        if (element.id == 0x1549A966) {  // Info
            forChildren(data, element.payload, end, [&](const Element& child) {
                if (child.id == 0x2AD7B1) scale = number(data, child);
                return true;
            });
        } else if (element.id == 0x1C53BB6B) {  // Cues
            forChildren(data, element.payload, end, [&](const Element& point) {
                if (point.id != 0xBB) return true;
                uint64_t time = 0, position = 0;
                bool placed = false;
                forChildren(data, point.payload, point.payload + (size_t)point.size, [&](const Element& child) {
                    if (child.id == 0xB3) time = number(data, child);
                    if (child.id == 0xB7) {
                        forChildren(data, child.payload, child.payload + (size_t)child.size, [&](const Element& part) {
                            if (part.id == 0xF1) {
                                position = number(data, part);
                                placed = true;
                            }
                            return true;
                        });
                    }
                    return true;
                });
                if (placed) found.emplace_back(time, position);
                return true;
            });
        }
        at = end;
    }
    if (index.firstCluster == 0) return {};
    for (const auto& [time, position] : found) {
        index.cues.push_back({(double)time * (double)scale / 1e9, segment + position});
    }
    std::sort(index.cues.begin(), index.cues.end(),
              [](const WebMIndex::Cue& a, const WebMIndex::Cue& b) { return a.seconds < b.seconds; });
    return index;
}

JL_COMPONENT_END
