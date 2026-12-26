#pragma once

#include "album_art/PanelSearch.h"
#include "common/Files.h"

JL_COMPONENT_BEGIN(album_art)

std::shared_ptr<AlbumReader> makeAlbumReader(std::shared_ptr<Files> files);

JL_COMPONENT_END
