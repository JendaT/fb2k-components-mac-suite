//
//  TidalMemoryFile.cpp
//

#include "tidal/fb2k/TidalMemoryFile.h"

#include <algorithm>
#include <cstring>

JL_COMPONENT_BEGIN(tidal)

void MemoryFile::initWithData(std::shared_ptr<const void> keeper, ByteView data, const char *contentType) {
    m_keeper = std::move(keeper);
    m_data = data;
    m_position = 0;
    m_contentType = contentType ? contentType : "application/octet-stream";
}

t_size MemoryFile::read(void *p_buffer, t_size p_bytes, abort_callback &p_abort) {
    p_abort.check();
    if (p_bytes == 0 || m_position >= m_data.size()) return 0;
    const auto start = static_cast<std::size_t>(m_position);
    const std::size_t toRead = std::min<std::size_t>(m_data.size() - start, p_bytes);
    std::memcpy(p_buffer, m_data.data() + start, toRead);
    m_position += toRead;
    return toRead;
}

void MemoryFile::write(const void *, t_size, abort_callback &) {
    throw exception_io_denied();
}

t_filesize MemoryFile::get_size(abort_callback &) {
    return m_data.size();
}

t_filesize MemoryFile::get_position(abort_callback &) {
    return m_position;
}

void MemoryFile::resize(t_filesize, abort_callback &) {
    throw exception_io_denied();
}

void MemoryFile::seek(t_filesize p_position, abort_callback &) {
    if (!m_keeper || p_position > m_data.size()) throw exception_io_seek_out_of_range();
    m_position = p_position;
}

bool MemoryFile::can_seek() { return true; }

bool MemoryFile::get_content_type(pfc::string_base &p_out) {
    p_out = m_contentType.c_str();
    return !m_contentType.empty();
}

void MemoryFile::reopen(abort_callback &) {
    m_position = 0;
}

bool MemoryFile::is_remote() { return false; }

t_filetimestamp MemoryFile::get_timestamp(abort_callback &) {
    return filetimestamp_invalid;
}

JL_COMPONENT_END
