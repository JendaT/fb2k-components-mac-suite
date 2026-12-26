//
//  SaveTarget.h
//
//  Where the commands of the context menu save tracks
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

/// Library: the music.hq layout under the library's folder. Folder and Intake:
/// the album's folder goes straight into the destination, without a genre
/// collection, an artist level or a question.
enum class SaveTarget { Library, Folder, Intake };

JL_COMPONENT_END
