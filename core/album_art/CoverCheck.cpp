#include "album_art/CoverCheck.h"
#include "common/Text.h"

#include <algorithm>

JL_COMPONENT_BEGIN(album_art)

namespace {

// The host and the disk may write an accent in two ways, and most disks don't tell capitals apart.
std::string comparable(std::string_view file) { return text::lowerAscii(text::normalize(file, text::Form::Composed)); }
bool same(std::string_view a, std::string_view b) { return comparable(a) == comparable(b); }

bool beside(const std::string& file, const std::string& track, path::Style style) {
    if (same(file, track) || !path::isAbsolute(track, style)) return true;
    const std::string folder = path::parent(track, style), around = path::parent(folder, style);
    // Everything is in a disk's root
    const std::string& widest = around == path::root(track, style) ? folder : around;
    return path::isWithin(comparable(file), comparable(widest), style);
}

}  // namespace

CoverState coverStateOf(const HostCover& cover, const std::string& track, const std::function<bool()>& trackThere, path::Style style) {
    if (cover.answer == HostCover::Answer::Failed) return CoverState::Unreachable;
    if (cover.answer == HostCover::Answer::Picture && std::ranges::any_of(cover.paths, [&](const std::string& p) { return beside(p, track, style); })) return CoverState::Has;
    return trackThere() ? CoverState::Missing : CoverState::Unreachable;
}

std::optional<ShownInstead> shownInstead(ArtworkType type, const HostCover& cover, const std::string& savedFile, const std::string& track, path::Style style) {
    if (cover.answer != HostCover::Answer::Picture || cover.paths.empty()) return std::nullopt;
    if (std::ranges::any_of(cover.paths, [&](const std::string& p) { return same(p, savedFile); })) return std::nullopt;
    if (std::ranges::any_of(cover.paths, [&](const std::string& p) { return same(p, track); })) return ShownInstead{type, {}};
    return ShownInstead{type, std::string(path::fileName(cover.paths.front(), style))};
}

bool onADisk(std::string_view location) {
    const auto separator = location.find("://");
    if (separator == location.npos) return !location.empty();
    const std::string_view scheme = location.substr(0, separator);
    return std::ranges::any_of(std::initializer_list<std::string_view>{"file", "mac-volume", "unpack"}, [&](std::string_view s) { return text::equalsAsciiCase(scheme, s); });
}

JL_COMPONENT_END
