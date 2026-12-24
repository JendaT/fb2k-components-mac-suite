//
//  fb2k_sdk.h
//  foo_jl_tidal_mac
//
//  Common SDK header with macOS-specific configuration
//  Include THIS file instead of <foobar2000/SDK/foobar2000.h> directly
//

#pragma once

// Enable legacy cfg_var API for compatibility with Windows code
// MUST be defined BEFORE including SDK headers
#define FOOBAR2000_HAVE_CFG_VAR_LEGACY 1

// Include foobar2000 SDK
#include <foobar2000/SDK/foobar2000.h>
#include <foobar2000/helpers/input_helpers.h>

// Note: Use cfg_var_legacy:: prefix explicitly for cfg_int, cfg_bool, etc.
// to avoid ambiguity with cfg_var_modern types from SDK's cfg_var.h
//
// IMPORTANT: For macOS components, prefer fb2k::configStore over cfg_var_legacy
// as cfg_var_legacy may not persist properly on macOS.
// See tidal/fb2k/TidalConfig.h for the recommended pattern.
