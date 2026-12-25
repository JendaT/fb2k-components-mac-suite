//
//  FindIndexBuild.h
//  foo_simplaylist_mac
//
//  Find in the playlist's index (H4, unified-search design S37): the own engine's text of every track of a playlist, row i
//  its track i. fb2k/FindIndex.h builds it from the host's playlist.
//
//  Unit tested in tests/FindIndexBuildTests.cpp.
//

#pragma once

#include "TextIndex.h"

#include <exception>
#include <memory>
#include <optional>

JL_COMPONENT_BEGIN(simplaylist)

using FindIndexPtr = std::shared_ptr<const TextIndex>;

inline constexpr size_t kFindStopStride = 4096;  // the build asks if it should stop this often, before the first track too

// textOf(i) gives track i's folded text. None when stopped() said so; nullptr when anything threw.
template <class TextOf, class Stopped>
std::optional<FindIndexPtr> buildFindIndex(size_t count, TextOf &&textOf, Stopped &&stopped) {
    try {
        auto built = std::make_shared<TextIndex>();
        built->reserve(count, count * 64);
        for (size_t i = 0; i < count; i++) {
            if (i % kFindStopStride == 0 && stopped()) return std::nullopt;
            built->add(textOf(i));
        }
        return FindIndexPtr(std::move(built));
    } catch (...) {
        return FindIndexPtr();
    }
}

JL_COMPONENT_END
