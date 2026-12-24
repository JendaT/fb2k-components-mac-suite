//
//  TidalSourceProvider.h
//  foo_jl_tidal_mac
//
//  TIDAL as a source in SimPlaylist's search (shared/jl_source_api.h). The
//  service registers itself; hosts find it with
//  jl_source_provider::enumerate(). The rules live in tidal::SourceEngine.
//

#pragma once

namespace tidal {

// Drops every search and resolve without a callback and waits for the worker
// that prepares tracks. Main thread, from on_quit, after setQuitting().
void shutdownSourceProvider();

} // namespace tidal
