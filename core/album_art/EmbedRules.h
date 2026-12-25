#pragma once

#include "album_art/RemoteArtwork.h"
#include "common/Path.h"

JL_COMPONENT_BEGIN(album_art)

// Writing a picture into the tags of the track's file: what can be known before, and what the user is told.

enum class EmbedOutcome { Embedded = 0, FileNotWritable, FormatNotSupported, SdkError };
struct EmbedReport { EmbedOutcome outcome = EmbedOutcome::Embedded; std::string message; };   // no message: Embedded

// Told by the extension. False without a file.
bool formatTakesArtwork(const std::optional<std::string>& file, path::Style style = path::kNative);

// Why there is no point in trying. Whether the file can be written isn't looked at: the write itself tells.
std::optional<EmbedReport> embedRefusal(const std::optional<std::string>& file, path::Style style = path::kNative);

// Tags have no booklet and no "other": both go in as the front cover.
ArtworkType embeddedAs(RemoteType type);

JL_COMPONENT_END
