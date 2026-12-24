//
//  RangedStreamFile.mm
//  foo_jl_cloud_streamer_mac
//
//  A web stream as a seekable foobar2000 file, read through RangeReader
//

#include "RangedStreamFile.h"
#include "../Services/RangeFetch.h"

namespace cloud_streamer {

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

void RangedStreamFile::open(const std::string& link, const char* contentType, LinkRefresh refresh,
                            abort_callback& p_abort) {
    m_reader = std::make_unique<RangeReader>(link, fetchRange, std::move(refresh));
    m_contentType = contentType;
    m_position = 0;
    check(m_reader->open([&p_abort] { return p_abort.is_aborting(); }));
}

t_size RangedStreamFile::read(void* p_buffer, t_size p_bytes, abort_callback& p_abort) {
    size_t got = 0;
    check(m_reader->read(m_position, p_buffer, p_bytes, got, [&p_abort] { return p_abort.is_aborting(); }));
    m_position += got;
    return got;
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

} // namespace cloud_streamer
