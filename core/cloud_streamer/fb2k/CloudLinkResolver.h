#pragma once

#include <SDK/foobar2000.h>
#include "common/Base.h"

JL_COMPONENT_BEGIN(cloud_streamer)

// Link resolver for Mixcloud, SoundCloud and YouTube URLs
// Converts web URLs to internal scheme for playlist handling
class CloudLinkResolver : public link_resolver {
public:
    // link_resolver interface
    bool is_our_path(const char* p_path, const char* p_extension) override;
    void resolve(service_ptr_t<file> p_filehint, const char* p_path,
                 pfc::string_base& p_out, abort_callback& p_abort) override;
};

JL_COMPONENT_END
