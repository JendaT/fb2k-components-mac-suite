#pragma once

#include "album_art/RemoteArtwork.h"

JL_COMPONENT_BEGIN(album_art)

// Writing a picture into the tags of the track's file: what the user is told, and what goes where.

enum class EmbedOutcome { Embedded = 0, FileNotWritable, FormatNotSupported, SdkError };
struct EmbedReport { EmbedOutcome outcome = EmbedOutcome::Embedded; std::string message; };   // why not: "the file is read-only". No message: Embedded

// Tags have no place for a booklet and for "other".
std::optional<ArtworkType> embeddedAs(RemoteType type);

JL_COMPONENT_END
