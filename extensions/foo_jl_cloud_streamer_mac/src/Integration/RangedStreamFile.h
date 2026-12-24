//
//  RangedStreamFile.h
//  foo_jl_cloud_streamer_mac
//
//  A web stream as a seekable foobar2000 file, read through RangeReader
//

#pragma once

#include "../fb2k_sdk.h"
#include "../Core/RangeReader.h"
#include <memory>
#include <string>

namespace cloud_streamer {

class RangedStreamFile : public file {
public:
    // Before anything else. Throws when the stream can't be opened.
    void open(const std::string& link, const char* contentType, LinkRefresh refresh, abort_callback& p_abort);

    t_size read(void* p_buffer, t_size p_bytes, abort_callback& p_abort) override;
    void write(const void* p_buffer, t_size p_bytes, abort_callback& p_abort) override;
    t_filesize get_size(abort_callback& p_abort) override;
    t_filesize get_position(abort_callback& p_abort) override;
    void resize(t_filesize p_size, abort_callback& p_abort) override;
    void seek(t_filesize p_position, abort_callback& p_abort) override;
    bool can_seek() override { return true; }
    bool get_content_type(pfc::string_base& p_out) override;
    void reopen(abort_callback& p_abort) override { seek(0, p_abort); }
    bool is_remote() override { return true; }
    t_filetimestamp get_timestamp(abort_callback&) override { return filetimestamp_invalid; }

    int requestCount() const { return m_reader ? m_reader->requestCount() : 0; }

private:
    void check(RangeReader::Result result);  // throws unless Ok

    std::unique_ptr<RangeReader> m_reader;
    std::string m_contentType;
    t_filesize m_position = 0;
};

} // namespace cloud_streamer
