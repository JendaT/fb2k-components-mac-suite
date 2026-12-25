//
//  BiographyServices.h
//  foo_jl_biography_mac
//
//  What core needs of the Mac, and core's stores in the folders they have always been in
//

#pragma once

#include "biography/BiographyLookup.h"
#include "biography/GalleryCache.h"
#include "common/Services.h"

JL_COMPONENT_BEGIN(biography)
const Services& services();                                        // clock, executor, files and log
std::string cacheFolder(std::string_view name);                    // in ~/Library/Caches/foo_jl_biography
std::shared_ptr<BiographyStore> makeBiographyStore();
std::shared_ptr<BiographyLookup> biographyLookup();                // the one all panels share
std::shared_ptr<GalleryCache> galleryCache();                      // the one everybody shares
JL_COMPONENT_END
