#pragma once
// jl_source_contract.h -- checks a jl_source_provider's recorded calls against jl_source_api.h's rules, v1.
//
// Pure C++20, header-only, no SDK, no Foundation: a provider's unit test includes it without foobar2000. The rules and
// how to use them are in core/common/SourceTypes.h; this file gives them the name the tests know. It adds no .cpp or
// .mm to shared/: Cloud Streamer compiles every top-level shared/*.{cpp,mm}.
//
// Checks v1 of jl_source_api.h, frozen at SimPlaylist 2.1's U3-3. For providers: docs/design/2026-12-22-source-api.md.

#include "common/SourceTypes.h"

namespace jl_source_contract = jl::source_contract;
