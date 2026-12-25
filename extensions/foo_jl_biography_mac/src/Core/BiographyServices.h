//
//  BiographyServices.h
//  foo_jl_biography_mac
//
//  What core needs of the Mac, and core's store in the folder it has always been in
//

#pragma once

#include "biography/ArtistPages.h"
#include "common/Services.h"

JL_COMPONENT_BEGIN(biography)
const Services& services();                                        // clock, calendar, executor, files, reachability and log
std::string cacheFolder(std::string_view name);                    // in ~/Library/Caches/foo_jl_biography
std::shared_ptr<ArtistStore> makeArtistStore();
std::shared_ptr<ArtistPages> artistPages();                        // the one all panels share. Main thread
JL_COMPONENT_END
