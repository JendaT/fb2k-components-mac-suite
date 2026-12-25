//
//  RangedStreamFile.cpp
//  cloud_streamer
//
//  A web stream as a seekable foobar2000 file, read through RangeReader
//

#include "cloud_streamer/fb2k/RangedStreamFile.h"
#include <vector>

JL_COMPONENT_BEGIN(cloud_streamer)

void RangedStreamFile::check(RangeReader::Result result) {
    switch (result) {
        case RangeReader::Result::Ok:
            return;
        case RangeReader::Result::Aborted:
            throw exception_aborted();
        case RangeReader::Result::Failed:
            pfc::throw_exception_with_message<exception_io_data>(("Stream: " + m_reader->error()).c_str());
    }
}

void RangedStreamFile::open(const std::string& link, const char* contentType, RangeFetch fetch,
                            LinkRefresh refresh, std::shared_ptr<Clock> clock, abort_callback& p_abort) {
    m_reader = std::make_unique<RangeReader>(link, std::move(fetch), std::move(refresh), std::move(clock));
    m_contentType = contentType;
    m_position = 0;
    check(m_reader->open([&p_abort] { return p_abort.is_aborting(); }));
}

t_size RangedStreamFile::read(void* p_buffer, t_size p_bytes, abort_callback& p_abort) {
    size_t got = 0;
    check(m_reader->read(m_position, p_buffer, p_bytes, got, [&p_abort] { return p_abort.is_aborting(); }));
    if (m_skipEnd > 0) {
        const auto head = webMVoidHead(m_skipEnd - m_index.firstCluster);
        for (size_t i = 0; i < head.size(); ++i) {
            const uint64_t at = m_index.firstCluster + i;
            if (at >= m_position && at - m_position < got) ((uint8_t*)p_buffer)[at - m_position] = head[i];
        }
    }
    m_position += got;
    return got;
}

void RangedStreamFile::loadIndex(abort_callback& p_abort) {
    std::vector<uint8_t> start(RangeReader::kChunkSize);  // open() has loaded it
    size_t got = 0;
    check(m_reader->read(0, start.data(), start.size(), got, [&p_abort] { return p_abort.is_aborting(); }));
    m_index = parseWebMIndex(start.data(), got);
}

double RangedStreamFile::skipTo(double seconds) {
    const WebMIndex::Cue cluster = m_index.clusterFor(seconds);
    const bool worthIt = cluster.offset >= m_index.firstCluster + kWebMVoidHead && cluster.offset < m_reader->size();
    m_skipEnd = worthIt ? cluster.offset : 0;
    return worthIt ? opusPacketStart(cluster.seconds) : 0.0;
}

void RangedStreamFile::write(const void*, t_size, abort_callback&) { throw exception_io_denied(); }

void RangedStreamFile::resize(t_filesize, abort_callback&) { throw exception_io_denied(); }

t_filesize RangedStreamFile::get_size(abort_callback&) { return m_reader->size(); }

t_filesize RangedStreamFile::get_position(abort_callback&) { return m_position; }

void RangedStreamFile::seek(t_filesize p_position, abort_callback&) {
    if (p_position > m_reader->size()) throw exception_io_seek_out_of_range();
    m_position = p_position;
}

bool RangedStreamFile::get_content_type(pfc::string_base& p_out) {
    p_out = m_contentType.c_str();
    return true;
}

JL_COMPONENT_END
