//
//  TitleFormatHelper.h
//  foo_simplaylist_mac
//
//  THIN wrapper for SDK titleformat_compiler
//  DO NOT implement custom parsing - SDK handles everything
//

#pragma once
#include "common/Base.h"

#include <SDK/foobar2000.h>

#include <mutex>
#include <string>
#include <unordered_map>

JL_COMPONENT_BEGIN(simplaylist)

class TitleFormatHelper {
public:
    // Compile a pattern with fallback on error
    static titleformat_object::ptr compile(const char* pattern) {
        titleformat_object::ptr tf;
        titleformat_compiler::get()->compile_safe_ex(tf, pattern, "%filename%");
        return tf;
    }

    // Compile with an explicit fallback (nullptr = no fallback: an invalid
    // pattern yields an empty script). Single funnel for all compilation so
    // no call site touches the SDK compiler directly.
    static titleformat_object::ptr compileWithFallback(const char* pattern, const char* fallback) {
        titleformat_object::ptr tf;
        titleformat_compiler::get()->compile_safe_ex(tf, pattern, fallback);
        return tf;
    }

    // Upper bound on distinct compiled patterns kept alive by the cache.
    static constexpr size_t kMaxCachedScripts = 100;

    // Compile with caching (patterns are often reused)
    static titleformat_object::ptr compileWithCache(const std::string& pattern) {
        std::lock_guard<std::mutex> lock(s_cacheMutex);

        auto it = s_cache.find(pattern);
        if (it != s_cache.end()) {
            return it->second;
        }

        // Evict one entry if the cache grows too large (prevents unbounded
        // memory growth without discarding every cached compilation)
        if (s_cache.size() >= kMaxCachedScripts) {
            s_cache.erase(s_cache.begin());
        }

        titleformat_object::ptr tf = compile(pattern.c_str());
        s_cache[pattern] = tf;
        return tf;
    }

    // Format a track using compiled script (without playlist context)
    static std::string format(metadb_handle_ptr track, titleformat_object::ptr script) {
        if (!track.is_valid() || script.is_empty()) {
            return "";
        }

        pfc::string8 out;
        track->format_title(nullptr, out, script, nullptr);
        return std::string(out.c_str());
    }

    // Format a track with playlist context (supports %list_index%, etc.)
    // This is the preferred method for playlist column formatting
    static std::string formatWithPlaylistContext(t_size playlist, t_size index, titleformat_object::ptr script) {
        if (script.is_empty()) {
            return "";
        }

        auto pm = playlist_manager::get();
        pfc::string8 out;
        pm->playlist_item_format_title(playlist, index, nullptr, out, script, nullptr, playback_control::display_level_all);
        return std::string(out.c_str());
    }

    // Format a track with a pattern string (compiles and caches)
    static std::string formatWithPattern(metadb_handle_ptr track, const std::string& pattern) {
        titleformat_object::ptr script = compileWithCache(pattern);
        return format(track, script);
    }

    // Clear the cache (the quit calls it: exit() comes after foobar2000 has shut down)
    static void clearCache() {
        std::lock_guard<std::mutex> lock(s_cacheMutex);
        s_cache.clear();
    }

private:
    // Never destroyed
    static std::unordered_map<std::string, titleformat_object::ptr> &s_cache;
    static std::mutex &s_cacheMutex;
};

JL_COMPONENT_END
