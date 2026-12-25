//
//  ArtPlatform.h
//  foo_simplaylist_mac
//
//  The Mac under core/simplaylist/ArtCacheEngine.h: covers as NSImages (ArtImage.h), and folders as NSString spells them.
//  No SDK.
//

#pragma once

#import <Cocoa/Cocoa.h>

#include "simplaylist/ArtHost.h"
#include "CoreNames.h"

namespace simplaylist::art {

JL_HIDDEN std::shared_ptr<ArtPictures> makeArtPictures();
JL_HIDDEN std::shared_ptr<ArtFolders> makeArtFolders();

// The image itself, the same object each time, or nil.
JL_HIDDEN NSImage *imageOf(const ArtPicturePtr &picture);

}  // namespace simplaylist::art
