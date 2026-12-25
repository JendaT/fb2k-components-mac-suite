//
//  RangeReader.h
//  cloud_streamer
//
//  Reads a web file in pieces, as if it were on disk. YouTube holds a plain
//  download down to about twice the playing speed (30 KB/s, Dec 2026), which
//  makes every start and seek wait for seconds; ranges come at full speed.
//  The network comes in as a function: the unit tests run it with a fake one.
//

#pragma once

#include "common/DateTime.h"
#include <cstddef>
#include <cstdint>
#include <functional>
#include <memory>
#include <string>

JL_COMPONENT_BEGIN(cloud_streamer)

struct RangeResponse {
    int status = 0;          // HTTP status, 0 = no answer
    SharedBytes data;
    uint64_t totalSize = 0;  // the whole file's, from Content-Range
    std::string message;     // why there is no answer
};

using RangeCompletion = std::function<void(const RangeResponse&)>;

// Asks for `length` bytes from `offset` and returns. The completion comes once, on any thread.
using RangeFetch =
    std::function<void(const std::string& link, uint64_t offset, uint64_t length, RangeCompletion completion)>;

using AbortCheck = std::function<bool()>;

// A new link to the same file once the server refuses the old one, "" when
// there is none. May block; gives up when aborting says so.
using LinkRefresh = std::function<std::string(const AbortCheck& aborting)>;

// The file's size in "bytes 0-99/1234", 0 when it isn't there.
uint64_t totalSizeFromContentRange(const std::string& header);

class RangeReader {
public:
    static constexpr uint64_t kChunkSize = 512 * 1024;  // half a minute of 128 kbps audio
    static constexpr size_t kMaxChunks = 32;            // 16 MB: a song stays whole, a long mix doesn't

    enum class Result { Ok, Aborted, Failed };

    RangeReader(std::string link, RangeFetch fetch, LinkRefresh refresh, std::shared_ptr<Clock> clock);
    ~RangeReader();
    RangeReader(const RangeReader&) = delete;
    RangeReader& operator=(const RangeReader&) = delete;

    // One thread at a time calls these, and they block.

    // First: loads the start of the file and learns its size.
    Result open(const AbortCheck& aborting);
    // Fills the buffer unless the file ends first. `got` counts only when Ok.
    Result read(uint64_t offset, void* buffer, size_t bytes, size_t& got, const AbortCheck& aborting);

    uint64_t size() const { return m_size; }
    const std::string& error() const { return m_error; }  // after Failed
    int requestCount() const { return m_requests; }

private:
    struct Chunk;
    struct Shared;

    std::shared_ptr<Chunk> chunkAt(uint64_t index);  // starts its request when it isn't there yet
    Result load(uint64_t index, SharedBytes& data, const AbortCheck& aborting);
    bool waitFor(const std::shared_ptr<Chunk>& chunk, const AbortCheck& aborting);
    void dropUnfinished();
    void trim(uint64_t current);

    std::string m_link;
    const RangeFetch m_fetch;
    const LinkRefresh m_refresh;
    const std::shared_ptr<Clock> m_time;
    const std::shared_ptr<Shared> m_shared;  // a late answer keeps it alive
    uint64_t m_size = 0;                     // 0 until open
    uint64_t m_clock = 0;
    int m_requests = 0;
    std::string m_error;
};

JL_COMPONENT_END
