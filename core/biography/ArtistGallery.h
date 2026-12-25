#pragma once
#include "biography/ArtistImage.h"
JL_COMPONENT_BEGIN(biography)
void addImages(std::vector<ArtistImage>& images, std::span<const ArtistImage> more);   // the first image of a url stays
// Photos before logos and banners; then Fanart.tv, TheAudioDB, Wikimedia Commons, Deezer; then backgrounds before thumbnails, and
// the most liked. Equal ones keep their order.
void sortByPreference(std::vector<ArtistImage>& images);
JL_COMPONENT_END
