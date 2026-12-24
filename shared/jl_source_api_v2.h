#pragma once
// jl_source_api_v2.h -- jl_source_provider_v2: what a source can say about one of its own tracks (S50, S51).
//
// jl_source_api.h (v1) stays frozen; this is the extension its ABI note names. A provider derives from
// jl_source_provider_v2 and still registers with FB2K_SERVICE_FACTORY: it enumerates as a jl_source_provider, and the
// host asks for this interface with service_query_t. A provider without it has no radio, and the artist and album links
// of its tracks go where they went before.
//
// Layout 1. Frozen once SimPlaylist 2.1 is released: a further method is a jl_source_provider_v3 with its own GUID.

#include "jl_source_api.h"

// Append-only. A provider answers false for a value it doesn't know.
enum jl_relation : uint32_t {
    jl_relation_radio = 0,   // tracks like this one, the track itself first when the source gives it
    jl_relation_album,       // the album the track is on
    jl_relation_artist       // the track's main artist
};

class NOVTABLE jl_source_provider_v2 : public jl_source_provider {
public:
    // What of this source stands in that relation to the track at (location, subsong): a ref for this provider's own
    // resolve(), {kind, id, "", 0}. Main thread, returns at once, no I/O: it runs while a menu opens.
    // False: not a track of this source, or a relation it doesn't have.
    // - True says nothing about the account or the network: the host reads get_state(), and resolve() may still end with
    //   an error, whose message the host shows ("No radio for this track").
    // - kind is radio's jl_kind_mix, album's jl_kind_album, artist's jl_kind_artist. A mix from here has no location of
    //   its own: resolve() expands it. search() still never returns one.
    // - id is opaque and for resolve() only, in this session: the host never stores it nor puts it in an origin.
    // - location and id are UTF-8; id is set only when the answer is true.
    virtual bool related(const char *location, uint32_t subsong, jl_relation relation,
                         jl_entity_kind &kind, pfc::string_base &id) = 0;

    FB2K_MAKE_SERVICE_INTERFACE(jl_source_provider_v2, jl_source_provider);
};

// {C0F4FBB6-9384-4FFD-B923-466A2407A264}
inline const GUID jl_source_provider_v2::class_guid =
    { 0xc0f4fbb6, 0x9384, 0x4ffd, { 0xb9, 0x23, 0x46, 0x6a, 0x24, 0x07, 0xa2, 0x64 } };
