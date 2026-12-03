//
//  BCFile.h
//  A seekable foobar2000 `file` over a streamed Bandcamp song, answered from BCStreamStore.
//

#pragma once

#include "../fb2k_sdk.h"
#include <string>

namespace bandcamp {

class BCFile : public file {
public:
    BCFile() = default;

    // songId is "t:<digits>". Learns the size from the server; throws exception_aborted when
    // aborted and exception_io_data (message without links) on failure.
    void open(const std::string &songId, abort_callback &abort);

    t_size read(void *buffer, t_size bytes, abort_callback &abort) override;
    void write(const void *, t_size, abort_callback &) override { throw exception_io_denied(); }
    t_filesize get_size(abort_callback &) override { return m_size; }
    t_filesize get_position(abort_callback &) override { return m_position; }
    void resize(t_filesize, abort_callback &) override { throw exception_io_denied(); }
    void seek(t_filesize position, abort_callback &abort) override;
    bool can_seek() override { return true; }
    bool get_content_type(pfc::string_base &) override { return false; }
    void reopen(abort_callback &) override { m_position = 0; }
    bool is_remote() override { return false; }  // decoders then treat it as seekable and fast
    t_filetimestamp get_timestamp(abort_callback &) override { return filetimestamp_invalid; }

private:
    std::string m_songId;
    t_filesize m_size = 0;
    t_filesize m_position = 0;
    uint64_t m_generation = 0;  // the store's value when opened; a change means the file changed
};

}  // namespace bandcamp
