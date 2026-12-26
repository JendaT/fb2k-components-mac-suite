#pragma once

#include "album_art/PanelSave.h"

JL_COMPONENT_BEGIN(album_art)

std::shared_ptr<ArtHost> makeArtHost(std::shared_ptr<Files> files);

JL_COMPONENT_END
