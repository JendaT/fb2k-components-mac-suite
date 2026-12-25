//
//  RangeReader.cpp
//  cloud_streamer
//
//  Reads a web file in pieces, as if it were on disk
//

#include "cloud_streamer/RangeReader.h"
#include <algorithm>
#include <chrono>
#include <condition_variable>
#include <cstdlib>
#include <cstring>
#include <map>
#include <mutex>

JL_COMPONENT_BEGIN(cloud_streamer)

namespace {

constexpr int kAttempts = 3;
constexpr auto kAnswerTime = std::chrono::seconds(30);
constexpr auto kPoll = std::chrono::milliseconds(50);

} // anonymous namespace

uint64_t totalSizeFromContentRange(const std::string& header) {
    const size_t slash = header.find('/');
    return slash == std::string::npos ? 0 : std::strtoull(header.c_str() + slash + 1, nullptr, 10);
}

struct RangeReader::Chunk {
    bool done = false;  // these two under Shared's lock
    RangeResponse response;
    uint64_t used = 0;  // the reader's own
};

struct RangeReader::Shared {
    std::mutex mutex;
    std::condition_variable answered;
    std::map<uint64_t, std::shared_ptr<Chunk>> chunks;  // the reader's own: no answer touches it
};

RangeReader::RangeReader(std::string link, RangeFetch fetch, LinkRefresh refresh, std::shared_ptr<Clock> clock)
    : m_link(std::move(link)), m_fetch(std::move(fetch)), m_refresh(std::move(refresh)),
      m_time(std::move(clock)), m_shared(std::make_shared<Shared>()) {}

RangeReader::~RangeReader() = default;

std::shared_ptr<RangeReader::Chunk> RangeReader::chunkAt(uint64_t index) {
    std::shared_ptr<Chunk>& slot = m_shared->chunks[index];
    if (!slot) {
        slot = std::make_shared<Chunk>();
        const uint64_t offset = index * kChunkSize;
        const uint64_t length = m_size > 0 ? std::min(kChunkSize, m_size - offset) : kChunkSize;
        ++m_requests;
        m_fetch(m_link, offset, length, [shared = m_shared, chunk = slot](const RangeResponse& response) {
            {
                std::lock_guard<std::mutex> lock(shared->mutex);
                chunk->response = response;
                chunk->done = true;
            }
            shared->answered.notify_all();
        });
    }
    slot->used = ++m_clock;
    return slot;
}

// False when aborted. Without an answer in time the chunk stays undone.
bool RangeReader::waitFor(const std::shared_ptr<Chunk>& chunk, const AbortCheck& aborting) {
    const auto deadline = m_time->continuous() + kAnswerTime;
    std::unique_lock<std::mutex> lock(m_shared->mutex);
    while (!chunk->done && m_time->continuous() < deadline) {
        m_shared->answered.wait_for(lock, kPoll);
        if (chunk->done) break;
        lock.unlock();
        if (aborting()) return false;
        lock.lock();
    }
    return true;
}

void RangeReader::dropUnfinished() {
    std::lock_guard<std::mutex> lock(m_shared->mutex);
    std::erase_if(m_shared->chunks, [](const auto& entry) {
        return !entry.second->done || entry.second->response.status != 206;
    });
}

RangeReader::Result RangeReader::load(uint64_t index, SharedBytes& data, const AbortCheck& aborting) {
    bool refreshed = false;
    for (int attempt = 1;; ++attempt) {
        if (aborting()) return Result::Aborted;
        const std::shared_ptr<Chunk> chunk = chunkAt(index);
        if (!waitFor(chunk, aborting)) return Result::Aborted;

        RangeResponse response;
        {
            std::lock_guard<std::mutex> lock(m_shared->mutex);
            if (chunk->done) response = chunk->response;
            else response.message = "no answer in time";
        }

        if (response.status == 206 && response.totalSize > 0) {
            if (m_size > 0 && response.totalSize != m_size) {
                m_error = "the stream is no longer the same file";
                return Result::Failed;
            }
            const uint64_t offset = index * kChunkSize;
            const uint64_t left = response.totalSize > offset ? response.totalSize - offset : 0;
            if ((response.data ? response.data->size() : 0) == std::min(kChunkSize, left)) {
                m_size = response.totalSize;
                data = response.data;
                return Result::Ok;
            }
            response.message = "the answer was cut short";
        }

        m_shared->chunks.erase(index);
        if (!response.message.empty()) {
            m_error = response.message;
        } else if (response.status == 403) {
            m_error = "the link is no longer accepted";  // no "403": the decoder would restart the track on it
        } else {
            m_error = "the server answered " + std::to_string(response.status);
        }

        if (response.status == 403) {
            if (refreshed || !m_refresh) return Result::Failed;
            const std::string link = m_refresh(aborting);
            if (aborting()) return Result::Aborted;
            if (link.empty()) return Result::Failed;
            m_link = link;
            refreshed = true;
            dropUnfinished();
            continue;
        }
        if (attempt >= kAttempts || response.status == 404 || response.status == 416) return Result::Failed;

        // A short break, ended by an abort.
        const auto until = m_time->continuous() + std::chrono::milliseconds(250 * attempt);
        while (m_time->continuous() < until) {
            if (aborting()) return Result::Aborted;
            std::unique_lock<std::mutex> lock(m_shared->mutex);
            m_shared->answered.wait_for(lock, kPoll);
        }
    }
}

// Forgets the chunks used longest ago. An answer still on its way to one is dropped with it.
void RangeReader::trim(uint64_t current) {
    auto& chunks = m_shared->chunks;
    while (chunks.size() > kMaxChunks) {
        auto oldest = chunks.end();
        for (auto it = chunks.begin(); it != chunks.end(); ++it) {
            if (it->first == current || it->first == current + 1) continue;
            if (oldest == chunks.end() || it->second->used < oldest->second->used) oldest = it;
        }
        chunks.erase(oldest);
    }
}

RangeReader::Result RangeReader::open(const AbortCheck& aborting) {
    SharedBytes data;
    return load(0, data, aborting);
}

RangeReader::Result RangeReader::read(uint64_t offset, void* buffer, size_t bytes, size_t& got,
                                      const AbortCheck& aborting) {
    got = 0;
    while (got < bytes && offset < m_size) {
        const uint64_t index = offset / kChunkSize;
        SharedBytes data;
        const Result result = load(index, data, aborting);
        if (result != Result::Ok) return result;

        const size_t inChunk = static_cast<size_t>(offset - index * kChunkSize);
        const size_t count = std::min(bytes - got, data->size() - inChunk);
        std::memcpy(static_cast<uint8_t*>(buffer) + got, data->data() + inChunk, count);
        got += count;
        offset += count;

        // The next piece is on its way before the decoder asks for it.
        if ((index + 1) * kChunkSize < m_size && m_shared->chunks.count(index + 1) == 0) chunkAt(index + 1);
        trim(index);
    }
    return Result::Ok;
}

JL_COMPONENT_END
